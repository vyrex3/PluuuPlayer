import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Spricht mit Trakt, Simkl, WeTrakr, AniList und MyAnimeList. Hält selbst keine Anmeldung.
public struct TrackerClient: Sendable {
    public let service: TrackerService
    public let clientID: String
    let appVersion: String
    let session: URLSession

    public init(service: TrackerService, clientID: String, appVersion: String, session: URLSession = .shared) {
        self.service = service
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appVersion = appVersion
        self.session = session
    }

    // MARK: - Anmelden mit Code (Trakt, Simkl, WeTrakr)

    public func requestDeviceCode() async throws -> DeviceCode {
        struct Response: Decodable {
            let device_code: String
            let user_code: String
            let verification_url: String?
            let verification_uri: String?
            let verification_uri_complete: String?
            let expires_in: Int
            let interval: Int?
        }
        let request = try service == .simkl
            ? formRequest("https://api.simkl.com/oauth2/device", [
                ("client_id", clientID), ("scope", "media:read media:write"),
            ])
            : jsonRequest(authAddress + "/oauth/device/code", ["client_id": .string(clientID)])
        let (data, status) = try await send(request)
        guard status == 200 else {
            throw [400, 401, 403, 404].contains(status) ? TrackerError.notRegistered : TrackerError.http(status)
        }
        let response = try decode(Response.self, data)
        let address = response.verification_uri_complete ?? response.verification_url ?? response.verification_uri
        guard let url = address.flatMap(URL.init(string:)), url.scheme == "https" else { throw TrackerError.invalidResponse }
        return DeviceCode(
            deviceCode: response.device_code, userCode: response.user_code, verificationURL: url,
            expiresIn: response.expires_in, interval: max(response.interval ?? 5, 1)
        )
    }

    /// Fragt nach, bis der Code auf der Webseite bestätigt oder abgelaufen ist.
    public func waitForApproval(of code: DeviceCode) async throws -> TrackerToken {
        let deadline = Date.now.addingTimeInterval(Double(code.expiresIn))
        var interval = code.interval
        while Date.now < deadline {
            try await Task.sleep(for: .seconds(interval))
            let request = try service == .simkl
                ? formRequest("https://api.simkl.com/oauth2/token", [
                    ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
                    ("client_id", clientID), ("device_code", code.deviceCode),
                ])
                : jsonRequest(authAddress + "/oauth/device/token", [
                    service == .trakt ? "code" : "device_code": .string(code.deviceCode),
                    "client_id": .string(clientID),
                ])
            // Ein kurzer Netzausfall beim Warten ist kein Grund aufzugeben.
            guard let (data, status) = try? await send(request) else {
                try Task.checkCancellation()
                continue
            }
            if status == 200 { return try token(from: data) }
            switch Self.approvalState(service: service, status: status, data: data) {
            case .pending: continue
            case .slowDown: interval += 5
            case .failed(let error): throw error
            }
        }
        throw TrackerError.expired
    }

    private var authAddress: String { service == .trakt ? "https://auth.trakt.tv" : "https://api.wetrakr.com" }

    enum ApprovalState: Equatable {
        case pending, slowDown, failed(TrackerError)
    }

    static func approvalState(service: TrackerService, status: Int, data: Data) -> ApprovalState {
        struct Failure: Decodable { let error: String? }
        let error = (try? JSONDecoder().decode(Failure.self, from: data))?.error
        if service != .simkl {
            return switch status {
            // Trakt antwortet beim Warten ohne Text, WeTrakr nennt den Grund.
            case 400: service == .trakt || error == "authorization_pending" ? .pending : .failed(.http(status))
            case 429: .slowDown
            case 418: .failed(.denied)
            case 404, 409, 410: .failed(.expired)
            default: status >= 500 ? .pending : .failed(.http(status))
            }
        }
        return switch error {
        case "authorization_pending": .pending
        case "slow_down": .slowDown
        case "access_denied": .failed(.denied)
        case "expired_token": .failed(.expired)
        case "invalid_client", "unauthorized_client": .failed(.notRegistered)
        default: status >= 500 ? .pending : .failed(.http(status))
        }
    }

