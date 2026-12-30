import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum DiscoverKind: String, Codable, Sendable {
    case movie, show, anime
}

/// Ein Titel aus dem Katalog eines Dienstes, für den Bereich „Erkunden“.
public struct DiscoverItem: Codable, Hashable, Identifiable, Sendable {
    public var service: TrackerService
    /// Nummer beim Dienst. Filme und Serien zählen dort getrennt.
    public var number: String
    public var kind: DiscoverKind
    public var title: String
    public var otherTitle: String?
    public var year: Int?
    public var poster: String?
    public var backdrop: String?
    /// Von 0 bis 10.
    public var rating: Double?
    public var minutes: Int?
    public var episodes: Int?
    public var overview: String?
    public var genres: [String] = []
    public var trailer: String?
    public var link: String?
    /// Was die Liste über den Titel sagt, etwa „2.172 schauen gerade“.
    public var note: String?
    /// Nächste Folge, etwa „S2 E3“.
    public var episode: String?
    public var date: Date?
    /// Kennungen, Schlüssel klein geschrieben: "imdb", "tmdb", "tvdb", "anilist", "mal".
    public var ids: [String: String] = [:]

    public var isMovie: Bool { kind == .movie }
    public var id: String { "\(service.rawValue)-\(isMovie ? "film" : "serie")-\(number)" }
}

extension DiscoverItem {
    /// Ein Titel vom eigenen Server, der bei einem Dienst bewertet oder gemerkt werden soll.
    public init(_ service: TrackerService, number: String, kind: DiscoverKind, title: String, year: Int?, ids: [String: String]) {
        self.init(service: service, number: number, kind: kind, title: title)
        (self.year, self.ids) = (year, ids)
    }
}

/// Eine Reihe im Bereich „Erkunden“.
public struct DiscoverRow: Hashable, Identifiable, Sendable {
    public static let watchlist = "merkliste"
    public static let upcoming = "demnaechst"

    public let id: String
    public let title: String
    /// Gibt es nur mit Anmeldung, etwa die Merkliste.
    public var needsLogin = false
    /// Lässt sich über die erste Seite hinaus blättern.
    public var hasMore = true
    /// nil: gemischt.
    public var isMovies: Bool?

    public init(_ id: String, _ title: String, needsLogin: Bool = false, hasMore: Bool = true, isMovies: Bool? = nil) {
        self.id = id
        self.title = title
        self.needsLogin = needsLogin
        self.hasMore = hasMore
        self.isMovies = isMovies
    }
}

public struct DiscoverPage: Codable, Equatable, Sendable {
    public var items: [DiscoverItem]
    /// Wie viele es insgesamt gibt, falls der Dienst es sagt.
    public var total: Int?
    public var hasMore: Bool

    public init(_ items: [DiscoverItem] = [], total: Int? = nil, hasMore: Bool = false) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
    }
}

public struct DiscoverDetails: Sendable {
    public let item: DiscoverItem
    public let related: [DiscoverItem]
}

extension DiscoverRow {
    public static let services: [TrackerService] = [.trakt, .simkl, .weTrakr, .aniList]

    /// Simkl verlangt, dass seine Listen den Namen und das Wort „Trending“ oder „Popular“ im Titel tragen.
    public static func all(for service: TrackerService) -> [DiscoverRow] {
        let list = DiscoverRow(watchlist, "Merkliste", needsLogin: true, hasMore: false)
        let next = DiscoverRow(upcoming, "Demnächst", needsLogin: true, hasMore: false, isMovies: service == .aniList ? nil : false)
        func movies(_ id: String, _ title: String) -> DiscoverRow { DiscoverRow("\(id)-filme", title, isMovies: true) }
        func shows(_ id: String, _ title: String) -> DiscoverRow { DiscoverRow("\(id)-serien", title, isMovies: false) }
        switch service {
        case .trakt:
            return [
                list, next,
                DiscoverRow("empfohlen-filme", "Empfohlene Filme", needsLogin: true, hasMore: false, isMovies: true),
                DiscoverRow("empfohlen-serien", "Empfohlene Serien", needsLogin: true, hasMore: false, isMovies: false),
                movies("angesagt", "Angesagte Filme"), shows("angesagt", "Angesagte Serien"),
                movies("beliebt", "Beliebte Filme"), shows("beliebt", "Beliebte Serien"),
                movies("erwartet", "Heiß erwartete Filme"), shows("erwartet", "Heiß erwartete Serien"),
                DiscoverRow("kino", "An der Kinokasse", hasMore: false, isMovies: true),
            ]
        case .simkl:
            return [
                list, movies("heute", "Simkl Trending: Filme"), shows("heute", "Simkl Trending: Serien"),
                DiscoverRow("heute-anime", "Simkl Trending: Anime", isMovies: false),
                movies("monat", "Simkl Popular: Filme des Monats"), shows("monat", "Simkl Popular: Serien des Monats"),
                DiscoverRow("monat-anime", "Simkl Popular: Anime des Monats", isMovies: false),
                DiscoverRow("heimkino", "Neu fürs Heimkino", isMovies: true),
            ]
        case .weTrakr:
            return [
                list, next, DiscoverRow("passend", "Passend zu deiner Merkliste", needsLogin: true, hasMore: false),
                movies("angesagt", "Angesagte Filme"), shows("angesagt", "Angesagte Serien"),
                movies("beliebt", "Beliebte Filme"), shows("beliebt", "Beliebte Serien"),
                movies("vorgemerkt", "Oft vorgemerkte Filme"), shows("vorgemerkt", "Oft vorgemerkte Serien"),
            ]
        case .aniList:
            return [
                list, next, DiscoverRow("empfohlen", "Empfohlen für dich", needsLogin: true, hasMore: false),
                DiscoverRow("angesagt", "Gerade angesagt"), DiscoverRow("season", "Beliebt in dieser Season"),
                DiscoverRow("naechste", "Nächste Season"), DiscoverRow("beste", "Bestbewertet"),
                DiscoverRow("filme", "Anime-Filme", isMovies: true),
            ]
        case .myAnimeList:
            return []
        }
    }
}

