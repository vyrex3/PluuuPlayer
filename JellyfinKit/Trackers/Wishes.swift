import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Wo ein gewünschter Titel gerade steht.
public enum WishState: Sendable { case none, pending, declined, failed, searching, loading, partly, available }

public struct WishSeason: Hashable, Sendable {
    public let number: Int
    /// 0, wenn der Dienst es noch nicht weiß.
    public let episodes: Int
    public let state: WishState

    public init(number: Int, episodes: Int, state: WishState) {
        self.number = number
        self.episodes = episodes
        self.state = state
    }

    /// Lässt sich noch wünschen.
    public var isOpen: Bool { state == .none || state == .declined || state == .partly }
}

/// Ein Film oder eine Serie aus Seerr, Radarr oder Sonarr. Erkannt wird er überall an seiner Nummer bei TMDB.
public struct WishItem: Hashable, Identifiable, Sendable {
    /// 0, wenn Sonarr zu einer Serie nur die Nummer bei TheTVDB kennt.
    public var tmdbId: Int
    /// Nur bei Serien. Danach sortiert Sonarr.
    public var tvdbId: Int?
    public let isMovie: Bool
    public var title: String
    public var otherTitle: String?
    public var year: Int?
    public var poster: URL?
    public var backdrop: URL?
    public var overview: String?
    /// Von 0 bis 10.
    public var rating: Double?
    public var state = WishState.none
    /// Wie viel schon geladen ist, von 0 bis 1.
    public var progress: Double?
    /// Restzeit des Downloads in Minuten.
    public var minutesLeft: Int?
    public var seasons: [WishSeason] = []
    /// Nummer der Anfrage bei Seerr, um sie zurückzunehmen.
    public var requestId: Int?
    /// Wer es sich gewünscht hat.
    public var by: String?

    public init(tmdbId: Int, isMovie: Bool, title: String) {
        self.tmdbId = tmdbId
        self.isMovie = isMovie
        self.title = title
    }

    public var id: String { isMovie ? "film-\(tmdbId)" : tmdbId > 0 ? "serie-\(tmdbId)" : "serie-tvdb-\(tvdbId ?? 0)" }

    /// Lässt sich noch wünschen. Bei Serien fehlen vielleicht nur einzelne Staffeln.
    public var isOpen: Bool { state == .none || state == .declined || !isMovie && (state == .partly || state != .available && seasons.contains(where: \.isOpen)) }

    /// Derselbe Titel, auch wenn einer der Dienste nur die Nummer bei TheTVDB kennt.
    public func matches(_ other: WishItem) -> Bool { id == other.id || !isMovie && !other.isMovie && (tvdbId ?? 0) > 0 && tvdbId == other.tvdbId }
}

public struct WishPage: Sendable {
    public let items: [WishItem]
    public let hasMore: Bool

    public init(items: [WishItem], hasMore: Bool) {
        self.items = items
        self.hasMore = hasMore
    }
}

/// Meldung, die der Nutzer so lesen kann.
public struct WishError: LocalizedError, Equatable, Sendable {
    public let message: String
    /// Die Anmeldung gilt nicht mehr.
    public let needsLogin: Bool

    public init(_ message: String, needsLogin: Bool = false) {
        self.message = message
        self.needsLogin = needsLogin
    }

    public var errorDescription: String? { message }
}

extension DiscoverItem {
    /// Ein Wunsch als Katalogtitel, um ihn auf dem eigenen Server wiederzufinden.
    public init(_ wish: WishItem) {
        self.init(service: .trakt, number: "", kind: wish.isMovie ? .movie : .show, title: wish.title)
        (otherTitle, year) = (wish.otherTitle, wish.year)
        if wish.tmdbId > 0 { ids["tmdb"] = String(wish.tmdbId) }
        if let tvdb = wish.tvdbId { ids["tvdb"] = String(tvdb) }
    }
}

/// Findet den Dienst hinter einer eingetippten Adresse und spricht mit ihm.
struct WishServer: Sendable {
    let address: URL
    let key: String?
    let cookie: String?
    let session: URLSession

