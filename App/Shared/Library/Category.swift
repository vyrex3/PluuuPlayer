import JellyfinKit
import Observation
import SwiftUI

/// Bereiche, nach denen die App alle Mediatheken sortiert.
enum Category: String, CaseIterable, Identifiable, Hashable {
    case movies, series, anime, live, favorites

    var id: Self { self }

    var title: String {
        switch self {
        case .movies: "Filme"
        case .series: "Serien"
        case .anime: "Anime"
        case .live: "Live-TV"
        case .favorites: "Favoriten"
        }
    }

    var symbol: String {
        switch self {
        case .movies: "film.fill"
        case .series: "tv.fill"
        case .anime: "sparkles.tv.fill"
        case .live: "antenna.radiowaves.left.and.right"
        case .favorites: "heart.fill"
        }
    }

    var types: [String] {
        switch self {
        case .movies: ["Movie"]
        case .series: ["Series"]
        case .anime: ["Series", "Movie"]
        case .live, .favorites: []
        }
    }

    /// Ob ein Suchtreffer in diesen Bereich gehört.
    /// - Parameter anime: Kennungen der Titel, die Anime sind. An einer Folge selbst steht das nicht.
    func includes(_ item: JellyfinItem, anime: Set<String>) -> Bool {
        let isAnime = item.isAnime || anime.contains(item.id) || item.seriesId.map(anime.contains) == true
        return switch self {
        case .movies: item.kind == .movie && !isAnime
        case .series: [.series, .season, .episode].contains(item.kind) && !isAnime
        case .anime: isAnime && item.kind != .collection
        case .live, .favorites: false
        }
    }
}

extension TitleQuery.Sort {
    var title: String {
        switch self {
        case .name: "Name"
        case .newest: "Neu dazugekommen"
        case .rating: "Bewertung"
        case .year: "Erscheinungsjahr"
        }
    }
}

/// Eine Reihe auf der Startseite oder in einer Kategorie.
struct Shelf: Codable, Identifiable, Sendable {
    enum Kind: Codable, Sendable { case resume, nextUp, latest(String), library(String), named(String) }

    let id: String
    let kind: Kind
    let items: [JellyfinItem]
    var isWide = false

    func title(_ words: StyleWords) -> String {
        switch kind {
        case .resume: words.resume
        case .nextUp: words.nextUp
        case .latest(let name): words.latest.replacingOccurrences(of: "%@", with: name)
        case .library(let name), .named(let name): name
        }
    }
}

/// Inhalt einer Kategorie. Bleibt im Speicher, damit der Wechsel zwischen Kategorien sofort geht.
@MainActor
@Observable
final class CategoryModel {
    let category: Category
    private(set) var shelves: [Shelf] = []
    private(set) var genres: [String] = []
    private(set) var items: [JellyfinItem] = []
    private(set) var failure: String?
    private(set) var isFinished = false
    var genre: String? { didSet { if genre != oldValue { restart() } } }
    var sort = TitleQuery.Sort.name { didSet { if sort != oldValue { restart() } } }
    var isReversed = false { didSet { if isReversed != oldValue { restart() } } }
    var filter = TitleFilter() { didSet { if filter != oldValue { restart() } } }
    private(set) var choices = FilterChoices()

    private let client: JellyfinClient
    private var pager: TitlePager?
    private var animeLibraries: [String]?
    private var loading: Task<Void, Never>?
    private var loadedVersion: Int?

    init(category: Category, client: JellyfinClient) {
        self.category = category
        self.client = client
    }

    /// Lädt beim ersten Mal alles und danach nur, wenn sich auf dem Server etwas geändert hat.
    func open(version: Int) async {
        guard loadedVersion != version else { return }
        if loadedVersion == nil, let saved: [Shelf] = await DiskCache.load(cacheKey), shelves.isEmpty { shelves = saved }
        loadedVersion = version
        if items.isEmpty { loadMore() } else { Task { await refreshStates() } }
        async let genres = client.genres(types: category.types)
        async let choices = client.filterChoices(types: category.types)
        await loadShelves()
        self.choices = await choices
        if let found = try? await genres { self.genres = found.filter { !$0.localizedCaseInsensitiveContains("anime") } }
    }

    func reload() async {
        loadedVersion = nil
        restart()
        await open(version: 0)
    }

    private func refreshStates() async {
        guard let states = try? await client.states(of: items.map(\.id)) else { return }
        items.apply(states)
    }

    private var cacheKey: String { client.cacheKey("kategorie-\(category.rawValue)") }

    // MARK: - Raster

    private func restart() {
        loading?.cancel()
        loading = nil
        pager = nil
        items = []
        isFinished = false
        failure = nil
        loadMore()
    }