extension DiscoverRow {
    /// Reihen der eigenen Bibliothek. Selbst angelegte Listen kommen mit `ownLists` dazu.
    public static func library(for service: TrackerService) -> [DiscoverRow] {
        guard service == .trakt else { return [] }
        func row(_ id: String, _ title: String, _ isMovies: Bool) -> DiscoverRow { DiscoverRow(id, title, needsLogin: true, hasMore: false, isMovies: isMovies) }
        return [
            DiscoverRow(watchlist, "Merkliste", needsLogin: true, hasMore: false), row("sammlung-filme", "Deine Filme", true), row("sammlung-serien", "Deine Serien", false),
            row("gesehen-filme", "Gesehene Filme", true), row("gesehen-serien", "Gesehene Serien", false), row("bewertet-filme", "Bewertete Filme", true), row("bewertet-serien", "Bewertete Serien", false),
        ]
    }
}

// MARK: - Abfragen

/// Kataloge der Dienste: Merkliste, Empfehlungen, Angesagtes, Suche.
extension TrackerClient {
    private static let pageSize = 40

    /// Lädt eine Seite einer Reihe. Seiten beginnen bei 1.
    public func load(_ row: DiscoverRow, page: Int = 1, token: TrackerToken? = nil) async throws -> DiscoverPage {
        switch service {
        case .trakt: try await loadTrakt(row.id, page, token)
        case .simkl: try await loadSimkl(row.id, page, token)
        case .weTrakr: try await loadWeTrakr(row.id, page, token)
        case .aniList: try await loadAniList([row], page, token)[row.id] ?? DiscoverPage()
        case .myAnimeList: DiscoverPage()
        }
    }

    /// Lädt mehrere Reihen und meldet jede, sobald sie da ist.
    /// AniList erlaubt nur 30 Anfragen in der Minute, dort holt eine Anfrage alle auf einmal.
    public func loadAll(
        _ rows: [DiscoverRow], token: TrackerToken?,
        found: @escaping @Sendable (DiscoverRow, Result<DiscoverPage, any Error>) async -> Void
    ) async {
        let wanted = rows.filter { !$0.needsLogin || token != nil }
        let (own, open) = (wanted.filter(\.needsLogin), wanted.filter { !$0.needsLogin })
        if service == .aniList {
            for group in [own, open] where !group.isEmpty {
                do {
                    let pages = try await loadAniList(group, 1, token)
                    for row in group { await found(row, .success(pages[row.id] ?? DiscoverPage())) }
                } catch {
                    for row in group { await found(row, .failure(error)) }
                }
            }
            return
        }
        @Sendable func one(_ row: DiscoverRow) async {
            do { await found(row, .success(try await load(row, token: token))) } catch { await found(row, .failure(error)) }
        }
        await withTaskGroup(of: Void.self) { group in
            // Eigene Listen nacheinander, so verlangt es Simkl. Der Rest liegt fertig bereit und darf gleichzeitig kommen.
            group.addTask { for row in own { await one(row) } }
            for row in open { group.addTask { await one(row) } }
        }
    }

    /// Simkl sucht nur für angemeldete Benutzer.
    public var searchNeedsLogin: Bool { service == .simkl }

    public func searchTitles(_ term: String, page: Int = 1, token: TrackerToken? = nil) async throws -> DiscoverPage {
        let size = Self.pageSize
        switch service {
        case .trakt:
            let path = "/search/movie,show?query=\(Self.encoded(term))&extended=full,images&page=\(page)&limit=\(size)"
            return try await getTrakt(path, token).page(page) { Self.trakt($0) }
        case .simkl:
            let fields = [("q", term), ("extended", "full"), ("page", "\(page)"), ("limit", "\(size)")]
            return try await getSimkl("https://api.simkl.com/search/all", token, fields).page(page) { Self.simkl($0, nil) }
        case .weTrakr:
            let path = "/search?q=\(Self.encoded(term))&filter_type=media&page=\(page)&limit=\(size)"
            return try await getWeTrakr(path, token).page(page) { Self.weTrakr($0) }
        case .aniList, .myAnimeList:
            let data = try await graphQLNode("""
            query($t:String,$p:Int){ Page(page:$p,perPage:\(size)){ pageInfo { hasNextPage }
            media(search:$t,type:ANIME,isAdult:false,sort:SEARCH_MATCH){ \(Self.mediaFields) } } }
            """, ["t": .string(term), "p": .int(page)])
            return Self.aniListPage(data["Page"])
        }
    }

    /// Beschreibung, Trailer und ähnliche Titel. Was nicht zu bekommen ist, bleibt, wie es war.
    public func details(of item: DiscoverItem) async -> DiscoverDetails {
        do {
            let (found, related) = try await loadDetails(item)
            // Was nur die Liste wusste, bleibt stehen.
            var full = found ?? item
            full.note = item.note
            full.date = item.date
            full.episode = item.episode
            return DiscoverDetails(item: full, related: related)
        } catch {
            return DiscoverDetails(item: item, related: [])
        }
    }

    private func loadDetails(_ item: DiscoverItem) async throws -> (DiscoverItem?, [DiscoverItem]) {
        switch service {
        case .trakt:
            let path = "/\(item.isMovie ? "movies" : "shows")/\(item.number)"
            async let german = try? getTrakt(path + "/translations/de", nil)
            async let related = try? getTrakt(path + "/related?extended=full,images&limit=20", nil)
            var found = try await Self.trakt(getTrakt(path + "?extended=full,images", nil).json, item.kind)
            // Die Listen gibt es nur auf Englisch, zu jedem Titel aber fast immer auch eine deutsche Beschreibung.
            let local = await german?.json.list ?? []
            let english = found?.title
            if let title = local.lazy.compactMap({ $0["title"].text }).first, title != english {
                found?.otherTitle = english
                found?.title = title
            }
            if let overview = local.lazy.compactMap({ $0["overview"].text }).first { found?.overview = overview }
            return (found, Self.items(await related?.json) { Self.trakt($0, item.kind) })
        case .simkl:
            let folder = Self.simklFolder(item.kind)
            let json = try await getSimkl("https://api.simkl.com/\(folder)/\(item.number)", nil, [("extended", "full")]).json
            return (Self.simkl(json, item.kind), Self.items(json["users_recommendations"]) { Self.simkl($0, item.kind) })
        case .weTrakr:
            let (kind, level) = item.isMovie ? ("movies", "movie") : ("shows", "show")
            async let related = try? getWeTrakr("/\(kind)/\(item.number)/similar?limit=20&extended=\(level)_level_1", nil)
            let path = "/\(kind)/\(item.number)?append=videos&extended=\(level)_level_1,\(level)_level_2"
            let found = try await Self.weTrakr(getWeTrakr(path, nil).json)
            return (found, Self.items(await related?.json) { Self.weTrakr($0) })
        case .aniList, .myAnimeList:
            let media = try await graphQLNode("""
            query($id:Int){ Media(id:$id){ \(Self.mediaFields)
            recommendations(sort:RATING_DESC,perPage:20){ nodes { mediaRecommendation { type isAdult \(Self.mediaFields) } } } } }
            """, ["id": .int(Int(item.number) ?? 0)])["Media"]
            return (Self.aniList(media), Self.items(media["recommendations"]["nodes"]) { Self.recommendation($0["mediaRecommendation"]) })
        }
    }

