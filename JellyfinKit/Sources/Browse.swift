import Foundation

/// Ein Jahr oder ein ganzes Jahrzehnt.
public struct Era: Hashable, Codable, Identifiable, Sendable {
    public let first: Int
    public let last: Int

    public init(_ first: Int, _ last: Int? = nil) { (self.first, self.last) = (first, last ?? first) }

    public var id: String { "\(first)-\(last)" }
    public var title: String { first == last ? String(first) : "\(first)er" }
    public var years: [Int] { Array(first ... last) }

    /// Das laufende Jahrzehnt Jahr für Jahr, davor ganze Jahrzehnte. So bleibt die Auswahl auch mit der Fernbedienung kurz.
    public static func choices(_ years: [Int]) -> [Era] {
        let known = Set(years.filter { $0 > 1800 }).sorted(by: >)
        guard let newest = known.first else { return [] }
        let border = newest / 10 * 10
        var decades: [Int] = []
        for year in known where year < border && decades.last != year / 10 * 10 { decades.append(year / 10 * 10) }
        return known.filter { $0 >= border }.map { Era($0) } + decades.map { Era($0, $0 + 9) }
    }
}

/// Welche Titel einer Liste zu sehen sind.
public struct TitleFilter: Hashable, Sendable {
    public enum Watched: String, CaseIterable, Identifiable, Sendable {
        case all, unplayed, started, played

        public var id: Self { self }

        public var title: String {
            switch self {
            case .all: "Alle"
            case .unplayed: "Ungesehen"
            case .started: "Angefangen"
            case .played: "Gesehen"
            }
        }

        var name: String? {
            switch self {
            case .all: nil
            case .unplayed: "IsUnplayed"
            case .started: "IsResumable"
            case .played: "IsPlayed"
            }
        }
    }

    public var watched = Watched.all
    public var onlyFavorites = false
    public var era: Era?
    /// Altersfreigabe, genau wie sie der Server nennt.
    public var rating: String?

    public init(watched: Watched = .all, onlyFavorites: Bool = false, era: Era? = nil, rating: String? = nil) {
        (self.watched, self.onlyFavorites, self.era, self.rating) = (watched, onlyFavorites, era, rating)
    }

    public var isActive: Bool { self != TitleFilter() }

    /// Dieselbe Auswahl auf dem Gerät, für Ordner, die der Server nicht filtern kann.
    /// - Parameter startedSeries: Serien, von denen schon etwas gesehen ist. Am Titel selbst steht das nicht.
    public func includes(_ item: JellyfinItem, startedSeries: Set<String> = []) -> Bool {
        let state = item.userData, isPlayed = state?.played == true
        let fits = switch watched {
        case .all: true
        case .unplayed: !isPlayed
        case .played: isPlayed
        case .started: item.kind == .series ? startedSeries.contains(item.id) : !isPlayed && item.resumeSeconds > 0
        }
        return fits && (!onlyFavorites || state?.isFavorite == true)
            && (era.map { ($0.first ... $0.last).contains(item.productionYear ?? 0) } ?? true)
            && (rating.map { $0 == item.officialRating } ?? true)
    }

    func parameters(isStarted: Bool) -> [URLQueryItem] {
        // Welche Serien angefangen sind, steht schon in den Kennungen.
        let filters = [isStarted ? nil : watched.name, onlyFavorites ? "IsFavorite" : nil].compactMap { $0 }
        return filters.map { URLQueryItem(name: "filters", value: $0) }
            + (era?.years ?? []).map { URLQueryItem(name: "years", value: String($0)) }
            + (rating.map { [URLQueryItem(name: "officialRatings", value: $0)] } ?? [])
    }
}

/// Was es in einer Liste zum Filtern gibt.
public struct FilterChoices: Equatable, Sendable {
    public var genres: [String] = []
    public var eras: [Era] = []
    public var ratings: [String] = []

    public init() {}
}

extension JellyfinClient {
    /// Jahre, Altersfreigaben und Genres, die in dieser Liste vorkommen. Kann der Server das nicht, bleibt die Auswahl leer.
    public func filterChoices(in parentId: String? = nil, types: [String]) async -> FilterChoices {
        struct Found: Decodable { let genres: [String]?, officialRatings: [String]?, years: [Int]? }
        var query = userQuery + types.map { URLQueryItem(name: "includeItemTypes", value: $0) }
        if let parentId { query.append(URLQueryItem(name: "parentId", value: parentId)) }
        var choices = FilterChoices()
        guard let found: Found = try? await send("GET", "/Items/Filters", query: query) else { return choices }
        choices.genres = (found.genres ?? []).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        choices.ratings = (found.officialRatings ?? []).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        choices.eras = Era.choices(found.years ?? [])
        return choices
    }

    /// Serien, von denen schon etwas gesehen ist und noch etwas fehlt. Neueste zuerst.
    public func startedSeries() async throws -> [String] {
        async let next = nextUp(limit: 200)
        async let open = resumeItems(types: ["Episode"], limit: 200)
        var known: Set<String> = []
        return try await (open + next).compactMap(\.seriesId).filter { known.insert($0).inserted }
    }

    /// Macht aus Abfragen solche, die der Server versteht. Ob eine Serie gesehen ist, weiß er nur, wenn er nach nichts anderem gefragt wird.
    public func resolved(_ queries: [TitleQuery]) async throws -> [TitleQuery] {
        var started: [String]?
        var result: [TitleQuery] = []
        for query in queries {
            guard query.filter.watched != .all, !query.types.isEmpty else { result.append(query); continue }
            for type in query.types {
                var single = query
                single.types = [type]
                guard type == "Series", query.filter.watched == .started else { result.append(single); continue }
                if started == nil { started = try await startedSeries() }
                let ids = started ?? []
                // Die Kennungen stehen in der Adresse, deshalb höchstens hundert auf einmal.
                for start in stride(from: 0, to: ids.count, by: 100) {
                    single.ids = Array(ids[start ..< min(start + 100, ids.count)])
                    result.append(single)
                }
            }
        }
        return result
    }

    /// Sammlungen und Wiedergabelisten, alle oder passend zu einem Suchwort.
    public func lists(_ type: String, matching term: String? = nil, limit: Int = 200) async throws -> [JellyfinItem] {
        // Wiedergabelisten mit Musik kann die App nicht abspielen.
        try await items(types: [type], searchTerm: term, limit: limit).items.filter { $0.mediaType != "Audio" }
    }

    /// Inhalt einer Wiedergabeliste in ihrer Reihenfolge, nur was die App abspielen kann.
    public func playlistItems(_ playlistId: String) async throws -> [JellyfinItem] {
        var found: [JellyfinItem] = []
        while true {
            let page: ItemsPage = try await send("GET", "/Playlists/\(playlistId)/Items", query: userQuery + [
                URLQueryItem(name: "startIndex", value: String(found.count)), URLQueryItem(name: "limit", value: "200"),
            ])
            let known = Set(found.map(\.id))
            let isNew = page.items.contains { !known.contains($0.id) }
            found += page.items
            if page.items.count < 200 || !isNew { break }
        }
        var known: Set<String> = []
        return found.filter { $0.isPlayable && known.insert($0.id).inserted }
    }
}
