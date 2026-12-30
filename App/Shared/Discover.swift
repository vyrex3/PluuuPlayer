import Foundation
import JellyfinKit
import Observation
import TrackerKit

enum DiscoverFilter: String, Codable, CaseIterable, Identifiable {
    case all, movies, shows

    var id: Self { self }
    var title: String {
        switch self {
        case .all: "Alles"
        case .movies: "Filme"
        case .shows: "Serien"
        }
    }
}

extension JellyfinItem {
    /// Ein Titel vom eigenen Server, so wie ihn ein Dienst zum Bewerten oder Merken braucht. nil, wenn die Kennungen dafür fehlen.
    func asDiscoverItem(for service: TrackerService) -> DiscoverItem? {
        var ids: [String: String] = [:]
        for (name, value) in providerIds ?? [:] { if let value, !value.isEmpty { ids[name.lowercased()] = value } }
        var number = ""
        if service == .aniList {
            guard let known = ids["anilist"], Int(known) != nil else { return nil }
            number = known
        } else if ids.keys.allSatisfy({ !["imdb", "tmdb", "tvdb"].contains($0) }) {
            return nil
        }
        let form: DiscoverKind = kind == .movie ? .movie : isAnime && service != .trakt ? .anime : .show
        var item = DiscoverItem(service: service, number: number, kind: form, title: title)
        (item.year, item.ids) = (productionYear, ids)
        return item
    }
}

/// Die eigene Bibliothek bei Trakt: Merkliste, Sammlung, Gesehenes, Bewertungen und selbst angelegte Listen.
@MainActor
@Observable
final class TrackerLibrary {
    struct Row: Identifiable {
        let row: DiscoverRow
        let page: DiscoverPage
        var id: String { row.id }
    }

    private(set) var rows: [Row] = []
    private(set) var isLoading = false
    private(set) var failure: String?
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private let service: TrackerService
    @ObservationIgnored private let trackers: TrackerCenter

    init(service: TrackerService, trackers: TrackerCenter) {
        self.service = service
        self.trackers = trackers
    }

    func load(isForced: Bool = false) async {
        guard !isLoading, isForced || -loadedAt.timeIntervalSinceNow > 600 else { return }
        (isLoading, failure) = (true, nil)
        defer { isLoading = false }
        do {
            guard let token = try await trackers.token(for: service) else { return }
            let client = trackers.client(for: service)
            var found: [Row] = []
            // Nacheinander, denn Trakt begrenzt, wie oft man fragen darf. Jede Reihe steht da, sobald sie kommt.
            for row in try await DiscoverRow.library(for: service) + client.ownLists(token: token) {
                let page = try await client.load(row, token: token)
                guard !page.items.isEmpty else { continue }
                found.append(Row(row: row, page: page))
                if rows.count < found.count { rows = found }
            }
            (rows, loadedAt) = (found, .now)
        } catch {
            guard !error.isCancellation else { return }
            failure = error.localizedDescription
            if error as? TrackerError == .signedOut { trackers.expire(service) }
        }
    }

    func forget() { (rows, loadedAt) = ([], .distantPast) }
}

/// Bereich „Erkunden“: die Kataloge der Tracker und was davon auf dem eigenen Server liegt.
@MainActor
@Observable
final class DiscoverCenter {
    /// Zuletzt gewählter Dienst und Filter.
    struct Choice: Codable, Equatable {
        var service = TrackerService.trakt
        var filter = DiscoverFilter.all
        var onlyServer = false
    }

    private static let key = "discover"