    // MARK: Merkliste und Bewertung

    /// Setzt einen Titel auf die Merkliste oder nimmt ihn herunter.
    public func setWatchlist(_ item: DiscoverItem, _ isOn: Bool, token: TrackerToken) async throws {
        guard service == .aniList else {
            let (_, status) = try await send(watchlistRequest(item, isOn, token: token))
            return try Self.check(status)
        }
        let id = JSONValue.int(Int(item.number) ?? 0)
        let query = "query($id:Int){ Media(id:$id){ mediaListEntry { id status } } }"
        let entry = try await graphQLNode(query, ["id": id], token: token)["Media"]["mediaListEntry"]
        let status = entry["status"].text
        if isOn {
            // Läuft oder fertig soll nie wieder zu „geplant“ werden.
            guard status == nil || status == "PLANNING" else { throw TrackerError.alreadyListed }
            guard status == nil else { return }
            _ = try await graphQLNode("mutation($id:Int){ SaveMediaListEntry(mediaId:$id, status:PLANNING){ id } }", ["id": id], token: token)
        } else if status == "PLANNING", let entryID = entry["id"].int {
            _ = try await graphQLNode("mutation($id:Int){ DeleteMediaListEntry(id:$id){ deleted } }", ["id": .int(entryID)], token: token)
        }
    }

    func watchlistRequest(_ item: DiscoverItem, _ isOn: Bool, token: TrackerToken) throws -> URLRequest {
        switch service {
        case .trakt:
            try entryRequest("https://api.trakt.tv/sync/watchlist" + (isOn ? "" : "/remove"), item, [:], token)
        case .simkl:
            try entryRequest(
                simklAddress("https://api.simkl.com/sync/" + (isOn ? "add-to-list" : "history/remove")), item,
                isOn ? ["to": .string("plantowatch")] : [:], token
            )
        default:
            try entryRequest("https://api.wetrakr.com/sync/tracking" + (isOn ? "" : "/remove"), item, ["status": .string("planning")], token)
        }
    }

    /// Bewertet mit 1 bis 10.
    public func rate(_ item: DiscoverItem, stars: Int, token: TrackerToken) async throws {
        guard service == .aniList else {
            let (_, status) = try await send(rateRequest(item, stars: stars, token: token))
            return try Self.check(status)
        }
        _ = try await graphQLNode(
            "mutation($id:Int,$s:Int){ SaveMediaListEntry(mediaId:$id, scoreRaw:$s){ id } }",
            ["id": .int(Int(item.number) ?? 0), "s": .int(min(max(stars, 1), 10) * 10)], token: token
        )
    }

    func rateRequest(_ item: DiscoverItem, stars: Int, token: TrackerToken) throws -> URLRequest {
        let address = switch service {
        case .trakt: "https://api.trakt.tv/sync/ratings"
        case .simkl: simklAddress("https://api.simkl.com/sync/ratings")
        default: "https://api.wetrakr.com/sync/ratings"
        }
        return try entryRequest(address, item, ["rating": .int(min(max(stars, 1), 10))], token)
    }