    /// Die Sitzung von Seerr verwahrt die App selbst im Schlüsselbund, nicht das System.
    static let shared: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieAcceptPolicy = .never
        settings.timeoutIntervalForRequest = 30
        return URLSession(configuration: settings)
    }()

    struct Answer {
        let json: JSONNode
        let status: Int
        let cookie: String?
    }

    func send(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Answer {
        if let key, key.unicodeScalars.contains(where: { !("!" ... "~").contains($0) }) { throw WishError("Im Schlüssel steht ein Zeichen, das dort nicht hingehört. Kopiere ihn noch einmal.") }
        var base = address.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + path) else { throw WishError("Das ist keine gültige Adresse.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key { request.setValue(key, forHTTPHeaderField: "X-Api-Key") } else if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let fresh = http?.value(forHTTPHeaderField: "Set-Cookie").flatMap(Self.sessionCookie)
            return Answer(json: (try? JSONNode(data: data)) ?? JSONNode(nil), status: http?.statusCode ?? 0, cookie: fresh)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw WishError("\(address.host ?? "Der Dienst") antwortet gerade nicht.")
        }
    }

    /// Mehrere Cookies stehen hier durch Kommas getrennt in einer Zeile.
    static func sessionCookie(_ header: String) -> String? {
        guard let start = header.range(of: "connect.sid=") else { return nil }
        return String(header[start.lowerBound...].prefix { $0 != ";" && $0 != "," })
    }

    private static let browserPath = "/(login|setup|settings|requests|issues|users|discover|movies?|tv|series|profile|calendar|activity|wanted|system|add|queue)(/.*)?$"

    /// Macht aus einer Eingabe wie „192.168.1.5“ die Adressen, die der Reihe nach probiert werden.
    /// - Parameter port: Üblicher Anschluss des Dienstes, falls keiner dabeisteht.
    static func candidates(_ input: String, port: Int) -> [URL] {
        var text = String(input.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0 != "?" && $0 != "#" })
        while text.hasSuffix("/") { text.removeLast() }
        let scheme = text.range(of: "://")
        // Aus dem Browser kopierte Adressen enden oft auf einer Seite des Dienstes.
        if let slash = text[(scheme?.upperBound ?? text.startIndex)...].firstIndex(of: "/") {
            text = text[..<slash] + text[slash...].replacingOccurrences(of: browserPath, with: "", options: [.regularExpression, .caseInsensitive])
            while text.hasSuffix("/") { text.removeLast() }
        }
        guard !text.isEmpty, !text.contains(" ") else { return [] }
        let parts = text.split(separator: "/", maxSplits: 1)
        let host = String(parts[0]), path = parts.count > 1 ? "/" + parts[1] : ""
        let isNumeric = host.allSatisfy { $0.isNumber || $0 == "." }
        let addresses = if scheme != nil { [text] } else if host.contains(":") { ["http://\(text)", "https://\(text)"] }
            else if isNumeric || !host.contains(".") || host.lowercased().hasSuffix(".local") { ["http://\(host):\(port)\(path)", "http://\(text)", "https://\(text)"] }
            else { ["https://\(text)", "http://\(host):\(port)\(path)", "http://\(text)"] }
        return addresses.compactMap(URL.init(string:)).filter { ($0.scheme == "http" || $0.scheme == "https") && $0.host != nil }
    }

    /// Probiert die Adressen durch, noch ohne Schlüssel. Liefert die Adresse nach allen Weiterleitungen.
    static func find(_ input: String, port: Int, path: String, name: String, session: URLSession, isRight: (JSONNode) -> Bool) async throws -> URL {
        let candidates = candidates(input, port: port)
        guard !candidates.isEmpty else { throw WishError("Das ist keine gültige Adresse.") }
        var hasAnswered = false
        for candidate in candidates {
            guard let url = URL(string: candidate.absoluteString + path) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            do {
                let (data, response) = try await session.data(for: request)
                hasAnswered = true
                guard (response as? HTTPURLResponse)?.statusCode == 200, let json = try? JSONNode(data: data), isRight(json) else { continue }
                // Nach einer Weiterleitung gilt die neue Adresse. So geht der Schlüssel später gleich an die richtige Stelle.
                let final = (response.url ?? url).absoluteString
                guard let end = final.range(of: path, options: .backwards) else { return candidate }
                return URL(string: String(final[..<end.lowerBound])) ?? candidate
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            }
        }
        throw WishError(hasAnswered ? "Unter dieser Adresse antwortet etwas, aber nicht \(name)."
            : "Unter dieser Adresse antwortet kein \(name). Ist dein Gerät im selben Netz, oder ist \(name) von außen erreichbar?")
    }

    static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    static func year(_ date: String?) -> Int? { date.flatMap { Int($0.prefix(4)) }.flatMap { $0 > 1800 ? $0 : nil } }

    /// „1.02:03:04“ oder „02:03:04“ in Minuten.
    static func minutes(_ time: String?) -> Int? {
        guard let time else { return nil }
        let parts = time.split(separator: ":").map(String.init)
        guard parts.count == 3, let minutes = Int(parts[1]), let seconds = Double(parts[2]) else { return nil }
        let first = parts[0].split(separator: ".").compactMap { Int($0) }
        guard let hours = first.last, first.count <= 2 else { return nil }
        let days = first.count == 2 ? first[0] : 0
        return Int((Double(days * 86400 + hours * 3600 + minutes * 60 + Int(seconds)) / 60).rounded(.up))
    }
}