    var choice = DiscoverCenter.savedChoice() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(choice), forKey: Self.key) }
    }

    private var library: TitleMatcher<JellyfinItem>?
    /// Prüfsumme der Titelliste, zu der `library` gehört.
    @ObservationIgnored private var indexed: Int?
    @ObservationIgnored private var models: [TrackerService: DiscoverModel] = [:]
    @ObservationIgnored private let trackers: TrackerCenter
    @ObservationIgnored private let titles: TitleIndex

    init(trackers: TrackerCenter, titles: TitleIndex) {
        self.trackers = trackers
        self.titles = titles
        ownLibrary = TrackerLibrary(service: .trakt, trackers: trackers)
        trackers.onSession = { [weak self] service in
            self?.model(for: service).sessionChanged()
            if service == .trakt { self?.ownLibrary.forget() }
        }
    }

    let ownLibrary: TrackerLibrary

    private static func savedChoice() -> Choice {
        guard let data = UserDefaults.standard.data(forKey: key) else { return Choice() }
        return (try? JSONDecoder().decode(Choice.self, from: data)) ?? Choice()
    }

    /// Ohne Kennung ist ein Dienst in dieser Fassung nicht verfügbar.
    static let services = DiscoverRow.services.filter { TrackerCenter.clientID($0) != nil }

    /// Reihen des gewählten Dienstes.
    var model: DiscoverModel {
        model(for: Self.services.contains(choice.service) ? choice.service : Self.services.first ?? .trakt)
    }

    func model(for service: TrackerService) -> DiscoverModel {
        if let known = models[service] { return known }
        let model = DiscoverModel(service: service, trackers: trackers)
        models[service] = model
        return model
    }

    /// Ohne die Titelliste wüsste die App nicht, was davon auf dem eigenen Server liegt.
    func prepare(_ client: JellyfinClient) async {
        await titles.open(client)
        let items = titles.items
        let mark = items.map(\.id).hashValue
        guard indexed != mark else { return }
        indexed = mark
        library = await Task.detached(priority: .userInitiated) { Self.index(items) }.value
    }

    private nonisolated static func index(_ items: [JellyfinItem]) -> TitleMatcher<JellyfinItem> {
        var index = TitleMatcher<JellyfinItem>()
        for item in items {
            let ids = (item.providerIds ?? [:]).compactMapValues { $0 }
            index.add(item, title: item.title, year: item.productionYear, isMovie: item.kind == .movie, ids: ids)
        }
        return index
    }

    /// Titel auf dem Server, soweit die App ihn schon kennt. Fragt nicht nach.
    func onServer(_ item: DiscoverItem) -> JellyfinItem? { library?.find(item) }

    /// Sucht den Titel auf dem Server. Manche Plugins finden dabei auch, was in keiner Mediathek steht.
    func findOnServer(_ item: DiscoverItem, _ client: JellyfinClient) async -> JellyfinItem? {
        await prepare(client)
        if let known = onServer(item) { return known }
        var names: [String] = []
        for title in [item.title, item.otherTitle].compactMap({ $0 }) {
            let name = item.isMovie ? title : discoverSeriesTitle(title)
            if !names.contains(name) { names.append(name) }
        }
        for name in names {
            guard let hits = try? await client.lookup(name, isMovie: item.isMovie) else { continue }
            if let found = Self.index(hits).find(item) { return found }
        }
        return nil
    }
}

/// Reihen eines Dienstes. Bleibt im Speicher, damit der Wechsel zwischen den Diensten sofort geht.
@MainActor
@Observable
final class DiscoverModel {
    private struct Saved: Codable, Sendable {
        var pages: [String: DiscoverPage]
        var isConnected: Bool
    }

    let service: TrackerService
    let rows: [DiscoverRow]
    private(set) var isLoading = false
    /// Warum gar nichts zu sehen ist. Fehlt nur eine Reihe, bleibt sie einfach weg.
    private(set) var failure: String?
    /// Steigt mit jedem An- und Abmelden. Die Seite lädt dann neu.
    private(set) var session = 0

    private var pages: [String: DiscoverPage] = [:]
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var run = 0
    @ObservationIgnored private let trackers: TrackerCenter

    init(service: TrackerService, trackers: TrackerCenter) {
        self.service = service
        self.trackers = trackers
        rows = DiscoverRow.all(for: service)
    }

    private var cacheKey: String { "erkunden-\(service.rawValue)" }
    private var client: TrackerClient { trackers.client(for: service) }
    var isConnected: Bool { trackers.isConnected(service) }
    var isSearchable: Bool { isConnected || !client.searchNeedsLogin }

    func page(_ row: DiscoverRow) -> DiscoverPage? { row.needsLogin && !isConnected ? nil : pages[row.id] }

