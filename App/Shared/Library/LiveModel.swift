import Foundation
import JellyfinKit
import Observation

/// Zuletzt gewählte Ansicht. Gilt, bis jemand sie ändert, auch nach einem Neustart.
struct LiveChoice: Codable, Equatable {
    static let key = "liveTV"
    var showsGuide = false
    var onlyFavorites = false
}

/// Sender und Programm. Die Sender kommen seitenweise, das Programm nur für die, die gerade zu sehen sind. So steht die Seite auch bei
/// tausenden Sendern nach einem Augenblick da.
@MainActor
@Observable
final class LiveModel {
    private struct Known {
        let programs: [LiveProgram]
        let from: Date
        let to: Date
        let loadedAt: Date
    }

    private(set) var channels: [JellyfinItem]?
    private(set) var failure: String?
    private(set) var isLoading = false
    /// Warum es gerade kein Programm gibt. Die Sender gehen trotzdem.
    private(set) var programFailure: String?
    /// So weit reicht das Programm, höchstens zwei Wochen. Bis der Server es sagt, gilt eine Woche.
    private(set) var guideEnd = Date.now.addingTimeInterval(7 * 86400)
    private var known: [String: Known] = [:]

    @ObservationIgnored private let client: JellyfinClient
    @ObservationIgnored private var wanted: [String: (from: Date, to: Date)] = [:]
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var pausedUntil = Date.distantPast
    @ObservationIgnored private var isFetching = false

    private static let most = 20_000
    private static let perRequest = 40

    init(client: JellyfinClient) {
        self.client = client
    }

    private var cacheKey: String { client.cacheKey("sender") }

    /// Lädt weiter, auch wenn die Seite inzwischen zu ist. Beim nächsten Öffnen steht dann alles da.
    func open(isForced: Bool = false) {
        guard !isLoading, isForced || -loadedAt.timeIntervalSinceNow > 600 else { return }
        isLoading = true
        failure = nil
        Task {
            await load()
            isLoading = false
            if let end = try? await client.guideEnd() { guideEnd = min(max(end, .now.addingTimeInterval(86400)), .now.addingTimeInterval(14 * 86400)) }
        }
    }