    /// Schickt einen Titel unter „movies“, „shows“ oder „anime“, mit den Kennungen, an denen der Dienst ihn sicher erkennt.
    private func entryRequest(
        _ address: String, _ item: DiscoverItem, _ more: [String: JSONValue], _ token: TrackerToken
    ) throws -> URLRequest {
        let group = item.isMovie ? "movies" : item.kind == .anime && service == .simkl ? "anime" : "shows"
        var entry = more
        if service != .weTrakr, let number = Int(item.number) {
            entry["ids"] = .object([service.rawValue: .int(number)])
        } else {
            entry["ids"] = .object(Self.jsonIDs(item.ids))
        }
        var request = try jsonRequest(address, [group: .array([.object(entry)])])
        request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Nimmt einen Titel in die eigene Sammlung auf oder wieder heraus. Das kennt nur Trakt.
    public func setCollection(_ item: DiscoverItem, _ isOn: Bool, token: TrackerToken) async throws {
        let (_, status) = try await send(collectionRequest(item, isOn, token: token))
        try Self.check(status)
    }

    func collectionRequest(_ item: DiscoverItem, _ isOn: Bool, token: TrackerToken) throws -> URLRequest {
        try entryRequest("https://api.trakt.tv/sync/collection" + (isOn ? "" : "/remove"), item, [:], token)
    }

    // MARK: Trakt

    /// Vorsilbe für selbst angelegte Listen.
    private static let ownList = "eigene-"

    /// Eigene Listen, die jemand bei Trakt angelegt hat.
    public func ownLists(token: TrackerToken) async throws -> [DiscoverRow] {
        guard service == .trakt else { return [] }
        return try await getTrakt("/users/me/lists?page=1&limit=50", token).json.list.compactMap { list in
            guard let id = list["ids"]["trakt"].id, (list["item_count"].int ?? 0) > 0 else { return nil }
            return DiscoverRow(Self.ownList + id, list["name"].text ?? "Liste", needsLogin: true, hasMore: false)
        }
    }

    /// Sammlung, Gesehenes und Bewertungen.
    private func loadLibrary(_ row: String, _ token: TrackerToken?) async throws -> DiscoverPage {
        let isMovie = row.hasSuffix("filme"), type = isMovie ? "movies" : "shows"
        let isRating = row.hasPrefix("bewertet")
        let (path, moment) = if row.hasPrefix("sammlung") { ("/sync/collection/\(type)", isMovie ? "collected_at" : "last_collected_at") }
            else if row.hasPrefix("gesehen") { ("/sync/watched/\(type)", "last_watched_at") }
            else if isRating { ("/sync/ratings/\(type)", "rated_at") }
            else { ("/users/me/lists/\(row.dropFirst(Self.ownList.count))/items", "listed_at") }
        // Bei Serien kämen sonst alle Folgen mit.
        let extended = !isMovie && !isRating ? "full,images,noseasons" : "full,images"
        let entries = try await getTrakt("\(path)?extended=\(extended)&page=1&limit=1000", token).json.list
            .sorted { ($0[moment].date ?? .distantPast) > ($1[moment].date ?? .distantPast) }
        let found = Self.unique(entries.compactMap { entry in
            var item = Self.trakt(entry, isMovie ? .movie : .show)
            if isRating { item?.note = entry["rating"].int.map { "Deine Wertung: \($0)" } }
            if row == "gesehen-filme" { item?.note = entry["plays"].int.flatMap { $0 > 1 ? "\($0)-mal gesehen" : nil } }
            return item
        })
        return DiscoverPage(found, total: found.count)
    }

    private func loadTrakt(_ row: String, _ page: Int, _ token: TrackerToken?) async throws -> DiscoverPage {
        if ["sammlung-", "gesehen-", "bewertet-", Self.ownList].contains(where: row.hasPrefix) { return try await loadLibrary(row, token) }
        let full = "extended=full,images"
        let kind: DiscoverKind = row.hasSuffix("filme") || row == "kino" ? .movie : .show
        let type = kind == .movie ? "movies" : "shows"
        switch row {
        case DiscoverRow.watchlist:
            let entries = try await getTrakt("/sync/watchlist?\(full)&page=1&limit=250", token).json.list
            let newest = entries.sorted { ($0["listed_at"].date ?? .distantPast) > ($1["listed_at"].date ?? .distantPast) }
            let saved = Self.unique(newest.compactMap { Self.trakt($0) })
            return DiscoverPage(saved, total: saved.count)
        case DiscoverRow.upcoming:
            let entries = try await getTrakt("/calendars/my/shows/\(Self.day(.now))/14?\(full)", token).json.list
            return DiscoverPage(Self.onePerShow(entries.compactMap { entry in
                var item = Self.trakt(entry)
                item?.date = entry["first_aired"].date
                item?.episode = Self.episodeName(entry["episode"], "season", "number")
                return item
            }))
        case "empfohlen-filme", "empfohlen-serien":
            let path = "/recommendations/\(type)?\(full)&limit=\(Self.pageSize)&ignore_collected=true&ignore_watchlisted=true"
            return try await DiscoverPage(Self.items(getTrakt(path, token).json) { Self.trakt($0, kind) })
        case "kino":
            return try await DiscoverPage(Self.items(getTrakt("/movies/boxoffice?\(full)", nil).json) { entry in
                var item = Self.trakt(entry)
                item?.note = entry["revenue"].number.map { "\(Self.oneDigit($0 / 1_000_000)) Mio. $ am Wochenende" }
                return item
            })
        default:
            let list = row.hasPrefix("angesagt") ? "trending" : row.hasPrefix("beliebt") ? "popular" : "anticipated"
            return try await getTrakt("/\(type)/\(list)?\(full)&page=\(page)&limit=\(Self.pageSize)", nil).page(page) { Self.trakt($0, kind) }
        }
    }

    private func getTrakt(_ path: String, _ token: TrackerToken?) async throws -> Answer {
        try await get("https://api.trakt.tv" + path, token)
    }

    /// - Parameter entry: Der Titel selbst oder ein Eintrag, der ihn unter "movie" oder "show" enthält.
    static func trakt(_ entry: JSONNode, _ kind: DiscoverKind = .movie) -> DiscoverItem? {
        let isMovie = entry["movie"].isObject, isShow = entry["show"].isObject
        let media = isMovie ? entry["movie"] : isShow ? entry["show"] : entry
        let ids = media["ids"]
        guard let id = ids["trakt"].id, let title = media["title"].text else { return nil }
        func image(_ name: String) -> String? {
            media["images"][name].list.first?.text.map { $0.hasPrefix("http") ? $0 : "https://" + $0 }
        }
        var item = DiscoverItem(service: .trakt, number: id, kind: isMovie ? .movie : isShow ? .show : kind, title: title)
        item.otherTitle = other(media["original_title"].text, title)
        item.year = media["year"].int
        item.poster = image("poster")
        item.backdrop = image("fanart")
        item.rating = score(media["rating"].number)
        item.minutes = media["runtime"].positive
        item.episodes = media["aired_episodes"].positive
        item.overview = media["overview"].text
        item.genres = genreNames(media)
        item.trailer = media["trailer"].text
        item.link = "https://trakt.tv/\(item.isMovie ? "movies" : "shows")/\(ids["slug"].text ?? id)"
        item.ids = knownIDs(ids)
        item.note = entry["watchers"].int.map { "\(grouped($0)) schauen gerade" } ?? entry["list_count"].int.map { "Auf \(grouped($0)) Listen" }
        return item
    }

    // MARK: Simkl

    private func loadSimkl(_ row: String, _ page: Int, _ token: TrackerToken?) async throws -> DiscoverPage {
        if row == DiscoverRow.watchlist {
            var all: [(item: DiscoverItem, added: Date)] = []
            for (path, kind) in [("movies", DiscoverKind.movie), ("shows", .show), ("anime", .anime)] {
                let json = try await getSimkl("https://api.simkl.com/sync/all-items/\(path)/plantowatch", token, [("extended", "ids_only")]).json
                for entry in ["movies", "shows", "anime"].flatMap({ json[$0].list }) {
                    let media = ["movie", "show", "anime"].lazy.map { entry[$0] }.first { $0.isObject }
                    if let item = media.flatMap({ Self.simkl($0, kind) }) { all.append((item, entry["added_to_watchlist_at"].date ?? .distantPast)) }
                }
            }
            let items = Self.unique(all.sorted { $0.added > $1.added }.map(\.item))
            return DiscoverPage(items, total: items.count)
        }
        let kind: DiscoverKind = row.hasSuffix("serien") ? .show : row.hasSuffix("anime") ? .anime : .movie
        // Die erste Seite kommt aus der kleinen Datei. Erst wer weiterblättert, braucht die große mit 500 Titeln.
        let size = page == 1 ? 100 : 500
        let span = row.hasPrefix("heute") ? "today" : "month"
        let address = row == "heimkino" ? "https://data.simkl.in/discover/dvd/releases_\(size).json"
            : "https://data.simkl.in/discover/trending/\(Self.simklFolder(kind))/\(span)_\(size).json"
        let found = try await Self.items(getSimkl(address, nil).json) { entry in
            var item = Self.simkl(entry, kind)
            if row != "heimkino" { item?.note = entry["watched"].positive.map { "\(Self.grouped($0)) Zuschauer" } }
            return item
        }
        let end = page * Self.pageSize
        return DiscoverPage(
            Array(found.dropFirst(end - Self.pageSize).prefix(Self.pageSize)), total: page == 1 ? nil : found.count,
            hasMore: end < 500 && (page == 1 || found.count > end)
        )
    }

    private static func simklFolder(_ kind: DiscoverKind) -> String {
        switch kind {
        case .movie: "movies"
        case .show: "tv"
        case .anime: "anime"
        }
    }

    private func simklAddress(_ address: String, _ fields: [(String, String)] = []) -> String {
        address + "?" + Self.form(fields + [("client_id", clientID), ("app-name", "pluuu-player"), ("app-version", appVersion)])
    }

    private func getSimkl(_ address: String, _ token: TrackerToken?, _ fields: [(String, String)] = []) async throws -> Answer {
        try await get(simklAddress(address, fields), token)
    }

    /// - Parameter kind: nil: steht beim Eintrag selbst.
    static func simkl(_ entry: JSONNode, _ kind: DiscoverKind?) -> DiscoverItem? {
        let ids = entry["ids"]
        guard let id = ids["simkl_id"].id ?? ids["simkl"].id, let title = entry["title"].text else { return nil }
        let genres = entry["genres"].list.compactMap(\.text)
        // Titel für Erwachsene haben in Vorschlägen nichts verloren.
        guard !genres.contains(where: { $0 == "Hentai" || $0 == "Erotica" }) else { return nil }
        let type = entry["endpoint_type"].text ?? entry["type"].text
        let own: DiscoverKind = type == "movies" || type == "movie" ? .movie : type == "anime" ? .anime : .show
        var item = DiscoverItem(service: .simkl, number: id, kind: kind ?? own, title: entry["title_en"].text ?? title)
        item.otherTitle = other(entry["title_romaji"].text, title)
        let release = entry["release_date"].text ?? ""
        item.year = entry["year"].int ?? Int(release.contains("/") ? release.suffix(4) : release.prefix(4))
        item.poster = entry["poster"].text.map { "https://wsrv.nl/?url=https://simkl.in/posters/\($0)_m.webp&q=90" }
        item.backdrop = entry["fanart"].text.map { "https://wsrv.nl/?url=https://simkl.in/fanart/\($0)_medium.webp&q=90" }
        item.rating = ["imdb", "simkl", "mal"].lazy.compactMap { score(entry["ratings"][$0]["rating"].number) }.first
        item.minutes = entry["runtime"].positive ?? minutes(entry["runtime"].text)
        if !item.isMovie { item.episodes = entry["total_episodes"].positive ?? entry["ep_count"].positive }
        item.overview = entry["overview"].text
        item.genres = unique(genres.map(genreName))
        let trailer = entry["trailer"].text ?? entry["trailers"].list.lazy.compactMap { $0["youtube"].text }.first
        item.trailer = trailer.map { "https://www.youtube.com/watch?v=\($0)" }
        item.link = "https://simkl.com/\(simklFolder(item.kind))/\(id)" + (ids["slug"].text.map { "/" + $0 } ?? "")
        item.ids = knownIDs(ids)
        return item
    }

    // MARK: WeTrakr

    private func loadWeTrakr(_ row: String, _ page: Int, _ token: TrackerToken?) async throws -> DiscoverPage {
        let both = [("movies", "movie"), ("shows", "show")]
        switch row {
        case DiscoverRow.watchlist:
            var saved: [DiscoverItem] = []
            for (type, level) in both {
                let path = "/sync/tracking/planning/\(type)?limit=100&extended=\(level)_level_1"
                saved += try await Self.items(getWeTrakr(path, token).json) { Self.weTrakr($0) }
            }
            return DiscoverPage(saved, total: saved.count)
        case DiscoverRow.upcoming:
            let (start, end) = (Self.day(.now), Self.day(.now.addingTimeInterval(14 * 86400)))
            let days = try await getWeTrakr("/calendar/shows?start=\(start)&end=\(end)&tz=Europe/Berlin&mode=following", token).json["days"]
            return DiscoverPage(Self.onePerShow(days.values.flatMap(\.list).compactMap { entry in
                // Die Folge kennt die Nummer der Serie nur neben den Angaben zur Serie.
                guard let id = entry["media_id"].id, entry["show"].isObject else { return nil }
                var item = Self.weTrakr(entry["show"].adding(["id": id, "type": "show"]))
                item?.date = entry["air_datetime"].date ?? entry["air_date"].date
                item?.episode = Self.episodeName(entry, "season_number", "number")
                return item
            }))
        case "passend":
            // Eigene Empfehlungen gibt der Dienst nicht heraus. Ähnliches zu dem, was zuletzt auf die Merkliste kam, trifft es aber gut.
            var similar: [DiscoverItem] = []
            for (type, level) in both {
                let newest = try await Self.items(getWeTrakr("/sync/tracking/planning/\(type)?limit=1", token).json) { Self.weTrakr($0) }.first
                guard let newest else { continue }
                let path = "/\(type)/\(newest.number)/similar?limit=12&extended=\(level)_level_1"
                similar += try await Self.items(getWeTrakr(path, nil).json) { Self.weTrakr($0) }
            }
            return DiscoverPage(similar)
        default:
            let kind = row.hasSuffix("filme") ? "movie" : "show"
            let isTrending = row.hasPrefix("angesagt"), isPlanned = row.hasPrefix("vorgemerkt")
            let list = isTrending ? "trending" : isPlanned ? "planning" : "popular"
            let path = "/discover/\(list)?filter_type=\(kind)&page=\(page)&limit=\(Self.pageSize)&extended=\(kind)_level_1"
            var found = try await getWeTrakr(path, nil).page(page) { entry in
                var item = Self.weTrakr(entry)
                if isPlanned { item?.note = entry["people_planning"].positive.map { "\(Self.grouped($0))-mal vorgemerkt" } }
                if isTrending { item?.note = entry["people_watched"].positive.map { "\(Self.grouped($0)) Zuschauer" } }
                return item
            }
            found.total = nil
            return found
        }
    }

    private func getWeTrakr(_ path: String, _ token: TrackerToken?) async throws -> Answer {
        try await get("https://api.wetrakr.com" + path, token)
    }

    static func weTrakr(_ entry: JSONNode) -> DiscoverItem? {
        let media = ["movie", "show", "media"].lazy.map { entry[$0] }.first { $0.isObject } ?? entry
        guard let id = media["id"].id, let title = media["title"].text, !media["adult"].isTrue else { return nil }
        let type = media["type"].text
        let isMovie = type == "movie" || type == nil && media["release_date"].text != nil
        var item = DiscoverItem(service: .weTrakr, number: id, kind: isMovie ? .movie : .show, title: title)
        item.otherTitle = other(media["original_title"].text, title)
        item.year = (media["release_date"].text ?? media["first_air_date"].text).flatMap { Int($0.prefix(4)) }
        item.poster = media["poster_path"].text.map { "https://image.tmdb.org/t/p/w342" + $0 }
        item.backdrop = media["backdrop_path"].text.map { "https://image.tmdb.org/t/p/w1280" + $0 }
        item.rating = score(media["rating"].number)
        item.minutes = media["runtime"].positive ?? media["episode_run_time"].list.first?.positive
        item.episodes = media["number_of_episodes"].positive
        item.overview = media["overview"].text
        item.genres = genreNames(media)
        let trailers = media["videos"].list.filter { $0["site"].text == "YouTube" && $0["type"].text == "Trailer" }
        let trailer = trailers.first { $0["iso_639_1"].text == "de" } ?? trailers.first
        item.trailer = trailer?["key"].text.map { "https://www.youtube.com/watch?v=\($0)" }
        item.link = "https://wetrakr.com/\(isMovie ? "movie" : "show")/\(id)"
        item.ids = knownIDs(media["ids"])
        return item
    }

    // MARK: AniList

    private static let mediaFields = """
    id idMal title { romaji english } coverImage { extraLarge large } bannerImage averageScore episodes duration seasonYear
    startDate { year } format genres description(asHtml:false) trailer { id site } siteUrl nextAiringEpisode { airingAt episode }
    """

    /// Ob der Dienst dieses Token annimmt. Nur für AniList, dort setzt es jemand von Hand ein.
    public func accepts(_ token: TrackerToken) async throws -> Bool {
        do { return try await graphQLNode("{ Viewer { id } }", token: token)["Viewer"].isObject } catch is TrackerError { return false }
    }

    private func graphQLNode(_ query: String, _ variables: [String: JSONValue] = [:], token: TrackerToken? = nil) async throws -> JSONNode {
        try await graphQLData(query, variables, token: token).map { try JSONNode(data: $0)["data"] } ?? JSONNode(nil)
    }

    private func loadAniList(_ rows: [DiscoverRow], _ page: Int, _ token: TrackerToken?) async throws -> [String: DiscoverPage] {
        var result: [String: DiscoverPage] = [:]
        if let token, rows.contains(where: { $0.id == DiscoverRow.watchlist || $0.id == DiscoverRow.upcoming }) {
            guard let viewer = try await graphQLNode("{ Viewer { id } }", token: token)["Viewer"]["id"].int else { throw TrackerError.invalidResponse }
            let lists = try await graphQLNode("""
            query($u:Int){ MediaListCollection(userId:$u,type:ANIME,status_in:[PLANNING,CURRENT,REPEATING],sort:ADDED_TIME_DESC){
            lists { entries { status media { \(Self.mediaFields) } } } } }
            """, ["u": .int(viewer)], token: token)["MediaListCollection"]["lists"].list
            let entries = lists.flatMap { $0["entries"].list }
            let saved = Self.unique(entries.filter { $0["status"].text == "PLANNING" }.compactMap { Self.aniList($0["media"]) })
            result[DiscoverRow.watchlist] = DiscoverPage(saved, total: saved.count)
            result[DiscoverRow.upcoming] = DiscoverPage(Self.onePerShow(entries.filter { $0["status"].text != "PLANNING" }.compactMap { entry in
                let airing = entry["media"]["nextAiringEpisode"]
                guard let time = airing["airingAt"].number, var item = Self.aniList(entry["media"]) else { return nil }
                item.date = Date(timeIntervalSince1970: time)
                item.episode = airing["episode"].int.map { "Folge \($0)" }
                return item
            }))
        }
        if let token, rows.contains(where: { $0.id == "empfohlen" }) {
            let found = try await graphQLNode("""
            { Page(perPage:50){ recommendations(onList:true,sort:RATING_DESC){ media { title { romaji english } }
            mediaRecommendation { type isAdult mediaListEntry { status } \(Self.mediaFields) } } } }
            """, token: token)["Page"]["recommendations"]
            result["empfohlen"] = DiscoverPage(Self.items(found) { entry in
                let media = entry["mediaRecommendation"]
                // Was schon auf einer Liste steht, muss niemand mehr empfehlen.
                guard !media["mediaListEntry"].isObject else { return nil }
                var item = Self.recommendation(media)
                item?.note = Self.aniListTitle(entry["media"]).map { "Wegen \($0)" }
                return item
            })
        }
        let open = rows.filter { !$0.needsLogin }
        guard !open.isEmpty else { return result }
        let seasons = Self.seasons(on: .now)
        let parts = open.map { row in
            let filter = switch row.id {
            case "season": "season:\(seasons.now.name),seasonYear:\(seasons.now.year),sort:POPULARITY_DESC"
            case "naechste": "season:\(seasons.next.name),seasonYear:\(seasons.next.year),sort:POPULARITY_DESC"
            case "beste": "sort:SCORE_DESC"
            case "filme": "format:MOVIE,sort:POPULARITY_DESC"
            default: "sort:TRENDING_DESC"
            }
            return "\(row.id): Page(page:$p,perPage:\(Self.pageSize)){ pageInfo { hasNextPage } media(type:ANIME,isAdult:false,\(filter)){ \(Self.mediaFields) } }"
        }
        let data = try await graphQLNode("query($p:Int){ \(parts.joined(separator: " ")) }", ["p": .int(page)])
        for row in open { result[row.id] = Self.aniListPage(data[row.id]) }
        return result
    }

    /// Diese und die nächste Season. Der Winter gehört bei AniList zum neuen Jahr.
    static func seasons(on date: Date) -> (now: (name: String, year: Int), next: (name: String, year: Int)) {
        let names = ["WINTER", "SPRING", "SUMMER", "FALL"]
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        let (year, month) = (parts.year ?? 0, parts.month ?? 1)
        // Der Dezember zählt schon zum Winter.
        let index = month == 12 ? 4 : (month - 1) / 3
        return ((names[index % 4], year + index / 4), (names[(index + 1) % 4], year + (index + 1) / 4))
    }

    private static func aniListTitle(_ media: JSONNode) -> String? { media["title"]["english"].text ?? media["title"]["romaji"].text }

    static func aniList(_ media: JSONNode) -> DiscoverItem? {
        guard let id = media["id"].id, let title = aniListTitle(media) else { return nil }
        let isMovie = media["format"].text == "MOVIE"
        var item = DiscoverItem(service: .aniList, number: id, kind: isMovie ? .movie : .anime, title: title)
        item.otherTitle = other(media["title"]["romaji"].text, title)
        item.year = media["seasonYear"].int ?? media["startDate"]["year"].int
        item.poster = media["coverImage"]["extraLarge"].text ?? media["coverImage"]["large"].text
        item.backdrop = media["bannerImage"].text
        item.rating = score(media["averageScore"].number.map { $0 / 10 })
        item.minutes = media["duration"].positive
        item.episodes = isMovie ? nil : media["episodes"].positive
        item.overview = media["description"].text.map(plainText)
        item.genres = genreNames(media)
        item.link = media["siteUrl"].text
        if let key = media["trailer"]["id"].text {
            switch media["trailer"]["site"].text {
            case "youtube": item.trailer = "https://www.youtube.com/watch?v=\(key)"
            case "dailymotion": item.trailer = "https://www.dailymotion.com/video/\(key)"
            default: break
            }
        }
        item.ids = ["anilist": id]
        item.ids["mal"] = media["idMal"].id
        return item
    }

    private static func recommendation(_ media: JSONNode) -> DiscoverItem? {
        media["type"].text != "ANIME" || media["isAdult"].isTrue ? nil : aniList(media)
    }

    /// Die Gesamtzahl stimmt bei AniList nicht, das sagt der Dienst selbst.
    private static func aniListPage(_ page: JSONNode) -> DiscoverPage {
        DiscoverPage(items(page["media"]) { aniList($0) }, hasMore: page["pageInfo"]["hasNextPage"].isTrue)
    }

    // MARK: Gemeinsames

    private struct Answer {
        let json: JSONNode
        let total: Int?
        let pageCount: Int?

        func page(_ number: Int, _ read: (JSONNode) -> DiscoverItem?) -> DiscoverPage {
            DiscoverPage(TrackerClient.items(json, read), total: total, hasMore: pageCount.map { number < $0 } ?? false)
        }
    }

    /// Alle Einträge einer Liste, die nur angemeldet zu haben ist.
    func nodes(_ address: String, _ token: TrackerToken) async throws -> [JSONNode] { try await get(address, token).json.list }

    private func get(_ address: String, _ token: TrackerToken?) async throws -> Answer {
        var request = baseRequest(address)
        request.httpMethod = "GET"
        if let token { request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        try Self.check(http?.statusCode ?? 0)
        func header(_ name: String) -> Int? { http?.value(forHTTPHeaderField: name).flatMap { Int($0) } }
        return try Answer(json: JSONNode(data: data), total: header("X-Pagination-Item-Count"), pageCount: header("X-Pagination-Page-Count"))
    }

    static func check(_ status: Int) throws {
        switch status {
        case 200 ..< 300, 409: return
        case 401: throw TrackerError.signedOut
        case 404: throw TrackerError.unknownTitle
        case 420, 426: throw TrackerError.listFull
        case 429: throw TrackerError.busy
        default: throw TrackerError.http(status)
        }
    }

    private static func items(_ list: JSONNode?, _ read: (JSONNode) -> DiscoverItem?) -> [DiscoverItem] { unique((list?.list ?? []).compactMap(read)) }

    private static func unique(_ items: [DiscoverItem]) -> [DiscoverItem] {
        var known = Set<String>()
        return items.filter { known.insert($0.id).inserted }
    }

    private static func unique(_ names: [String]) -> [String] {
        var known = Set<String>()
        return names.filter { known.insert($0).inserted }
    }

    /// Im Kalender steht jede Serie nur mit ihrer nächsten Folge.
    private static func onePerShow(_ items: [DiscoverItem]) -> [DiscoverItem] {
        unique(items.filter { $0.date != nil }.sorted { $0.date! < $1.date! })
    }

    private static func episodeName(_ node: JSONNode, _ season: String, _ number: String) -> String? {
        node[number].int.map { "S\(node[season].int ?? 1) E\($0)" }
    }

    private static func knownIDs(_ ids: JSONNode) -> [String: String] {
        var result: [String: String] = [:]
        for name in ["imdb", "tmdb", "tvdb", "anilist", "mal"] { result[name] = ids[name].id }
        return result
    }

    private static func score(_ rating: Double?) -> Double? { rating.flatMap { $0 > 0 ? ($0 * 10).rounded() / 10 : nil } }
    private static func other(_ other: String?, _ title: String) -> String? { other == title ? nil : other }

    /// Tag als "2026-12-28".
    private static func day(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        func two(_ number: Int?) -> String { (number ?? 0) < 10 ? "0\(number ?? 0)" : "\(number ?? 0)" }
        return "\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day))"
    }

    /// Zahl mit Punkten: "17.852".
    static func grouped(_ number: Int) -> String {
        var result = ""
        for (index, digit) in String(number).reversed().enumerated() {
            if index > 0, index % 3 == 0, digit != "-" { result.append(".") }
            result.append(digit)
        }
        return String(result.reversed())
    }

    private static func oneDigit(_ number: Double) -> String {
        let tenths = Int((number * 10).rounded())
        return "\(tenths / 10),\(tenths % 10)"
    }

    /// „1h 45m“ oder „55m“ in Minuten.
    static func minutes(_ text: String?) -> Int? {
        var (total, digits) = (0, "")
        for character in text ?? "" {
            if character.isASCII, character.isNumber { digits.append(character) } else if character != " " {
                if character == "h" { total += (Int(digits) ?? 0) * 60 }
                if character == "m" { total += Int(digits) ?? 0 }
                digits = ""
            }
        }
        return total > 0 ? total : nil
    }

    private static func replaced(_ text: String, _ pattern: String, _ replacement: String, ignoresCase: Bool = false) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: ignoresCase ? [.regularExpression, .caseInsensitive] : .regularExpression)
    }

