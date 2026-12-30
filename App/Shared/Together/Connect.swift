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
    /// Was das Gerät selbst über den laufenden Titel erzählt.
    private(set) var report: RemoteReport?

    /// Solange die Fernbedienung offen ist, fragt die App immer wieder nach.
    @ObservationIgnored var wantsReport = false {
        didSet {
            askedAt = .distantPast
            if wantsReport { Task { await look() } }
        }
    }
    @ObservationIgnored private var askedAt = Date.distantPast
    /// Kurz nach einem Befehl fragt die App öfter, bis der neue Stand da ist.
    @ObservationIgnored private var hurriesUntil = Date.distantPast

    /// Was ein anderes Gerät hier möchte.
    @ObservationIgnored var ordered: ((RemoteOrder) -> Void)?

    @ObservationIgnored private let party: PartyCenter
    @ObservationIgnored private var client: JellyfinClient?
    @ObservationIgnored private var socket: ServerSocket?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var missing = 0
    @ObservationIgnored private var isAsking = false
    /// Steigt mit jeder Anmeldung und jedem gewählten Gerät. Antworten von davor gelten nicht mehr.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var selection = 0
    @ObservationIgnored private var picks = 0
    @ObservationIgnored private var failedAt = Date.distantPast
    @ObservationIgnored private var known = (seconds: 0.0, at: Date.now)

    init(party: PartyCenter) { self.party = party }

    /// Nach An- und Abmeldung und nach dem Umschalten in den Einstellungen.
    /// - Parameter allowsControl: Andere Geräte dürfen diese App steuern.
    func open(_ client: JellyfinClient?, allowsControl: Bool) {
        release()
        socket?.close()
        session += 1
        (self.client, socket, devices, isAsking) = (client, nil, nil, false)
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
    func showDemo(_ devices: [RemoteDevice], target: RemoteDevice?, report: RemoteReport? = nil) {
        self.devices = devices
        if let target { take(target) }
        self.report = report
    }
    #endif

    // MARK: - Andere Geräte steuern

    func look() async {
        guard let client, !isAsking else { return }
        isAsking = true
        let (session, selection) = (session, selection)
        defer { if session == self.session { isAsking = false } }
        do {
            let found = try await client.devices()
            guard session == self.session else { return }
            if devices != found { devices = found }
            // Dass die Liste kommt, heißt nicht, dass der Befehl von eben ankam. Seine Meldung bleibt kurz stehen.
            if -failedAt.timeIntervalSinceNow > 6 { failure = nil }
            guard let target, selection == self.selection else { return }
            if let fresh = target.find(in: found) {
                missing = 0
                take(fresh)
                await ask(client, fresh)
            } else {
                missing += 1
                if missing >= 4 { release() }
            }
        } catch {
            if session == self.session, !error.isCancellation { failure = error.localizedDescription }
        }
    }

    private func ask(_ client: JellyfinClient, _ device: RemoteDevice) async {
        let pause = report == nil || hurriesUntil > .now ? 1.2 : 8
        guard wantsReport, device.reports, device.nowPlayingItem != nil, -askedAt.timeIntervalSinceNow > pause else { return }
        askedAt = .now
        try? await client.order(.report(client.info.deviceId), on: device)
    }

    /// Die Antwort des anderen Geräts.
    func receive(_ report: RemoteReport) {
        if report.device == target?.deviceId, report.item == target?.nowPlayingItem?.id { self.report = report }
    }

    private func take(_ device: RemoteDevice) {
        // Der Server kennt nur die zuletzt gemeldete Stelle. Bis zur nächsten Meldung zählt die App selbst weiter.
        if target == nil || device.nowPlayingItem?.id != target?.nowPlayingItem?.id || abs(device.seconds - (target?.seconds ?? 0)) > 0.01 || device.isPaused != target?.isPaused {
            known = (device.seconds, .now)
        }
        if target.map({ !$0.isSame(as: device) || $0.nowPlayingItem?.id != device.nowPlayingItem?.id }) ?? true { report = nil }
        if target != device { target = device }
    }

    /// Stelle auf dem anderen Gerät, zwischen den Meldungen weitergezählt.
    func position(at now: Date = .now) -> Double {
        guard let target else { return 0 }
        return target.isPaused ? known.seconds : min(known.seconds + now.timeIntervalSince(known.at), target.nowPlayingItem?.runtimeSeconds ?? .greatestFiniteMagnitude)
    }

    func choose(_ device: RemoteDevice) {
        selection += 1
        (target, missing, failure) = (nil, 0, nil)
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
        selection += 1
        (target, failure, report) = (nil, nil, nil)
    }

    /// Sucht mit `find` einen Titel und spielt ihn auf dem Gerät ab. Das Suchen dauert einen Moment. Wer inzwischen ein anderes Gerät oder einen anderen Titel
    /// wählt, meint diesen nicht mehr, dann bleibt auch `done` aus.
    /// - Parameter play: Wie der Titel startet. nil: ohne Rückfrage.
    func pick(_ find: @escaping @MainActor () async throws -> JellyfinItem?, done: @escaping @MainActor (Result<JellyfinItem?, Error>) -> Void, play: (@MainActor (JellyfinItem) -> Void)? = nil) {
        guard target != nil else { return }
        picks += 1
        let (selection, pick) = (selection, picks)
        Task {
            let found: Result<JellyfinItem?, Error>
            do { found = .success(try await find()) } catch { found = .failure(error) }
            guard selection == self.selection, pick == picks else { return }
            if let title = try? found.get() { if let play { play(title) } else { self.play(title, from: title.resumeSeconds) } }
            done(found)
        }
    }

    func act(_ action: @escaping (JellyfinClient, RemoteDevice) async throws -> Void) {
        guard let client, let target else { return }
        let selection = selection
        Task {
            do { try await action(client, target) } catch {
                if selection == self.selection { (failure, failedAt) = (error.localizedDescription, .now) }
            }
            // Das Gerät braucht einen Moment, bis es seinen neuen Stand gemeldet hat.
            try? await Task.sleep(for: .milliseconds(500))
            (askedAt, hurriesUntil) = (.distantPast, .now + 9)
            await look()
        }
    }

    func play(_ item: JellyfinItem, from seconds: Double, version: String? = nil) { act { try await $0.play(item.id, on: $1, from: seconds, version: version) } }
    func steer(_ command: String) { act { try await $0.steer($1, command) } }
    func order(_ order: PluuuOrder) { act { try await $0.order(order, on: $1) } }
    func press(_ command: String, _ arguments: [String: String] = [:]) { act { try await $0.command($1, command, arguments) } }

    func seek(to seconds: Double) {
        known = (seconds, .now)
        act { try await $0.steer($1, "Seek", seconds: seconds) }
    }
}