/// Seerr, auch Jellyseerr und Overseerr: Wünsche für Filme und Serien.
public struct SeerrClient: Sendable {
    let server: WishServer

    public init(address: URL, key: String? = nil, cookie: String? = nil, session: URLSession? = nil) {
        server = WishServer(address: address, key: key, cookie: cookie, session: session ?? WishServer.shared)
    }

    public var address: URL { server.address }
    public var key: String? { server.key }
    /// Sitzung nach der Anmeldung über Jellyfin.
    public var cookie: String? { server.cookie }

    public static func find(_ input: String, key: String? = nil, session: URLSession? = nil) async throws -> SeerrClient {
        let address = try await WishServer.find(input, port: 5055, path: "/api/v1/settings/public", name: "Seerr", session: session ?? WishServer.shared) { $0["initialized"].number != nil || $0["initialized"].isTrue }
        return SeerrClient(address: address, key: key, session: session)
    }

    // MARK: - Anmelden über Jellyfin

    /// Die App bestätigt den Code selbst, denn sie ist bei Jellyfin schon angemeldet.
    public func startQuickConnect() async throws -> (code: String, secret: String) {
        let answer = try await server.send("POST", "/api/v1/auth/jellyfin/quickconnect/initiate")
        if let code = answer.json["code"].text, let secret = answer.json["secret"].text { return (code, secret) }
        throw WishError(answer.status == 404 ? "Dieses Seerr ist zu alt für die Anmeldung über Jellyfin. Nimm den API-Schlüssel."
            : "Dieses Seerr nimmt keine Anmeldung über Jellyfin an. Nimm den API-Schlüssel.")
    }

    /// - Returns: Derselbe Dienst, jetzt angemeldet.
    public func finishQuickConnect(_ secret: String) async throws -> SeerrClient {
        let answer = try await server.send("POST", "/api/v1/auth/jellyfin/quickconnect/authenticate", body: ["secret": secret])
        guard answer.status == 200, let cookie = answer.cookie else {
            throw WishError(answer.status == 403 ? "Seerr lässt dein Jellyfin-Konto nicht hinein. Der Verwalter muss dich dort erst eintragen." : "Die Anmeldung bei Seerr hat nicht geklappt.")
        }
        return SeerrClient(address: address, cookie: cookie, session: server.session)
    }

    /// Name des Kontos. Zeigt zugleich, ob die Anmeldung noch gilt.
    public func account() async throws -> String {
        let json = try check(await server.send("GET", "/api/v1/auth/me"))
        return json["displayName"].text ?? json["jellyfinUsername"].text ?? json["username"].text ?? "Seerr"
    }

    // MARK: - Listen

    public func trending(page: Int = 1) async throws -> WishPage { try await list("/api/v1/discover/trending?", page, isMovie: nil) }
    public func movies(page: Int = 1) async throws -> WishPage { try await list("/api/v1/discover/movies?", page, isMovie: true) }
    public func shows(page: Int = 1) async throws -> WishPage { try await list("/api/v1/discover/tv?", page, isMovie: false) }
    public func upcoming(page: Int = 1) async throws -> WishPage { try await list("/api/v1/discover/movies/upcoming?", page, isMovie: true) }
    public func search(_ term: String, page: Int = 1) async throws -> WishPage { try await list("/api/v1/search?query=\(WishServer.escaped(term))&", page, isMovie: nil) }

    private func list(_ path: String, _ page: Int, isMovie: Bool?) async throws -> WishPage {
        let json = try check(await server.send("GET", "\(path)page=\(page)&language=de"))
        var seen = Set<String>()
        return WishPage(items: json["results"].list.compactMap { Self.read($0, isMovie: isMovie) }.filter { seen.insert($0.id).inserted }, hasMore: page < json["totalPages"].int ?? 1)
    }

    /// Alles zu einem Titel, bei Serien auch die Staffeln.
    public func details(_ item: WishItem) async throws -> WishItem {
        let json = try check(await server.send("GET", "/api/v1/\(item.isMovie ? "movie" : "tv")/\(item.tmdbId)?language=de"))
        return Self.read(json, isMovie: item.isMovie) ?? item
    }

