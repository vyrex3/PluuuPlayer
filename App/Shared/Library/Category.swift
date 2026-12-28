import JellyfinKit
import Observation
import SwiftUI

/// Bereiche, nach denen die App alle Mediatheken sortiert.
enum Category: String, CaseIterable, Identifiable, Hashable {
    case movies, series, anime, live

    var id: Self { self }

    var title: String {
        switch self {
        case .movies: "Filme"
        case .series: "Serien"
        case .anime: "Anime"
        case .live: "Live-TV"
        }
    }

    var symbol: String {
        switch self {
        case .movies: "film.fill"
        case .series: "tv.fill"
        case .anime: "sparkles.tv.fill"
        case .live: "antenna.radiowaves.left.and.right"
        }
    }

    var types: [String] {
        switch self {
        case .movies: ["Movie"]
        case .series: ["Series"]
        case .anime: ["Series", "Movie"]
        case .live: []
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
        await loadShelves()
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
                if let pager { next = pager } else { next = await makePager(sort: sort, genre: genre) }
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

    private func makePager(sort: TitleQuery.Sort, genre: String?, limit: Int = 60) async -> TitlePager {
        guard category == .anime else {
            // Anime hat eine eigene Kategorie und soll hier nicht noch einmal auftauchen.
            return TitlePager([TitleQuery(types: category.types, genre: genre, sort: sort)], limit: limit) { !$0.isAnime }
        }
        if animeLibraries == nil {
            animeLibraries = try? await client.libraries()
                .filter { $0.isVideoLibrary && $0.title.localizedCaseInsensitiveContains("anime") }.map(\.id)
        }
        let libraries = Set(animeLibraries ?? [])
        let own = libraries.sorted().map { TitleQuery(types: category.types, parentId: $0, genre: genre, sort: sort) }
        if let genre {
            // Der Server kann nicht nach zwei Genres zugleich suchen, deshalb sortiert die App den Rest aus.
            let all = TitlePager([TitleQuery(types: category.types, genre: genre, sort: sort)], limit: limit) { $0.isAnime }
            return own.isEmpty ? all : TitlePager(own, limit: limit)
        }
        return TitlePager(own + [
            TitleQuery(types: category.types, genre: "Anime", sort: sort),
            TitleQuery(types: category.types, tag: "anime", sort: sort),
        ], limit: limit)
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
        case .anime, .live: return nil
        }
        guard let items = try? await client.resumeItems(types: types), !items.isEmpty else { return nil }
        return Shelf(id: "weiter", kind: .resume, items: items, isWide: true)
    }

    private func shelf(_ id: String, _ kind: Shelf.Kind, sort: TitleQuery.Sort) async -> Shelf? {
        var pager = await makePager(sort: sort, genre: nil, limit: 30)
        let page = try? await pager.next { [client] in try await client.titles($0, startIndex: $1, limit: $2) }
        guard let page, !page.isEmpty else { return nil }
        return Shelf(id: id, kind: kind, items: Array(page.prefix(20)))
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
