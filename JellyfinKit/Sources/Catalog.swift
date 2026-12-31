import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein Titel aus dem Katalog der Servererweiterung. Er muss noch nicht in Jellyfin stehen.
public struct CatalogItem: Codable, Hashable, Identifiable, Sendable {
    public let type: String
    public let tmdbId: Int
    public var tvdbId: Int?
    public let title: String
    public var originalTitle: String?
    public var year: Int?
    public var poster: String?
    public var backdrop: String?
    public var overview: String?
    public var rating: Double?
    public var isAnime: Bool?
    /// „checked“: steht geprüft in Jellyfin. „unchecked“: steht dort nur als Vorschlag. nil: noch gar nicht.
    public var library: String?
    /// Kennung in Jellyfin, falls der Titel dort steht.
    public var itemId: String?

    // Nur auf der Seite des Titels
    public var age: Int?
    /// Minuten.
    public var runtime: Int?
    public var trailer: String?
    public var genres: [String]?
    public var cast: [CatalogPerson]?
    public var seasons: [CatalogSeason]?
    public var similar: [CatalogItem]?

    public init(type: String, tmdbId: Int, tvdbId: Int? = nil, title: String) { (self.type, self.tmdbId, self.tvdbId, self.title) = (type, tmdbId, tvdbId, title) }

    public var id: String { "\(type)-\(tmdbId)" }
    public var isMovie: Bool { type == "movie" }
}

public struct CatalogPerson: Codable, Hashable, Sendable {
    public let name: String?
    public let role: String?
    public let picture: String?
}

public struct CatalogSeason: Codable, Hashable, Identifiable, Sendable {
    public let number: Int
    public let episodes: Int

    public var id: Int { number }
    public var title: String { number == 0 ? "Extras" : "Staffel \(number)" }
}

public struct CatalogEpisode: Codable, Hashable, Identifiable, Sendable {
    public let season: Int
    public let episode: Int
    public let title: String?
    public let overview: String?
    public let date: String?
    public let picture: String?
    public let rating: Double?

    /// Eine Folge, von der erst die Nummer bekannt ist.
    public init(season: Int, episode: Int) {
        (self.season, self.episode) = (season, episode)
        (title, overview, date, picture, rating) = (nil, nil, nil, nil, nil)
    }

    public var id: String { "\(season)-\(episode)" }
    /// Noch nicht ausgestrahlt. Die Zeitangaben sind immer Jahr, Monat, Tag und lassen sich deshalb als Text vergleichen.
    public func isUpcoming(today: String) -> Bool { date.map { $0.prefix(10) > today } ?? false }

    public static func today(_ now: Date = .now) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

public struct CatalogRow: Codable, Hashable, Sendable {
    public let id: String
    public let title: String
}

public struct CatalogPlace: Codable, Hashable, Sendable {
    public let season: Int
    public let episode: Int
}

public struct CatalogPage: Codable, Sendable {
    public let items: [CatalogItem]
    public let hasMore: Bool
    public let episode: CatalogPlace?
}

/// Was abgespielt werden soll. Bei Serien immer genau eine Folge.
public struct CatalogTarget: Codable, Hashable, Sendable {
    public let type: String
    public let tmdbId: Int
    public let tvdbId: Int?
    public let season: Int?
    public let episode: Int?

    public init(_ item: CatalogItem, season: Int? = nil, episode: Int? = nil) { (type, tmdbId, tvdbId, self.season, self.episode) = (item.type, item.tmdbId, item.tvdbId, season, episode) }
}

public struct CatalogAnswer: Codable, Sendable {
    /// queued, searching, checking, ready oder failed.
    public let status: String
    public let requestId: String?
    public let itemId: String?
    public let isChecked: Bool?
    public let code: String?
    /// So viele Sekunden bis zur nächsten Frage, nach einem Misserfolg bis zur nächsten Suche.
    public let retryAfter: Int?

    /// Nur, was der Server wirklich meldet.
    public var text: String {
        switch status {
        case "searching": "Suche passende Quelle …"
        case "checking": "Prüfe verfügbare Dateien …"
        case "ready": "Bereite Wiedergabe vor …"
        default: "Einen Moment …"
        }
    }
}

public struct CatalogError: LocalizedError, Equatable, Sendable {
    /// Fester Name des Fehlers, wie ihn die Erweiterung nennt.
    public let code: String
    public let retryAfter: Int?

    public init(_ code: String, retryAfter: Int? = nil) { (self.code, self.retryAfter) = (code, retryAfter) }