    func loadMore() {
        guard loading == nil, !isFinished else { return }
        failure = nil
        loading = Task {
            do {
                var next: TitlePager
                if let pager { next = pager } else { next = try await wantedPager() }
                let page = try await next.next { [client] in try await client.titles($0, startIndex: $1, limit: $2) }
                guard !Task.isCancelled else { return }
                pager = next
                items += page
                isFinished = next.isFinished || page.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                if !error.isCancellation { failure = error.localizedDescription }
            }
            loading = nil
        }
    }

    /// Die Titel mit allem, was gerade ausgewählt ist.
    private func wantedPager() async throws -> TitlePager {
        let (filter, isReversed) = (filter, isReversed)
        let (found, includes) = await selection(sort: sort, genre: genre)
        var queries = found
        for index in queries.indices { (queries[index].filter, queries[index].isReversed) = (filter, isReversed) }
        return TitlePager(try await client.resolved(queries), includes: includes)
    }

    private func makePager(sort: TitleQuery.Sort, limit: Int) async -> TitlePager {
        let (queries, includes) = await selection(sort: sort, genre: nil)
        return TitlePager(queries, limit: limit, includes: includes)
    }

    private func selection(sort: TitleQuery.Sort, genre: String?) async -> ([TitleQuery], @Sendable (JellyfinItem) -> Bool) {
        guard category == .anime else {
            // Anime hat eine eigene Kategorie und soll hier nicht noch einmal auftauchen.
            return ([TitleQuery(types: category.types, genre: genre, sort: sort)], { !$0.isAnime })
        }
        if animeLibraries == nil {
            animeLibraries = try? await client.libraries()
                .filter { $0.isVideoLibrary && $0.title.localizedCaseInsensitiveContains("anime") }.map(\.id)
        }
        let libraries = Set(animeLibraries ?? [])
        let own = libraries.sorted().map { TitleQuery(types: category.types, parentId: $0, genre: genre, sort: sort) }
        if let genre {
            // Der Server kann nicht nach zwei Genres zugleich suchen, deshalb sortiert die App den Rest aus.
            return own.isEmpty ? ([TitleQuery(types: category.types, genre: genre, sort: sort)], { $0.isAnime }) : (own, { _ in true })
        }
        return (own + [
            TitleQuery(types: category.types, genre: "Anime", sort: sort),
            TitleQuery(types: category.types, tag: "anime", sort: sort),
        ], { _ in true })
    }

    // MARK: - Reihen

    private func loadShelves() async {
        async let resume = resumeShelf()
        async let newest = shelf("neu", .latest(category.title), sort: .newest)
        async let best = shelf("beste", .named("Am besten bewertet"), sort: .rating)
        let found = await [resume, newest, best].compactMap { $0 }
        guard !Task.isCancelled, !found.isEmpty else { return }
        shelves = found
        DiskCache.save(found, cacheKey)
    }

    private func resumeShelf() async -> Shelf? {
        let types: [String]
        switch category {
        case .movies: types = ["Movie"]
        case .series: types = ["Episode"]
        case .anime, .live, .favorites: return nil
        }
        guard let items = try? await client.resumeItems(types: types), !items.isEmpty else { return nil }
        return Shelf(id: "weiter", kind: .resume, items: items, isWide: true)
    }

    private func shelf(_ id: String, _ kind: Shelf.Kind, sort: TitleQuery.Sort) async -> Shelf? {
        var pager = await makePager(sort: sort, limit: 30)
        let page = try? await pager.next { [client] in try await client.titles($0, startIndex: $1, limit: $2) }
        guard let page, !page.isEmpty else { return nil }
        return Shelf(id: id, kind: kind, items: Array(page.prefix(20)))
    }
}

/// Inhalt eines Ordners, einer Sammlung oder einer Wiedergabeliste.
@MainActor
@Observable
final class FolderModel {
    let parent: JellyfinItem
    private(set) var items: [JellyfinItem] = []
    private(set) var choices = FilterChoices()
    private(set) var failure: String?
    private(set) var isFinished = false
    var sort = TitleQuery.Sort.name { didSet { if sort != oldValue { restart() } } }
    var isReversed = false { didSet { if isReversed != oldValue { restart() } } }
    var filter = TitleFilter() { didSet { if filter != oldValue { restart() } } }
    var genre: String? { didSet { if genre != oldValue { restart() } } }

    var isFiltered: Bool { filter.isActive || genre != nil }

    private let client: JellyfinClient
    private var pager: TitlePager?
    private var loading: Task<Void, Never>?
    /// Ob der Server die Titel nach ihrer Art herausgibt. Mediatheken aus Plugins können das oft nicht.
    private var knowsTypes: Bool?