    func reload() async {
        open(isForced: true)
        // Bricht jemand die Geste ab, endet nur das Warten. Geladen wird trotzdem zu Ende.
        while isLoading { guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return } }
    }

    /// Wartet, bis dieser Sender in der Liste steht. Beim Umschalten kurz nach dem Start ist sie oft noch nicht da.
    func waitForList(with channelId: String) async {
        func isKnown() -> Bool { channels?.contains { $0.id == channelId } == true }
        // Nach einem Fehler hilft vielleicht ein zweiter Versuch, eine bekannte Liste reicht.
        if !isKnown() { open(isForced: true) }
        while isLoading, !isKnown() { guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return } }
    }

    private func load() async {
        if channels == nil, let saved: [JellyfinItem] = await DiskCache.load(cacheKey), !saved.isEmpty { channels = saved }
        // Beim ersten Mal erscheint jede Seite sofort. Steht schon eine Liste da, bleibt sie bis zum Schluss stehen, damit nichts springt.
        let isFirst = channels == nil
        do {
            var all: [JellyfinItem] = []
            var ids: Set<String> = []
            while all.count < Self.most {
                let page = try await client.channels(startIndex: all.count)
                // Mancher Server kennt keine Seiten und schickt immer alles.
                let fresh = page.items.filter { ids.insert($0.id).inserted }
                all += fresh
                if isFirst { channels = Self.sorted(all) }
                if fresh.isEmpty || page.items.count < JellyfinClient.channelPage && all.count >= page.totalRecordCount ?? 0 { break }
            }
            let complete = Self.sorted(all)
            channels = complete
            loadedAt = .now
            DiskCache.save(complete, cacheKey)
        } catch {
            // Mit einem Teil der Sender lässt sich mehr anfangen als mit einer Fehlermeldung.
            if channels?.isEmpty != false {
                channels = nil
                failure = error.localizedDescription
            }
        }
    }

    private static func sorted(_ channels: [JellyfinItem]) -> [JellyfinItem] {
        channels.enumerated().sorted { left, right in
            let (first, second) = (left.element.channelNumber.flatMap(Double.init) ?? .infinity, right.element.channelNumber.flatMap(Double.init) ?? .infinity)
            return first == second ? left.offset < right.offset : first < second
        }.map(\.element)
    }

    /// Der Sender eins weiter unten oder oben in der Liste. Nach dem letzten kommt der erste. Schaut man gerade Lieblingssender, bleibt es dabei.
    func neighbor(of channelId: String, _ step: Int) -> JellyfinItem? {
        let all = channels ?? [], favorites = all.filter { $0.userData?.isFavorite == true }
        let onlyFavorites = Preferences.load(LiveChoice.key, default: LiveChoice()).onlyFavorites
        let list = onlyFavorites && favorites.contains { $0.id == channelId } ? favorites : all
        guard list.count > 1, let index = list.firstIndex(where: { $0.id == channelId }) else { return nil }
        return list[((index + step) % list.count + list.count) % list.count]
    }

    // MARK: - Programm

    /// nil: noch nicht geladen.
    func programs(on channelId: String) -> [LiveProgram]? { known[channelId]?.programs }
    func current(on channelId: String, at now: Date = .now) -> LiveProgram? { Guide.current(programs(on: channelId) ?? [], at: now) }
    func next(on channelId: String, after now: Date = .now) -> LiveProgram? {
        Guide.upcoming(programs(on: channelId) ?? [], after: now, count: 1).first
    }

    /// Sender samt laufender Sendung, so wie der Player ihn braucht.
    func withProgram(_ channel: JellyfinItem) -> JellyfinItem {
        var channel = channel
        channel.currentProgram = current(on: channel.id)
        return channel
    }

    /// Sorgt dafür, dass für diese Sender in diesem Zeitraum Programm da ist.
    func need(_ channelIds: [String], from start: Date, to end: Date) {
        // Auf halbe Stunden gerundet. Sonst wäre eine Minute später schon wieder eine Minute zu wenig da.
        let from = Guide.halfHour(start), to = Guide.halfHour(end).addingTimeInterval(1800)
        for id in channelIds {
            // Programmlisten ändern sich. Nach einer halben Stunde fragt die App noch einmal nach.
            if let have = known[id], have.from <= from, have.to >= to, -have.loadedAt.timeIntervalSinceNow < 1800 { continue }
            wanted[id] = wanted[id].map { (min(from, $0.from), max(to, $0.to)) } ?? (from, to)
        }
        guard !isFetching, !wanted.isEmpty, .now > pausedUntil else { return }
        isFetching = true
        Task {
            await fetch()
            isFetching = false
        }
    }

    private func fetch() async {
        // Beim schnellen Scrollen sammelt sich so eine Anfrage an statt zwanzig.
        try? await Task.sleep(for: .milliseconds(120))
        while !wanted.isEmpty {
            let part = Array(wanted.prefix(Self.perRequest))
            for (id, _) in part { wanted[id] = nil }
            // Der geladene Zeitraum bleibt zusammenhängend, auch nach einem Sprung zum nächsten Abend.
            let from = part.map { id, time in known[id].map { $0.to < time.from ? $0.to : time.from } ?? time.from }.min() ?? .now
            let to = part.map { id, time in known[id].map { $0.from > time.to ? $0.from : time.to } ?? time.to }.max() ?? .now
            do {
                let found = Dictionary(grouping: try await client.programs(on: part.map(\.key), from: from, to: to)) { $0.channelId ?? "" }
                for (id, _) in part {
                    let old = known[id]
                    // Für diesen Zeitraum gilt nur noch die neue Auskunft. So verschwinden auch Sendungen, die der Anbieter gestrichen hat.
                    let kept = (old?.programs ?? []).filter { ($0.end ?? from) <= from || ($0.start ?? to) >= to }
                    known[id] = Known(
                        programs: Guide.merged(kept, found[id] ?? []), from: min(from, old?.from ?? from), to: max(to, old?.to ?? to), loadedAt: .now
                    )
                }
                programFailure = nil
            } catch {
                programFailure = error.localizedDescription
                // Nicht gleich wieder fragen. Die Seite meldet sich nach einer Minute von selbst noch einmal.
                pausedUntil = .now.addingTimeInterval(30)
                wanted = [:]
            }
        }
    }
}