    // MARK: - Anmelden im Browser (AniList, MyAnimeList)

    public static func makeVerifier() -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0 ..< 96).map { _ in letters.randomElement()! })
    }

    public func authorizationURL(verifier: String, state: String, returnTo: String? = nil) -> URL {
        var components: URLComponents
        if service == .aniList {
            components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "response_type", value: "token"),
            ]
        } else {
            components = URLComponents(string: "https://myanimelist.net/v1/oauth2/authorize")!
            components.queryItems = [
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "redirect_uri", value: returnTo ?? service.redirectURL),
                URLQueryItem(name: "code_challenge", value: verifier),
                // MyAnimeList unterstützt nur dieses Verfahren.
                URLQueryItem(name: "code_challenge_method", value: "plain"),
            ]
        }
        return components.url!
    }

    public func token(fromCallback url: URL, verifier: String, state: String, returnTo: String? = nil) async throws -> TrackerToken {
        let values = Self.callbackValues(url)
        if values["error"] == "access_denied" { throw TrackerError.denied }
        if service == .aniList {
            guard let token = values["access_token"] else { throw TrackerError.invalidResponse }
            let expiry = values["expires_in"].flatMap(Double.init).map { Date.now.addingTimeInterval($0) }
            return TrackerToken(accessToken: token, expiresAt: expiry)
        }
        guard let code = values["code"], values["state"] == state else { throw TrackerError.invalidResponse }
        let (data, status) = try await send(formRequest("https://myanimelist.net/v1/oauth2/token", [
            ("client_id", clientID), ("grant_type", "authorization_code"), ("code", code),
            ("redirect_uri", returnTo ?? service.redirectURL), ("code_verifier", verifier),
        ]))
        guard status == 200 else { throw status == 401 ? TrackerError.notRegistered : TrackerError.http(status) }
        return try token(from: data)
    }

    /// Liest die Antwort aus Abfrage und Fragment. AniList schickt das Token hinter dem "#".
    static func callbackValues(_ url: URL) -> [String: String] {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var fragment = URLComponents()
        fragment.percentEncodedQuery = components?.percentEncodedFragment
        let items = (components?.queryItems ?? []) + (fragment.queryItems ?? [])
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }) { first, _ in first }
    }

    // MARK: - Token erneuern

    public func refresh(_ token: TrackerToken) async throws -> TrackerToken {
        guard let refreshToken = token.refreshToken else { throw TrackerError.signedOut }
        let request: URLRequest
        switch service {
        case .trakt:
            request = try jsonRequest("https://auth.trakt.tv/oauth/token", [
                "refresh_token": .string(refreshToken), "client_id": .string(clientID),
                "redirect_uri": .string(service.redirectURL), "grant_type": .string("refresh_token"),
            ])
        case .weTrakr:
            request = try jsonRequest(authAddress + "/oauth/token/refresh", ["refresh_token": .string(refreshToken)])
        case .simkl:
            request = formRequest("https://api.simkl.com/oauth2/token", [
                ("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID),
            ])
        case .myAnimeList:
            request = formRequest("https://myanimelist.net/v1/oauth2/token", [
                ("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID),
            ])
        case .aniList:
            throw TrackerError.signedOut
        }
        let (data, status) = try await send(request)
        guard status == 200 else { throw (400 ..< 500).contains(status) ? TrackerError.signedOut : TrackerError.http(status) }
        var fresh = try self.token(from: data)
        if fresh.refreshToken == nil { fresh.refreshToken = refreshToken }
        return fresh
    }

    private func token(from data: Data) throws -> TrackerToken {
        struct Response: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Double?
        }
        let response = try decode(Response.self, data)
        return TrackerToken(
            accessToken: response.access_token, refreshToken: response.refresh_token,
            expiresAt: response.expires_in.map { Date.now.addingTimeInterval($0) }
        )
    }

    // MARK: - Wiedergabe melden (Trakt, Simkl, WeTrakr)

    /// Einmal pro Aktion des Benutzers aufrufen, nie regelmäßig. Die Dienste rechnen selbst weiter.
    public func scrobble(_ event: TrackingEvent, _ item: TrackedItem, progress: Double, token: TrackerToken) async throws {
        let (_, status) = try await send(scrobbleRequest(event, item, progress: progress, token: token))
        switch status {
        // 409: gerade eben schon eingetragen. 422: weniger als ein Prozent gesehen.
        case 200 ..< 300, 409, 422: return
        case 401: throw TrackerError.signedOut
        case 404: throw TrackerError.unknownTitle
        default: throw TrackerError.http(status)
        }
    }

    func scrobbleRequest(
        _ event: TrackingEvent, _ item: TrackedItem, progress: Double, token: TrackerToken
    ) throws -> URLRequest {
        var body: [String: JSONValue] = ["progress": .double((min(max(progress, 0), 100) * 100).rounded() / 100)]
        var media: [String: JSONValue] = ["title": .string(item.title), "ids": .object(Self.jsonIDs(item.ids))]
        if let year = item.year { media["year"] = .int(year) }
        if let episode = item.episode {
            body[service == .simkl && item.isAnime ? "anime" : "show"] = .object(media)
            var details: [String: JSONValue] = ["season": .int(episode.season), "number": .int(episode.number)]
            let ids = Self.jsonIDs(episode.ids)
            if service == .trakt, !ids.isEmpty { details["ids"] = .object(ids) }
            body["episode"] = .object(details)
        } else {
            body["movie"] = .object(media)
        }

        var request: URLRequest
        if service == .simkl {
            var components = URLComponents(string: "https://api.simkl.com/scrobble/\(event.rawValue)")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "app-name", value: "pluuu-player"),
                URLQueryItem(name: "app-version", value: appVersion),
            ]
            request = try jsonRequest(components.url!.absoluteString, body)
        } else {
            let host = service == .trakt ? "api.trakt.tv" : "api.wetrakr.com"
            request = try jsonRequest("https://\(host)/scrobble/\(event.rawValue)", body)
        }
        request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Nur Kennungen, die beide Dienste verstehen. Zahlen müssen auch als Zahlen ankommen.
    static func jsonIDs(_ ids: [String: String]) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        if let imdb = ids["imdb"], imdb.hasPrefix("tt") { result["imdb"] = .string(imdb) }
        for name in ["tmdb", "tvdb"] {
            if let number = ids[name].flatMap({ Int($0) }) { result[name] = .int(number) }
        }
        return result
    }

    // MARK: - Anfragen

    func jsonRequest(_ address: String, _ body: [String: JSONValue]) throws -> URLRequest {
        var request = baseRequest(address)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    func formRequest(_ address: String, _ fields: [(String, String)]) -> URLRequest {
        var request = baseRequest(address)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form(fields).utf8)
        return request
    }

    static func form(_ fields: [(String, String)]) -> String {
        fields.map { "\(encoded($0.0))=\(encoded($0.1))" }.joined(separator: "&")
    }

    static func encoded(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    func baseRequest(_ address: String) -> URLRequest {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("pluuu-player/\(appVersion)", forHTTPHeaderField: "User-Agent")
        switch service {
        case .trakt:
            request.setValue("2", forHTTPHeaderField: "trakt-api-version")
            request.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        case .weTrakr:
            request.setValue("1", forHTTPHeaderField: "wetrakr-api-version")
            request.setValue(clientID, forHTTPHeaderField: "wetrakr-api-key")
            request.setValue("de-DE", forHTTPHeaderField: "wetrakr-api-language")
            request.setValue("DE", forHTTPHeaderField: "wetrakr-api-country")
        case .simkl, .aniList, .myAnimeList:
            break
        }
        return request
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func decode<Value: Decodable>(_ type: Value.Type, _ data: Data) throws -> Value {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw TrackerError.invalidResponse }
    }
}