    init(client: JellyfinClient, parent: JellyfinItem) {
        self.client = client
        self.parent = parent
    }

    private var types: [String] {
        switch parent.collectionType ?? "" {
        case "movies": ["Movie"]
        case "tvshows": ["Series"]
        default: []
        }
    }

    func open() async {
        guard items.isEmpty else {
            // Nach dem Anschauen stimmen die Häkchen wieder.
            if let states = try? await client.states(of: items.map(\.id)) { items.apply(states) }
            return
        }
        loadMore()
        if !parent.isPlaylist { choices = await client.filterChoices(in: parent.id, types: types) }
    }

    func loadMore() {
        guard loading == nil, !isFinished else { return }
        failure = nil
        loading = Task {
            do {
                if parent.isPlaylist {
                    let found = try await client.playlistItems(parent.id)
                    guard !Task.isCancelled else { return }
                    (items, isFinished) = (found, true)
                } else {
                    var next: TitlePager
                    if let pager { next = pager } else { next = try await makePager() }
                    let page = try await next.next { [client] in try await client.titles($0, startIndex: $1, limit: $2) }
                    guard !Task.isCancelled else { return }
                    pager = next
                    items += page
                    isFinished = next.isFinished || page.isEmpty
                }
            } catch {
                guard !Task.isCancelled else { return }
                if !error.isCancellation { failure = error.localizedDescription }
            }
            loading = nil
        }
    }

    private func restart() {
        loading?.cancel()
        loading = nil
        pager = nil
        items = []
        isFinished = false
        loadMore()
    }

    private func makePager() async throws -> TitlePager {
        let (sort, isReversed, filter, genre) = (sort, isReversed, filter, genre)
        if !types.isEmpty, knowsTypes == nil {
            knowsTypes = try await !client.titles(TitleQuery(types: types, parentId: parent.id), limit: 1).isEmpty
        }
        if knowsTypes == true {
            return TitlePager(try await client.resolved([TitleQuery(types: types, parentId: parent.id, genre: genre, sort: sort, isReversed: isReversed, filter: filter)]))
        }
        // Solche Ordner filtert die App selbst, der Server würde dort Falsches oder gar nichts liefern.
        let started = filter.watched == .started ? Set(try await client.startedSeries()) : []
        return TitlePager([TitleQuery(types: [], parentId: parent.id, sort: sort, isReversed: isReversed, isDeep: false)]) { item in
            filter.includes(item, startedSeries: started) && (genre.map { item.genres?.contains($0) == true } ?? true)
        }
    }
}

/// Alles mit einem Herz, dazu Wiedergabelisten und Sammlungen.
@MainActor
@Observable
final class FavoritesModel {
    private(set) var shelves: [Shelf]?
    private(set) var failure: String?

    private let client: JellyfinClient
    @ObservationIgnored private var loads = 0

    init(client: JellyfinClient) { self.client = client }

    func load() async {
        loads += 1
        let load = loads
        failure = nil
        let client = client
        @Sendable func favorites(_ type: String) async throws -> [JellyfinItem] {
            try await client.titles(TitleQuery(types: [type], filter: TitleFilter(onlyFavorites: true)), limit: 200)
        }
        async let movies = favorites("Movie")
        async let series = favorites("Series")
        async let episodes = favorites("Episode")
        async let videos = favorites("Video")
        // Fehlt dem Server eine dieser Arten, sollen die Favoriten trotzdem erscheinen.
        async let playlists = try? client.lists("Playlist")
        async let collections = try? client.lists("BoxSet")
        do {
            let found = [
                Shelf(id: "filme", kind: .named("Filme"), items: try await movies),
                Shelf(id: "serien", kind: .named("Serien"), items: try await series),
                Shelf(id: "folgen", kind: .named("Folgen"), items: try await episodes, isWide: true),
                Shelf(id: "videos", kind: .named("Videos"), items: try await videos, isWide: true),
                Shelf(id: "playlists", kind: .named("Playlists"), items: await playlists ?? []),
                Shelf(id: "sammlungen", kind: .named("Sammlungen"), items: await collections ?? []),
            ]
            guard load == loads, !Task.isCancelled else { return }
            shelves = found.filter { !$0.items.isEmpty }
        } catch {
            if load == loads, !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

extension [JellyfinItem] {
    /// Setzt den frischen Stand ein, damit Häkchen und Balken nach dem Anschauen stimmen.
    mutating func apply(_ states: [String: JellyfinItem.UserData]) {
        for index in indices {
            if let state = states[self[index].id], state != self[index].userData { self[index].userData = state }
        }
    }
}