    /// Die letzten Wünsche. Seerr nennt nur Nummern, Titel und Bild kommen einzeln dazu.
    public func requests(count: Int = 20, known: [String: WishItem] = [:]) async throws -> [WishItem] {
        let json = try check(await server.send("GET", "/api/v1/request?take=\(count)&skip=0&sort=added"))
        // Nur das Nötige aus der Antwort, denn die Titel laden nebeneinander.
        struct Entry: Sendable { let bare: WishItem }
        let entries = json["results"].list.compactMap { entry -> Entry? in
            let media = entry["media"]
            guard let id = media["tmdbId"].int else { return nil }
            var item = WishItem(tmdbId: id, isMovie: (entry["type"].text ?? media["mediaType"].text) == "movie", title: "")
            item.state = Self.state(media: media["status"].int, request: entry["status"].int, info: media)
            (item.progress, item.minutesLeft) = Self.loaded(media)
            item.requestId = entry["id"].int
            item.by = entry["requestedBy"]["displayName"].text
            return Entry(bare: item)
        }
        let found = try await withThrowingTaskGroup(of: (Int, WishItem?).self) { group in
            for (index, entry) in entries.enumerated() {
                group.addTask {
                    let bare = entry.bare
                    var item: WishItem
                    if let same = known[bare.id] { item = same } else {
                        do { item = try await details(bare) } catch let error as WishError where !error.needsLogin { return (index, nil) }
                    }
                    (item.state, item.progress, item.minutesLeft, item.requestId, item.by) = (bare.state, bare.progress, bare.minutesLeft, bare.requestId, bare.by)
                    return (index, item)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        var seen = Set<String>()
        return found.sorted { $0.0 < $1.0 }.compactMap(\.1).filter { !$0.title.isEmpty && seen.insert($0.id).inserted }
    }

    // MARK: - Wünschen

    /// - Parameter seasons: Nur bei Serien. nil: alle, die noch fehlen.
    /// - Returns: Der neue Stand.
    public func request(_ item: WishItem, seasons: [Int]? = nil) async throws -> WishState {
        var body: [String: Any] = ["mediaType": item.isMovie ? "movie" : "tv", "mediaId": item.tmdbId]
        if !item.isMovie { body["seasons"] = seasons.map { $0 as Any } ?? "all" }
        let answer = try await server.send("POST", "/api/v1/request", body: body)
        let reason = answer.json["message"].text ?? answer.json["error"].text ?? ""
        if answer.status == 202 { throw WishError("Davon ist schon alles da oder gewünscht.") }
        if answer.status == 409 { throw WishError("Das ist schon gewünscht.") }
        if answer.status == 403 {
            if reason.lowercased().contains("quota") { throw WishError("Du hast dein Kontingent bei Seerr für diese Zeit aufgebraucht.") }
            if reason.lowercased().contains("csrf") { throw WishError("In deinem Seerr ist der CSRF-Schutz eingeschaltet. Damit können andere Apps nichts wünschen.") }
            if !reason.isEmpty, !reason.contains("endpoint") { throw WishError("Dein Konto darf sich bei Seerr nichts wünschen. Der Verwalter kann das dort freischalten.") }
        }
        let json = try check(answer)
        return Self.state(media: json["media"]["status"].int, request: json["status"].int, info: json["media"])
    }

    public func withdraw(_ requestId: Int) async throws {
        let answer = try await server.send("DELETE", "/api/v1/request/\(requestId)")
        if ![200, 204, 404].contains(answer.status) { _ = try check(answer) }
    }

    // MARK: - Lesen

    private func check(_ answer: WishServer.Answer) throws -> JSONNode {
        switch answer.status {
        case 200 ..< 300: return answer.json
        case 401, 403: throw WishError("Seerr nimmt die Anmeldung nicht mehr an. Verbinde es neu.", needsLogin: true)
        default: throw WishError("Seerr meldet einen Fehler (\(answer.status)).")
        }
    }

    static func read(_ json: JSONNode, isMovie: Bool?) -> WishItem? {
        let kind = json["mediaType"].text
        guard let id = json["id"].int, kind != "person", kind != "collection", kind != nil || isMovie != nil else { return nil }
        let movie = kind.map { $0 == "movie" } ?? (isMovie == true)
        guard let title = json[movie ? "title" : "name"].text else { return nil }
        let info = json["mediaInfo"]
        // Was schon gewünscht ist, steht einmal am Titel und einmal an der Anfrage.
        var known: [Int: WishState] = [:]
        let requests = info["requests"].list.filter { $0["status"].int != 3 }
        for request in requests {
            for season in request["seasons"].list { if let number = season["seasonNumber"].int { known[number] = state(media: nil, request: request["status"].int, info: JSONNode(nil)) } }
        }
        for season in info["seasons"].list {
            let own = state(media: season["status"].int, request: nil, info: JSONNode(nil))
            if own != .none, let number = season["seasonNumber"].int { known[number] = own }
        }
        var item = WishItem(tmdbId: id, isMovie: movie, title: title)
        item.tvdbId = movie ? nil : json["externalIds"]["tvdbId"].int ?? info["tvdbId"].int
        item.otherTitle = json[movie ? "originalTitle" : "originalName"].text.flatMap { $0 == title ? nil : $0 }
        item.year = WishServer.year(json[movie ? "releaseDate" : "firstAirDate"].text)
        item.poster = picture(json["posterPath"].text, "w500")
        item.backdrop = picture(json["backdropPath"].text, "w1280")
        item.overview = json["overview"].text
        item.rating = json["voteAverage"].number.flatMap { $0 > 0 ? $0 : nil }
        item.state = state(media: info["status"].int, request: nil, info: info)
        (item.progress, item.minutesLeft) = loaded(info)
        item.requestId = requests.count == 1 ? requests[0]["id"].int : nil
        item.seasons = json["seasons"].list.compactMap { season in
            season["seasonNumber"].positive.map { WishSeason(number: $0, episodes: season["episodeCount"].int ?? 0, state: known[$0] ?? .none) }
        }
        return item
    }

    private static func picture(_ path: String?, _ size: String) -> URL? { path.flatMap { $0.hasPrefix("/") ? URL(string: "https://image.tmdb.org/t/p/\(size)\($0)") : nil } }

    /// Titel: 2 wartet, 3 in Arbeit, 4 teilweise da, 5 da. Anfrage: 1 wartet, 2 angenommen, 3 abgelehnt, 4 fehlgeschlagen, 5 fertig.
    static func state(media: Int?, request: Int?, info: JSONNode) -> WishState {
        if media == 5 { return .available }
        if media == 4 { return .partly }
        switch request {
        case 3: return .declined
        case 4: return .failed
        case 1: return .pending
        default: break
        }
        if media == 3 || request == 2 { return loaded(info).0 == nil ? .searching : .loading }
        return media == 2 ? .pending : .none
    }

    private static func loaded(_ info: JSONNode) -> (Double?, Int?) {
        let parts = info["downloadStatus"].list.filter { ($0["size"].number ?? 0) > 0 }
        guard !parts.isEmpty else { return (nil, nil) }
        let size = parts.reduce(0) { $0 + ($1["size"].number ?? 0) }, left = parts.reduce(0) { $0 + ($1["sizeLeft"].number ?? 0) }
        return (min(max(1 - left / size, 0), 1), parts.compactMap { WishServer.minutes($0["timeLeft"].text) }.max())
    }
}

public struct WishChoice: Hashable, Identifiable, Sendable {
    public let id: Int
    public let name: String
}

public struct WishFolder: Hashable, Identifiable, Sendable {
    public let path: String
    /// Freier Platz, falls der Dienst ihn kennt.
    public let freeGigabytes: Double?
    public var id: String { path }
}

/// Was Radarr und Sonarr gemeinsam haben. Beide haben dieselbe Schnittstelle, nur für Filme und Serien.
public protocol ArrClient: Sendable {
    var address: URL { get }
    var key: String { get }
    /// Prüft den Schlüssel und ob wirklich der richtige Dienst antwortet. Radarr und Sonarr sehen sonst gleich aus.
    @discardableResult func version() async throws -> String
    func profiles() async throws -> [WishChoice]
    func folders() async throws -> [WishFolder]
}

struct ArrServer: Sendable {
    let name: String
    let server: WishServer

    init(_ name: String, address: URL, key: String, session: URLSession?) {
        self.name = name
        server = WishServer(address: address, key: key, cookie: nil, session: session ?? WishServer.shared)
    }

    static func find(_ input: String, port: Int, name: String, session: URLSession?) async throws -> URL {
        try await WishServer.find(input, port: port, path: "/ping", name: name, session: session ?? WishServer.shared) { $0["status"].text != nil }
    }

    func version() async throws -> String {
        let json = try await get("/api/v3/system/status")
        if let found = json["appName"].text, found != name { throw WishError("Unter dieser Adresse läuft \(found), nicht \(name).") }
        return json["version"].text ?? ""
    }

    func profiles() async throws -> [WishChoice] {
        try await get("/api/v3/qualityprofile").list.compactMap { entry in entry["id"].int.map { WishChoice(id: $0, name: entry["name"].text ?? "\($0)") } }
    }

    func folders() async throws -> [WishFolder] {
        try await get("/api/v3/rootfolder").list.compactMap { entry in entry["path"].text.map { WishFolder(path: $0, freeGigabytes: entry["freeSpace"].number.map { $0 / 1e9 }) } }
    }

    func get(_ path: String) async throws -> JSONNode {
        let answer = try await server.send("GET", path)
        switch answer.status {
        case 200 ..< 300: return answer.json
        case 401, 403: throw WishError("Der Schlüssel stimmt nicht. Du findest ihn in \(name) unter Settings, General, Security.", needsLogin: true)
        default: throw WishError("\(name) meldet einen Fehler (\(answer.status)).")
        }
    }

    /// - Parameter what: „den Film“ oder „die Serie“.
    func change(_ method: String, _ path: String, _ body: [String: Any], _ what: String) async throws {
        let answer = try await server.send(method, path, body: body)
        if (200 ..< 300).contains(answer.status) { return }
        let reason = answer.json.list.first?["errorMessage"].text ?? answer.json["message"].text
        if answer.status == 400, reason?.lowercased().contains("already been added") == true { throw WishError("Das steht schon in \(name).") }
        if answer.status == 401 || answer.status == 403 { throw WishError("\(name) nimmt den Schlüssel nicht mehr an.", needsLogin: true) }
        throw WishError("\(name) wollte \(what) nicht" + (reason.map { ": \($0)" } ?? " (\(answer.status))."))
    }

    static func secure(_ address: String?) -> URL? { address.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } }
    static func image(_ json: JSONNode, _ kind: String) -> URL? { secure(json["images"].list.first { $0["coverType"].text == kind }?["remoteUrl"].text) }
    static func isStuck(_ entry: JSONNode) -> Bool { entry["trackedDownloadStatus"].text == "error" || entry["status"].text == "failed" }
}

/// Radarr: Filme direkt hinzufügen und sehen, was gerade lädt.
public struct RadarrClient: ArrClient {
    let arr: ArrServer

    public init(address: URL, key: String, session: URLSession? = nil) { arr = ArrServer("Radarr", address: address, key: key, session: session) }

    public static func find(_ input: String, key: String, session: URLSession? = nil) async throws -> RadarrClient {
        RadarrClient(address: try await ArrServer.find(input, port: 7878, name: "Radarr", session: session), key: key.trimmingCharacters(in: .whitespacesAndNewlines), session: session)
    }

    public var address: URL { arr.server.address }
    public var key: String { arr.server.key ?? "" }
    @discardableResult public func version() async throws -> String { try await arr.version() }
    public func profiles() async throws -> [WishChoice] { try await arr.profiles() }
    public func folders() async throws -> [WishFolder] { try await arr.folders() }

    public func search(_ term: String) async throws -> [WishItem] { try await arr.get("/api/v3/movie/lookup?term=\(WishServer.escaped(term))").list.compactMap(Self.read) }

    /// Wie Radarr einen Film kennt. nil, wenn er dort nicht steht.
    public func movie(_ tmdbId: Int) async throws -> WishItem? { try await arr.get("/api/v3/movie?tmdbId=\(tmdbId)").list.compactMap(Self.read).first }

    /// Fügt den Film hinzu und lässt ihn sofort suchen.
    public func add(_ tmdbId: Int, profile: Int, folder: String) async throws {
        let movie = try await arr.get("/api/v3/movie/lookup/tmdb?tmdbId=\(tmdbId)")
        guard movie.isObject else { throw WishError("Radarr kennt diesen Film nicht.") }
        if (movie["id"].int ?? 0) > 0 { throw WishError("Der Film steht schon in Radarr.") }
        let wanted = movie.adding([
            "qualityProfileId": profile, "rootFolderPath": folder, "monitored": true, "minimumAvailability": "released", "addOptions": ["searchForMovie": true, "monitor": "movieOnly"] as [String: Any],
        ])
        try await arr.change("POST", "/api/v3/movie", wanted.object, "den Film")
    }

    /// Was gerade lädt, mit Fortschritt.
    public func queue() async throws -> [WishItem] {
        var seen = Set<String>()
        return try await arr.get("/api/v3/queue?page=1&pageSize=50&includeMovie=true")["records"].list.compactMap { entry -> WishItem? in
            guard var movie = Self.read(entry["movie"]) else { return nil }
            let size = entry["size"].number ?? 0
            movie.state = ArrServer.isStuck(entry) ? .failed : .loading
            movie.progress = size > 0 ? min(max(1 - (entry["sizeleft"].number ?? 0) / size, 0), 1) : nil
            movie.minutesLeft = WishServer.minutes(entry["timeleft"].text)
            return movie
        }.filter { seen.insert($0.id).inserted }
    }

    static func read(_ json: JSONNode) -> WishItem? {
        guard let id = json["tmdbId"].positive, let title = json["title"].text else { return nil }
        var item = WishItem(tmdbId: id, isMovie: true, title: title)
        item.otherTitle = json["originalTitle"].text.flatMap { $0 == title ? nil : $0 }
        item.year = json["year"].positive
        item.poster = ArrServer.secure(json["remotePoster"].text) ?? ArrServer.image(json, "poster")
        item.backdrop = ArrServer.image(json, "fanart")
        item.overview = json["overview"].text
        item.rating = json["ratings"]["tmdb"]["value"].number.flatMap { $0 > 0 ? $0 : nil }
        item.state = json["id"].positive == nil ? .none : json["hasFile"].isTrue ? .available : .searching
        return item
    }
}

/// Sonarr: Serien direkt hinzufügen, auch nur einzelne Staffeln, und sehen, was gerade lädt.
public struct SonarrClient: ArrClient {
    let arr: ArrServer

    public init(address: URL, key: String, session: URLSession? = nil) { arr = ArrServer("Sonarr", address: address, key: key, session: session) }

    public static func find(_ input: String, key: String, session: URLSession? = nil) async throws -> SonarrClient {
        SonarrClient(address: try await ArrServer.find(input, port: 8989, name: "Sonarr", session: session), key: key.trimmingCharacters(in: .whitespacesAndNewlines), session: session)
    }

    public var address: URL { arr.server.address }
    public var key: String { arr.server.key ?? "" }
    @discardableResult public func version() async throws -> String { try await arr.version() }
    public func profiles() async throws -> [WishChoice] { try await arr.profiles() }
    public func folders() async throws -> [WishFolder] { try await arr.folders() }

    public func search(_ term: String) async throws -> [WishItem] {
        let entries = try await arr.get("/api/v3/series/lookup?term=\(WishServer.escaped(term))").list.map { (item: Self.read($0), id: $0["id"].positive) }
        let found = try await withThrowingTaskGroup(of: (Int, WishItem?).self) { group in
            for (index, entry) in entries.enumerated() {
                group.addTask {
                    guard let id = entry.id else { return (index, entry.item) }
                    // In der Suche fehlt bei Serien, die schon in Sonarr stehen, was davon da ist.
                    return (index, Self.read(try await arr.get("/api/v3/series/\(id)")) ?? entry.item)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        var seen = Set<String>()
        return found.sorted { $0.0 < $1.0 }.compactMap(\.1).filter { seen.insert($0.id).inserted }
    }

    /// Alles zu einer Serie, auch die Staffeln. nil, wenn Sonarr sie nicht findet.
    public func show(_ item: WishItem) async throws -> WishItem? { try await lookup(item).flatMap(Self.read) }

    private func lookup(_ item: WishItem) async throws -> JSONNode? {
        if let tvdb = item.tvdbId, tvdb > 0 {
            if let known = try await arr.get("/api/v3/series?tvdbId=\(tvdb)").list.first { return known }
            return try await arr.get("/api/v3/series/lookup?term=tvdb:\(tvdb)").list.first
        }
        var found = item.tmdbId > 0 ? try await arr.get("/api/v3/series/lookup?term=tmdb:\(item.tmdbId)").list : []
        // Findet Sonarr die Nummer nicht, hilft der Name. Dann muss aber die Nummer oder das Jahr stimmen.
        var show = found.first { $0["tmdbId"].int == item.tmdbId } ?? (found.count == 1 ? found[0] : nil)
        for name in [item.otherTitle, item.title].compactMap({ $0 }) where show == nil && !name.isEmpty {
            found = try await arr.get("/api/v3/series/lookup?term=\(WishServer.escaped(name))").list
            show = found.first { item.tmdbId > 0 && $0["tmdbId"].int == item.tmdbId }
                ?? found.first { $0["tmdbId"].positive == nil && $0["title"].text?.lowercased() == name.lowercased() && item.year != nil && $0["year"].int == item.year }
        }
        guard let show, let id = show["id"].positive else { return show }
        let whole = try await arr.get("/api/v3/series/\(id)")
        return whole.isObject ? whole : show
    }

    /// Fügt die Serie hinzu, oder die Staffeln zu einer, die schon in Sonarr steht. Danach sucht Sonarr sofort.
    /// - Parameters:
    ///   - seasons: nil: alle, die noch fehlen.
    ///   - animeFolder: Eigener Ordner für Anime. nil: derselbe wie für alle.
    public func add(_ item: WishItem, seasons: [Int]?, profile: Int, folder: String, animeFolder: String? = nil) async throws {
        guard let show = try await lookup(item), let known = Self.read(show) else { throw WishError("Sonarr kennt diese Serie nicht.") }
        let wanted = Set(known.seasons.filter { seasons?.contains($0.number) ?? $0.isOpen }.map(\.number))
        if seasons != nil, wanted.isEmpty { throw WishError("Sonarr zählt die Staffeln dieser Serie anders. Wünsch dir alle.") }
        let id = show["id"].positive
        if id != nil, wanted.isEmpty { throw WishError("Davon ist schon alles da oder gewünscht.") }
        // Was in Sonarr schon überwacht wird, bleibt so.
        let list = show["seasons"].list.map { season in season.adding(["monitored": season["seasonNumber"].int.map(wanted.contains) == true || id != nil && season["monitored"].isTrue]).object }
        var body = show.adding(["seasons": list, "monitored": true]).object
        guard let id else {
            // Bei Anime zählt Sonarr die Folgen durch, sonst findet es viele nicht.
            let isAnime = show["genres"].list.contains { $0.text?.lowercased() == "anime" }
            if isAnime { body["seriesType"] = "anime" }
            body["qualityProfileId"] = profile
            body["rootFolderPath"] = isAnime ? animeFolder ?? folder : folder
            body["seasonFolder"] = true
            body["monitorNewItems"] = seasons == nil ? "all" : "none"
            body["addOptions"] = ["searchForMissingEpisodes": true]
            return try await arr.change("POST", "/api/v3/series", body, "die Serie")
        }
        try await arr.change("PUT", "/api/v3/series/\(id)", body, "die Serie")
        // Einzelne Folgen können abgeschaltet sein, etwa weil sie schon einmal da waren und gelöscht wurden.
        let episodes = try await arr.get("/api/v3/episode?seriesId=\(id)").list.filter { episode in
            episode["seasonNumber"].int.map(wanted.contains) == true && !episode["hasFile"].isTrue && !episode["monitored"].isTrue
        }.compactMap { $0["id"].int }
        if !episodes.isEmpty { try await arr.change("PUT", "/api/v3/episode/monitor", ["episodeIds": episodes, "monitored": true], "die Folgen") }
        try await arr.change("POST", "/api/v3/command", ["name": "MissingEpisodeSearch", "seriesId": id], "die Suche")
    }

    /// Was gerade lädt, je Serie zusammengezählt.
    public func queue() async throws -> [WishItem] {
        var order: [String] = [], shows: [String: WishItem] = [:], parts: [String: [String: JSONNode]] = [:]
        for entry in try await arr.get("/api/v3/queue?page=1&pageSize=200&includeSeries=true")["records"].list {
            guard let show = Self.read(entry["series"]) else { continue }
            if shows[show.id] == nil { order.append(show.id) }
            shows[show.id] = show
            // Eine ganze Staffel steht einmal je Folge da, jedes Mal mit der vollen Größe.
            parts[show.id, default: [:]][entry["downloadId"].text ?? "\(entry["id"].int ?? 0)"] = entry
        }
        return order.compactMap { id in
            guard var show = shows[id] else { return nil }
            let running = (parts[id] ?? [:]).values.filter { !ArrServer.isStuck($0) }
            let size = running.reduce(0) { $0 + ($1["size"].number ?? 0) }, left = running.reduce(0) { $0 + ($1["sizeleft"].number ?? 0) }
            show.state = running.isEmpty ? .failed : .loading
            show.progress = size > 0 ? min(max(1 - left / size, 0), 1) : nil
            show.minutesLeft = running.compactMap { WishServer.minutes($0["timeleft"].text) }.max()
            return show
        }
    }

    static func read(_ json: JSONNode) -> WishItem? {
        guard let id = json["tvdbId"].positive, let title = json["title"].text else { return nil }
        let isKnown = json["id"].positive != nil, isWatched = json["monitored"].isTrue
        var item = WishItem(tmdbId: json["tmdbId"].int ?? 0, isMovie: false, title: title)
        item.tvdbId = id
        item.year = json["year"].positive
        item.poster = ArrServer.secure(json["remotePoster"].text) ?? ArrServer.image(json, "poster")
        item.backdrop = ArrServer.image(json, "fanart")
        item.overview = json["overview"].text
        item.rating = json["ratings"]["value"].number.flatMap { $0 > 0 ? $0 : nil }
        item.seasons = json["seasons"].list.compactMap { season -> WishSeason? in
            guard let number = season["seasonNumber"].positive else { return nil }
            let files = season["statistics"]["episodeFileCount"].int ?? 0, total = season["statistics"]["totalEpisodeCount"].int ?? 0
            var state = WishState.none
            if isKnown, files > 0 { state = files >= total ? .available : .partly } else if isKnown, isWatched, season["monitored"].isTrue { state = .searching }
            return WishSeason(number: number, episodes: total, state: state)
        }.sorted { $0.number < $1.number }
        // Angekündigte Staffeln ohne Folgen zählen nicht mit.
        let states = Set(item.seasons.filter { $0.episodes > 0 }.map(\.state))
        item.state = states == [.available] ? .available : states.contains(.available) || states.contains(.partly) ? .partly : item.seasons.contains { $0.state == .searching } ? .searching : .none
        return item
    }
}