    /// AniList mischt trotz Bitte um reinen Text einzelne HTML-Zeichen in die Beschreibung.
    static func plainText(_ text: String) -> String {
        var plain = replaced(replaced(text, "\\s*<br\\s*/?>\\s*", "\n"), "<[^>]+>", "")
        var decoded = ""
        while let start = plain.firstIndex(of: "&") {
            decoded += plain[..<start]
            let rest = plain[plain.index(after: start)...]
            if let end = rest.prefix(10).firstIndex(of: ";"), let character = entity(String(rest[..<end])) {
                decoded += character
                plain = String(rest[rest.index(after: end)...])
            } else {
                decoded += "&"
                plain = String(rest)
            }
        }
        return replaced(decoded + plain, "\n{3,}", "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func entity(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let code = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        return [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘",
            "rdquo": "”", "ldquo": "“", "bdquo": "„", "sbquo": "‚", "Uuml": "Ü", "Ouml": "Ö", "Auml": "Ä", "eacute": "é", "uuml": "ü", "ouml": "ö", "auml": "ä", "szlig": "ß",
        ][name]
    }

    private static let german = [
        "action": "Action", "adventure": "Abenteuer", "animation": "Animation", "children": "Kinder", "comedy": "Komödie", "crime": "Krimi",
        "documentary": "Dokumentation", "family": "Familie", "fantasy": "Fantasy", "history": "Historie", "holiday": "Feiertage", "music": "Musik",
        "mystery": "Mystery", "romance": "Romantik", "science-fiction": "Science-Fiction", "sci-fi": "Science-Fiction", "sci-fi-fantasy": "Sci-Fi & Fantasy",
        "action-adventure": "Action & Abenteuer", "war-politics": "Krieg & Politik", "slice-of-life": "Alltag", "sports": "Sport",
        "supernatural": "Übernatürliches", "superhero": "Superhelden", "suspense": "Spannung", "psychological": "Psychologisch", "war": "Krieg",
        "biography": "Biografie", "short": "Kurzfilm", "special-interest": "Spezialthema", "news": "Nachrichten", "talk-show": "Talkshow", "game-show": "Spielshow",
    ]

