import Foundation
import JellyfinKit
import Observation

/// Verbindung zu den anderen Geräten am selben Server: Diese App steuert sie, und sie steuern diese App.
@MainActor
@Observable
final class ConnectCenter {
    private(set) var devices: [RemoteDevice]?
    /// Das Gerät, auf dem gerade abgespielt und gesteuert wird. nil: hier.
    private(set) var target: RemoteDevice?
    private(set) var failure: String?

    /// Was ein anderes Gerät hier möchte.
    @ObservationIgnored var ordered: ((RemoteOrder) -> Void)?

    @ObservationIgnored private let party: PartyCenter
    @ObservationIgnored private var client: JellyfinClient?
    @ObservationIgnored private var socket: ServerSocket?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var missing = 0
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private var known = (seconds: 0.0, at: Date.now)

    init(party: PartyCenter) { self.party = party }

    /// Nach An- und Abmeldung und nach dem Umschalten in den Einstellungen.
    /// - Parameter allowsControl: Andere Geräte dürfen diese App steuern.
    func open(_ client: JellyfinClient?, allowsControl: Bool) {
        release()
        socket?.close()
        (self.client, socket, devices) = (client, nil, nil)
        guard let client else { return }
        var isFirst = true
        socket = ServerSocket(client: client) { [weak self] in
            if !isFirst { self?.party.reconnected() }
            isFirst = false
            if allowsControl { try? await client.reportCapabilities() }
        } received: { [weak self] type, data in
            if type.hasPrefix("SyncPlay") {
                self?.party.receive(type, data)
            } else if allowsControl, let order = RemoteOrder.read(type, data) {
                self?.ordered?(order)
            }
        }
    }

    /// Zurück aus dem Hintergrund.
    func woke() {
        socket?.check()
        if target != nil { Task { await look() } }
    }

    #if DEBUG
    /// Beispielgeräte für Screenshots.
    func showDemo(_ devices: [RemoteDevice], target: RemoteDevice?) {
        self.devices = devices
        if let target { take(target) }
    }
    #endif

    // MARK: - Andere Geräte steuern

    func look() async {
        guard let client, !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        do {
            let found = try await client.devices()
            if devices != found { devices = found }
            failure = nil
            guard let target else { return }
            // Startet die App dort neu, bekommt sie eine andere Sitzung, bleibt aber dasselbe Gerät.
            if let fresh = found.first(where: { $0.id == target.id }) ?? found.first(where: { $0.deviceId == target.deviceId }) {
                missing = 0
                take(fresh)
            } else {
                missing += 1
                if missing >= 4 { release() }
            }
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    private func take(_ device: RemoteDevice) {
        // Der Server kennt nur die zuletzt gemeldete Stelle. Bis zur nächsten Meldung zählt die App selbst weiter.
        if target == nil || device.nowPlayingItem?.id != target?.nowPlayingItem?.id || abs(device.seconds - (target?.seconds ?? 0)) > 0.01 || device.isPaused != target?.isPaused {
            known = (device.seconds, .now)
        }
        if target != device { target = device }
    }

    /// Stelle auf dem anderen Gerät, zwischen den Meldungen weitergezählt.
    func position(at now: Date = .now) -> Double {
        guard let target else { return 0 }
        return target.isPaused ? known.seconds : min(known.seconds + now.timeIntervalSince(known.at), target.nowPlayingItem?.runtimeSeconds ?? .greatestFiniteMagnitude)
    }

    func choose(_ device: RemoteDevice) {
        (target, missing) = (nil, 0)
        take(device)
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                if !Task.isCancelled { await self?.look() }
            }
        }
    }

    func release() {
        watch?.cancel()
        watch = nil
        target = nil
    }

    private func act(_ action: @escaping (JellyfinClient, RemoteDevice) async throws -> Void) {
        guard let client, let target else { return }
        Task {
            do { try await action(client, target) } catch { failure = error.localizedDescription }
            // Das Gerät braucht einen Moment, bis es seinen neuen Stand gemeldet hat.
            try? await Task.sleep(for: .milliseconds(500))
            await look()
        }
    }

    func pick(_ find: @escaping @MainActor () async throws -> JellyfinItem?, done: @escaping @MainActor (Result<JellyfinItem?, Error>) -> Void) {
        Task {
            let title = try? await find()
            if let title { play(title, from: title.resumeSeconds) }
            done(.success(title))
        }
    }
    func play(_ item: JellyfinItem, from seconds: Double) { act { try await $0.play(item.id, on: $1, from: seconds) } }
    func steer(_ command: String) { act { try await $0.steer($1, command) } }
    func press(_ command: String, _ arguments: [String: String] = [:]) { act { try await $0.command($1, command, arguments) } }

    func seek(to seconds: Double) {
        known = (seconds, .now)
        act { try await $0.steer($1, "Seek", seconds: seconds) }
    }
}