    func isOnWatchlist(_ item: DiscoverItem) -> Bool {
        pages[DiscoverRow.watchlist]?.items.contains { $0.id == item.id } == true
    }

    /// Nach dem An- oder Abmelden gelten die eigenen Listen nicht mehr. Was noch unterwegs ist, gehört zum alten Stand.
    func sessionChanged() {
        run += 1
        isLoading = false
        loadedAt = .distantPast
        for row in rows where row.needsLogin { pages[row.id] = nil }
        save()
        session += 1
    }

    func open(isForced: Bool = false) {
        guard !isLoading, isForced || -loadedAt.timeIntervalSinceNow > 15 * 60 else { return }
        run += 1
        isLoading = true
        failure = nil
        Task { [run] in await load(run) }
    }

    private func load(_ mine: Int) async {
        // Die Listen vom letzten Mal stehen sofort da. Im Hintergrund kommen die neuen.
        if pages.isEmpty, let saved: Saved = await DiskCache.load(cacheKey), mine == run {
            for row in rows where !row.needsLogin || saved.isConnected && isConnected { pages[row.id] = saved.pages[row.id] }
        }
        var problem: String?
        let answers = Answers()
        do {
            let token = try await trackers.token(for: service)
            await client.loadAll(rows, token: token) { [weak self] row, result in
                await self?.receive(row, result, mine, answers)
            }
            problem = answers.problem
        } catch {
            problem = error.localizedDescription
        }
        guard mine == run else { return }
        isLoading = false
        if pages.values.allSatisfy(\.items.isEmpty) { failure = problem }
        if answers.isAny {
            loadedAt = .now
            save()
        }
    }

    /// Was ein Durchgang bisher ergeben hat.
    @MainActor
    private final class Answers {
        var isAny = false
        var problem: String?
    }

    private func receive(_ row: DiscoverRow, _ result: Result<DiscoverPage, any Error>, _ mine: Int, _ answers: Answers) {
        guard mine == run else { return }
        switch result {
        case .success(let page):
            answers.isAny = true
            pages[row.id] = page
        case .failure(let error):
            answers.problem = answers.problem ?? error.localizedDescription
            if error as? TrackerError == .signedOut { trackers.expire(service) }
        }
    }

    private func save() { DiskCache.save(Saved(pages: pages, isConnected: isConnected), cacheKey) }

    /// Weitere Seiten einer Reihe für „Alle anzeigen“.
    func load(_ row: DiscoverRow, page: Int) async throws -> DiscoverPage {
        try await client.load(row, page: page, token: row.needsLogin ? trackers.token(for: service) : nil)
    }

    func search(_ term: String, page: Int) async throws -> DiscoverPage {
        try await client.searchTitles(term, page: page, token: client.searchNeedsLogin ? trackers.token(for: service) : nil)
    }

    func details(of item: DiscoverItem) async -> DiscoverDetails { await client.details(of: item) }

    func setWatchlist(_ item: DiscoverItem, _ isOn: Bool) async throws {
        guard let token = try await trackers.token(for: service) else { return }
        try await client.setWatchlist(item, isOn, token: token)
        var items = (pages[DiscoverRow.watchlist]?.items ?? []).filter { $0.id != item.id }
        if isOn {
            var plain = item
            plain.note = nil
            plain.date = nil
            plain.episode = nil
            items.insert(plain, at: 0)
        }
        pages[DiscoverRow.watchlist] = DiscoverPage(items, total: items.count)
        save()
    }

    /// In die eigene Sammlung aufnehmen. Das kennt nur Trakt.
    func collect(_ item: DiscoverItem) async throws {
        if let token = try await trackers.token(for: service) { try await client.setCollection(item, true, token: token) }
    }

    func rate(_ item: DiscoverItem, stars: Int) async throws {
        if let token = try await trackers.token(for: service) { try await client.rate(item, stars: stars, token: token) }
    }

    /// Irgendein Titel aus den geladenen Reihen.
    func surprise(_ isWanted: (DiscoverItem) -> Bool) -> DiscoverItem? { pages.values.flatMap(\.items).filter(isWanted).randomElement() }
}