    /// Deutscher Name eines Genres, sonst der des Dienstes mit großem Anfangsbuchstaben.
    static func genreName(_ genre: String) -> String {
        let slug = replaced(genre.lowercased(), "[^a-z0-9]+", "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return german[slug] ?? genre.prefix(1).uppercased() + genre.dropFirst().replacingOccurrences(of: "-", with: " ")
    }

    private static func genreNames(_ media: JSONNode) -> [String] { unique(media["genres"].list.compactMap(\.text).map(genreName)) }
}

/// Liest JSON, ohne für jeden Dienst eigene Typen zu brauchen. Fehlt etwas oder ist es anders als gedacht, kommt nil heraus.
struct JSONNode {
    private let value: Any?

    init(_ value: Any?) { self.value = value is NSNull ? nil : value }

    init(data: Data) throws {
        do { self.init(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) } catch { throw TrackerError.invalidResponse }
    }

    subscript(name: String) -> JSONNode { JSONNode((value as? [String: Any])?[name]) }

    var isObject: Bool { value is [String: Any] }
    var object: [String: Any] { value as? [String: Any] ?? [:] }
    var isTrue: Bool { value as? Bool == true }
    var list: [JSONNode] { (value as? [Any] ?? []).map { JSONNode($0) } }
    var values: [JSONNode] { (value as? [String: Any] ?? [:]).values.map { JSONNode($0) } }
    /// Leerer Text zählt wie keiner.
    var text: String? { (value as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
    var number: Double? { value is String ? nil : (value as? NSNumber)?.doubleValue }
    var int: Int? { number.flatMap { abs($0) < 1e15 ? Int($0) : nil } }
    var positive: Int? { int.flatMap { $0 > 0 ? $0 : nil } }
    /// Kennungen kommen je nach Dienst als Zahl oder als Text.
    var id: String? { text ?? int.map(String.init) }

    var date: Date? {
        guard let text else { return nil }
        // Nachkommastellen der Sekunden stören beim Lesen.
        let plain = text.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: plain.count == 10 ? plain + "T00:00:00Z" : plain)
    }

    func adding(_ more: [String: Any]) -> JSONNode { JSONNode((value as? [String: Any] ?? [:]).merging(more) { $1 }) }
}

// MARK: - Eigener Server

/// Erkennt Titel eines Dienstes auf dem eigenen Server wieder, erst an den Kennungen, sonst an Name und Jahr.
public struct TitleMatcher<Item: Sendable>: Sendable {
    private var ids: [String: Item] = [:]
    private var names: [String: [(item: Item, year: Int?)]] = [:]

