import Foundation
import JellyfinKit
import Observation
import TrackerKit

/// Weiterschauen, wo Trakt, Simkl oder WeTrakr aufgehört haben. Je Dienst in den Einstellungen einschaltbar. Es gilt immer der neueste Stand:
/// Wer danach noch einmal direkt über Jellyfin geschaut hat, macht dort weiter.
@MainActor
@Observable
final class ResumeCenter {
    private struct Mark {
        let progress: Double
        let at: Date
        let runtime: Double?
    }

    /// Reihe für die Startseite. nil, wenn kein Dienst eingeschaltet ist oder nichts angefangen ist.
    private(set) var shelf: Shelf?
    private var marks: [String: Mark] = [:]

    @ObservationIgnored private let trackers: TrackerCenter
    @ObservationIgnored private let discover: DiscoverCenter
    /// Was es auf dem Server nicht gibt, sucht die App erst nach einer Viertelstunde wieder.
    @ObservationIgnored private var missing: [String: Date] = [:]
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var loadedFor: (names: String, version: Int) = ("", 0)

    init(trackers: TrackerCenter, discover: DiscoverCenter) {
        self.trackers = trackers
        self.discover = discover
    }

    /// Eingeschaltete Dienste. Ändert sich etwas daran, lädt die Startseite neu.
    var services: [TrackerService] {
        TrackerService.allCases.filter { TrackerClient.keepsPosition($0) && trackers.isConnected($0) && trackers.account($0).resumes == true }
    }

    /// Holt die Stände, höchstens alle zwei Minuten, und immer, wenn sich auf dem Server etwas geändert hat (`version`).
    func load(_ client: JellyfinClient, version: Int, isForced: Bool = false) async {
        let services = services
        let names = services.map(\.title).joined(separator: " und ")
        if !isForced, loadedFor == (names, version), -loadedAt.timeIntervalSinceNow < 120 { return }
        guard !services.isEmpty else {
            loadedFor = (names, version)
            shelf = nil
            marks = [:]
            return
        }
        // Was gerade geschaut wurde, soll der Dienst schon kennen.
        await trackers.settle()
        var answers: [[PausedTitle]] = []
        for service in services { if let titles = await paused(service) { answers.append(titles) } }
        // Antwortet gerade kein Dienst, gilt der letzte Stand weiter.
        guard !answers.isEmpty, !Task.isCancelled else { return }

        var found: [(item: JellyfinItem, mark: Mark)] = []
        for title in answers.joined().sorted(by: { $0.at > $1.at }).prefix(30) {
            // Zwei Dienste können denselben Titel nennen. Der neuere Stand kam zuerst.
            guard let item = await find(title, client), !found.contains(where: { $0.item.id == item.id }) else { continue }
            let runtime = title.item.isMovie ? title.item.minutes.map { Double($0) * 60 } : nil
            found.append((item, Mark(progress: title.progress, at: title.at, runtime: runtime)))
        }
        guard !Task.isCancelled else { return }
        marks = Dictionary(uniqueKeysWithValues: found.map { ($0.item.id, $0.mark) })
        // Was inzwischen auf dem Server zu Ende geschaut wurde, gehört nicht mehr in die Reihe.
        let items = found.map { apply(to: $0.item) }.filter { $0.resumeSeconds > 5 }
        shelf = items.isEmpty ? nil : Shelf(id: "weiter-dienste", kind: .named("Weiterschauen mit \(names)"), items: items, isWide: true)
        loadedFor = (names, version)
        loadedAt = .now
    }

    func forget() {
        shelf = nil
        marks = [:]
        missing = [:]
        loadedAt = .distantPast
    }

    /// Derselbe Titel, mit der Stelle des Dienstes, falls die neuer ist als die auf dem Server.
    func apply(to item: JellyfinItem) -> JellyfinItem {
        guard let mark = marks[item.id], (item.userData?.lastPlayed ?? .distantPast) < mark.at,
              let seconds = PausedTitle.seconds(mark.progress, of: item.runtimeSeconds ?? mark.runtime) else { return item }
        var item = item
        var state = item.userData ?? JellyfinItem.UserData()
        state.playbackPositionTicks = Ticks.from(seconds: seconds)
        state.playedPercentage = mark.progress
        item.userData = state
        return item
    }

    /// Die Startseite mit der Reihe der Dienste ganz oben. Was dort steht, muss darunter nicht noch einmal stehen.
    func arranged(_ shelves: [Shelf]) -> [Shelf] {
        let known = Set((shelf?.items ?? []).map(\.id))
        return (shelf.map { [$0] } ?? []) + shelves.compactMap { row in
            guard case .resume = row.kind else { return row }
            let items = row.items.filter { !known.contains($0.id) }.map(apply)
            return items.isEmpty ? nil : Shelf(id: row.id, kind: row.kind, items: items, isWide: row.isWide)
        }
    }

    private func paused(_ service: TrackerService) async -> [PausedTitle]? {
        do {
            guard let token = try await trackers.token(for: service) else { return nil }
            return try await trackers.client(for: service).paused(token: token)
        } catch {
            if error as? TrackerError == .signedOut { trackers.expire(service) }
            return nil
        }
    }

    private func find(_ title: PausedTitle, _ client: JellyfinClient) async -> JellyfinItem? {
        let key = "\(title.item.id)-\(title.season ?? 0)-\(title.number ?? 0)"
        if let asked = missing[key], -asked.timeIntervalSinceNow < 900 { return nil }
        if let known = await discover.findOnServer(title.item, client) {
            let found = if let number = title.number {
                try? await client.episode(number, season: title.season ?? 1, of: known.id)
            } else {
                try? await client.item(known.id)
            }
            if let found { return found }
        }
        if !Task.isCancelled { missing[key] = .now }
        return nil
    }
}
