import Foundation
import JellyfinKit
import Observation

/// Geplante, laufende und fertige Aufnahmen auf dem Server.
@MainActor
@Observable
final class RecordingCenter {
    private(set) var timers: [RecordingTimer]?
    private(set) var finished: [JellyfinItem]?
    private(set) var failure: String?

    @ObservationIgnored private let client: JellyfinClient
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Sender, für die gerade ein Auftrag unterwegs ist.
    @ObservationIgnored private var busy: Set<String> = []

    init(client: JellyfinClient) { self.client = client }

    func open(isForced: Bool = false) async {
        guard isForced || loading == nil && -loadedAt.timeIntervalSinceNow > 60 else { return }
        // Nach einer Änderung fragt die App auch hinter einer laufenden Abfrage noch einmal. Deren Antwort kann noch der alte Stand sein.
        let task = Task { [before = loading] in
            await before?.value
            await load()
        }
        loading = task
        await task.value
        if loading == task { loading = nil }
    }

    private func load() async {
        do {
            async let timers = client.timers()
            async let finished = client.recordings()
            (self.timers, self.finished) = try await (timers, finished)
            (failure, loadedAt) = (nil, .now)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    func timer(for program: LiveProgram) -> RecordingTimer? { timers?.first { $0.programId == program.id } }

    /// Was auf einem Sender gerade aufgenommen wird.
    func running(on channelId: String, at now: Date = .now) -> RecordingTimer? {
        timers?.first { $0.channelId == channelId && ($0.isRunning || ($0.start ?? .distantFuture) <= now && ($0.end ?? .distantPast) > now) }
    }

    /// Alle Funktionen sagen, warum es nicht ging. nil: Es hat geklappt.
    func record(_ program: LiveProgram, wholeSeries: Bool = false) async -> String? { await perform { try await $0.record(program, wholeSeries: wholeSeries) } }

    /// Ohne Programmdaten nimmt der Server zwei Stunden auf. Man kann jederzeit vorher aufhören.
    func record(_ channel: JellyfinItem) async -> String? {
        if let program = channel.currentProgram, let end = program.end, end > .now { return await record(program) }
        return await perform { try await $0.record(channel, from: .now, to: .now.addingTimeInterval(7200)) }
    }

    func cancel(_ timer: RecordingTimer) async -> String? { await perform({ $0.id == timer.id }) { try await $0.cancel(timer) } }
    func cancelSeries(_ id: String) async -> String? { await perform({ $0.seriesTimerId == id }) { try await $0.cancelSeries(id) } }

    /// Beginnt oder beendet die Aufnahme eines Senders.
    /// - Returns: Was dabei herauskam, oder nil, wenn für diesen Sender noch ein Auftrag läuft.
    func toggle(_ channel: JellyfinItem) async -> String? {
        guard busy.insert(channel.id).inserted else { return nil }
        defer { busy.remove(channel.id) }
        // Eine unbekannte Liste heißt nicht, dass nichts läuft.
        if timers == nil { await open(isForced: true) }
        guard timers != nil else { return failure }
        if let timer = running(on: channel.id) { return await cancel(timer) ?? "Aufnahme beendet." }
        return await record(channel) ?? "Aufnahme läuft. Du findest sie danach unter „Aufnahmen“."
    }

    func delete(_ recording: JellyfinItem) async -> String? { await perform { try await $0.deleteRecording(recording.id) } }

    /// - Parameter isGone: Was danach nicht mehr in der Liste stehen darf, auch wenn sie sich gerade nicht neu laden lässt.
    private func perform(_ isGone: (RecordingTimer) -> Bool = { _ in false }, _ action: (JellyfinClient) async throws -> Void) async -> String? {
        do {
            try await action(client)
        } catch JellyfinError.http(403) {
            return "Dein Benutzer darf auf diesem Server nicht aufnehmen. Der Verwalter kann es in Jellyfin bei deinem Benutzer unter „Live-TV“ erlauben."
        } catch {
            return error.localizedDescription
        }
        loadedAt = .distantPast
        timers?.removeAll(where: isGone)
        // Der Server legt die Aufnahme einen Augenblick später an.
        try? await Task.sleep(for: .milliseconds(400))
        await open(isForced: true)
        return nil
    }
}