    public init() {}

    public mutating func add(_ item: Item, title: String, year: Int?, isMovie: Bool, ids known: [String: String]) {
        for (name, id) in known where !id.isEmpty {
            guard let database = Self.database(name) else { continue }
            let key = "\(database)-\(isMovie)-\(id)"
            if ids[key] == nil { ids[key] = item }
        }
        names["\(isMovie)-\(AnimeMatcher.normalized(title))", default: []].append((item, year))
    }

    public func find(_ item: DiscoverItem) -> Item? {
        for (name, id) in item.ids {
            if let found = ids["\(name)-\(item.isMovie)-\(id)"] { return found }
        }
        for title in [item.title, item.otherTitle].compactMap({ $0 }) {
            let series = item.isMovie ? title : discoverSeriesTitle(title)
            // Spätere Staffeln sind bei Anime-Diensten eigene Einträge mit eigenem Jahr, auf dem Server gehören sie zur selben Serie.
            let isLaterSeason = series != title
            let found = names["\(item.isMovie)-\(AnimeMatcher.normalized(series))"]?.first { known in
                guard !isLaterSeason, let year = known.year, let wanted = item.year else { return true }
                return abs(year - wanted) <= 1
            }
            if let found { return found.item }
        }
        return nil
    }

    private static func database(_ name: String) -> String? {
        let name = name.lowercased()
        if name == "myanimelist" { return "mal" }
        return ["imdb", "tmdb", "tvdb", "anilist", "mal"].contains(name) ? name : nil
    }
}

/// Name der Serie ohne Angaben wie „Season 2“, „2nd Season“, „Part 2“ oder „II“.
public func discoverSeriesTitle(_ title: String) -> String {
    let later = "[\\s:,\\-–]*\\b(the\\s+)?(final\\s+season|season\\s+\\d+|\\d+(st|nd|rd|th)\\s+season|(first|second|third|fourth|fifth)\\s+season|part\\s+\\d+|cour\\s+\\d+)\\b.*$"
    let plain = title.replacingOccurrences(of: later, with: "", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(of: "\\s+(II|III|IV|V|VI)$", with: "", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return plain.isEmpty ? title : plain
}