    public var errorDescription: String? {
        switch code {
        case "login": "Deine Anmeldung bei Jellyfin gilt nicht mehr. Melde dich bitte neu an."
        case "forbidden": "Dein Benutzer darf diesen Titel auf dem Server nicht sehen."
        case "unknown": "Zu diesem Titel ist nichts bekannt."
        case "noSource": "Zurzeit gibt es keine passende deutsche Quelle." + later
        case "timeout": "Die Suche hat zu lange gedauert." + later
        case "unavailable": "Die Quelle ist gerade nicht verfügbar. Versuch es später noch einmal."
        case "notAired": "Das ist noch nicht erschienen."
        case "mapping": "Der Server konnte diese Folge nicht eindeutig zuordnen."
        case "limit": "Zugriffslimit erreicht." + later
        case "setup": "In Radarr oder Sonarr fehlt noch ein Ordner oder ein Qualitätsprofil."
        case "offline": "Die Servererweiterung antwortet nicht. Ist sie auf deinem Server installiert und gestartet?"
        case "missing": "Auf diesem Server läuft die Erweiterung „Pluuu Entdecken“ nicht."
        case "upstream": "Der Katalog auf dem Server antwortet gerade nicht."
        default: "Auf dem Server ist etwas schiefgegangen."
        }
    }

    private var later: String {
        guard let seconds = retryAfter, seconds > 0 else { return " Versuch es später noch einmal." }
        if seconds < 90 { return " Versuch es in \(seconds) Sekunden noch einmal." }
        return seconds < 5400 ? " Versuch es in etwa \((seconds + 59) / 60) Minuten noch einmal." : " Versuch es in etwa \((seconds + 3599) / 3600) Stunden noch einmal."
    }
}

/// Spricht mit der Servererweiterung „Pluuu Entdecken“, mit derselben Anmeldung wie bei Jellyfin.
public struct CatalogClient: Sendable {
    public static let port = 8790

    /// Das Token darf nur an den eigenen Server. Deshalb keine Weiterleitungen.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 40
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public let address: URL
    private let authorization: String
    private let session: URLSession

    /// - Parameter address: Leer: derselbe Rechner wie Jellyfin mit dem üblichen Anschluss.
    public init(client: JellyfinClient, address: String? = nil, session: URLSession? = nil) throws {
        guard let found = Self.locate(server: client.baseURL, address: address) else { throw CatalogError("missing") }
        (self.address, authorization, self.session) = (found, client.authorizationHeader, session ?? Self.shared)
    }

    /// Nur derselbe Rechner wie Jellyfin, und nie unverschlüsselt, wenn Jellyfin verschlüsselt ist. Sonst käme das Token zu Fremden.
    public static func locate(server: URL, address: String?) -> URL? {
        guard let host = server.host(), let scheme = server.scheme?.lowercased() else { return nil }
        var text = (address ?? "").trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("/") { text.removeLast() }
        if text.isEmpty {
            var parts = URLComponents()
            (parts.scheme, parts.host, parts.port) = (scheme, host, port)
            return parts.url
        }
        if !text.contains("://") { text = "\(scheme)://\(text)" }
        guard let url = URL(string: text), let wanted = url.scheme?.lowercased(), ["http", "https"].contains(wanted), url.user == nil, url.host()?.lowercased() == host.lowercased(),
              wanted == "https" || scheme == "http" else { return nil }
        return url
    }

    public func check() async throws {
        struct Capabilities: Decodable { let name: String? }
        let found: Capabilities = try await send("GET", "capabilities")
        if found.name != "pluuu-entdecken" { throw CatalogError("missing") }
    }

    public func rows() async throws -> [CatalogRow] {
        struct Found: Decodable { let rows: [CatalogRow] }
        return try await (send("GET", "discover") as Found).rows
    }

    public func row(_ id: String, page: Int = 1) async throws -> CatalogPage { try await send("GET", "discover/\(id)", ["page": String(page)]) }
    public func search(_ term: String, page: Int = 1) async throws -> CatalogPage { try await send("GET", "search", ["query": term, "page": String(page)]) }
    public func details(_ item: CatalogItem) async throws -> CatalogItem { try await send("GET", "\(item.isMovie ? "movie" : "tv")/\(item.tmdbId)") }
    public func episodes(of tmdbId: Int, season: Int) async throws -> [CatalogEpisode] {
        struct Found: Decodable { let episodes: [CatalogEpisode] }
        return try await (send("GET", "tv/\(tmdbId)/season/\(season)") as Found).episodes
    }

    public func resolve(_ target: CatalogTarget) async throws -> CatalogAnswer { try await send("POST", "resolve", body: JSONEncoder().encode(target)) }
    public func status(_ requestId: String) async throws -> CatalogAnswer { try await send("GET", "resolve/\(requestId)") }
    public func cancel(_ requestId: String) async throws {
        struct Nothing: Decodable {}
        let _: Nothing = try await send("DELETE", "resolve/\(requestId)")
    }

    private struct Failure: Decodable { let code: String? }

    private func send<Answer: Decodable>(_ method: String, _ path: String, _ query: [String: String] = [:], body: Data? = nil) async throws -> Answer {
        guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { throw CatalogError("missing") }
        parts.path += "/api/v1/" + path
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // Der Server liest „+“ als Leerzeichen.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw CatalogError("missing") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw CatalogError("offline")
        }
        let http = response as? HTTPURLResponse
        guard let status = http?.statusCode, 200 ..< 300 ~= status else {
            let code = (try? JSONDecoder().decode(Failure.self, from: data))?.code
            throw CatalogError(code ?? "missing", retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
        }
        do { return try JSONDecoder().decode(Answer.self, from: data) } catch { throw CatalogError("missing") }
    }
}
