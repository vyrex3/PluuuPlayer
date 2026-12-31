import Foundation

/// Beschreibt eine Auswahl von Titeln über alle Mediatheken hinweg.
public struct TitleQuery: Hashable, Sendable {
    public enum Sort: String, CaseIterable, Codable, Identifiable, Sendable {
        case name, newest, rating, year

        public var id: Self { self }

        func parameters(isReversed: Bool) -> [URLQueryItem] {
            let (key, isAscending) = switch self {
            case .name: ("SortName", true)
            case .newest: ("DateCreated", false)
            case .rating: ("CommunityRating", false)
            case .year: ("PremiereDate", false)
            }
            let order = isAscending != isReversed ? "Ascending" : "Descending"
            return [
                URLQueryItem(name: "sortBy", value: key),
                // Bei Gleichstand bleibt die Reihenfolge fest, sonst kämen beim Blättern Titel doppelt.
                URLQueryItem(name: "sortBy", value: "SortName"),
                URLQueryItem(name: "sortOrder", value: order),
            ]
        }
    }

    public var types: [String]
    public var parentId: String?
    public var genre: String?
    public var tag: String?
    public var sort: Sort
    /// Umgekehrte Reihenfolge, zum Beispiel Z bis A.
    public var isReversed: Bool
    public var filter: TitleFilter
    /// Nur diese Titel.
    public var ids: [String]?
    /// false: nur, was direkt in diesem Ordner liegt.
    public var isDeep: Bool

    public init(
        types: [String], parentId: String? = nil, genre: String? = nil, tag: String? = nil, sort: Sort = .name, isReversed: Bool = false,
        filter: TitleFilter = TitleFilter(), isDeep: Bool = true
    ) {
        self.types = types
        self.parentId = parentId
        self.genre = genre
        self.tag = tag
        self.sort = sort
        self.isReversed = isReversed
        self.filter = filter
        self.isDeep = isDeep
    }
}

/// Blättert durch mehrere Abfragen nacheinander und liefert jeden Titel nur einmal.
public struct TitlePager: Sendable {
    private var queries: [TitleQuery]
    private var startIndex = 0
    private var known: Set<String> = []
    /// Was die laufende Abfrage schon geliefert hat, auch Titel, die nicht passten.
    private var seen: Set<String> = []
    private let limit: Int
    private let includes: @Sendable (JellyfinItem) -> Bool

    public var isFinished: Bool { queries.isEmpty }

    public init(
        _ queries: [TitleQuery], limit: Int = 60, includes: @escaping @Sendable (JellyfinItem) -> Bool = { _ in true }
    ) {
        self.queries = queries
        self.limit = limit
        self.includes = includes
    }

    /// Die nächsten Titel. Leer nur dann, wenn es keine mehr gibt.
    public mutating func next(
        load: (_ query: TitleQuery, _ startIndex: Int, _ limit: Int) async throws -> [JellyfinItem]
    ) async throws -> [JellyfinItem] {
        while let query = queries.first {
            let page = try await load(query, startIndex, limit)
            startIndex += page.count
            // Manche Plugins können nicht blättern und schicken immer dieselbe Seite. Ohne etwas Neues ist hier Schluss.
            let before = seen.count
            seen.formUnion(page.map(\.id))
            if page.count < limit || seen.count == before {
                queries.removeFirst()
                startIndex = 0
                seen = []
            }
            let fresh = page.filter { includes($0) && known.insert($0.id).inserted }
            if !fresh.isEmpty { return fresh }
        }
        return []
    }
}
