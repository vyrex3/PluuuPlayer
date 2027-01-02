import Foundation

public enum TrackerService: String, Codable, CaseIterable, Identifiable, Sendable {
    case trakt, simkl, weTrakr, aniList, myAnimeList

    public var id: Self { self }

    public var title: String {
        switch self {
        case .trakt: "Trakt"
        case .simkl: "Simkl"
        case .weTrakr: "WeTrakr"
        case .aniList: "AniList"
        case .myAnimeList: "MyAnimeList"
        }
    }

    /// Adresse, zu der die Anmeldeseite zurückkehrt. Muss genau so beim Dienst registriert sein.
    /// Trakt lässt bei Apps nur https zu. Die Anmeldung per Code kehrt nie dorthin zurück, beim Erneuern des
    /// Tokens verlangt Trakt die Adresse aber trotzdem. Simkl und WeTrakr brauchen keine.
    var redirectURL: String {
        switch self {
        case .trakt: "https://trakt.tv"
        case .simkl, .weTrakr: ""
        case .aniList, .myAnimeList: "\(Self.callbackScheme)://\(rawValue.lowercased())"
        }
    }

    public static let callbackScheme = "pluuuplayer"
    /// Seite im Internet, zu der die Dienste nach der Anmeldung am Handy zurückkehren. Sie reicht die Antwort an den Fernseher im selben Netz weiter. Liegt auf dem Branch gh-pages.
    public static let page = "https://vyrex3.github.io/PluuuPlayer/anmelden/"

    /// Diese Dienste bestätigen einen Code auf ihrer Seite, die reinen Anime-Dienste kehren selbst zur App zurück.
    public var usesDeviceCode: Bool { !tracksOnlyAnime }
    public var tracksOnlyAnime: Bool { self == .aniList || self == .myAnimeList }
    /// Ob sich Handy und Fernseher eine Anmeldung teilen können. MyAnimeList erneuert sie monatlich, zwei Geräte mit derselben würden sich gegenseitig abmelden.
    public var sharesSignIn: Bool { self != .myAnimeList }
}

public struct TrackerToken: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?

    public init(accessToken: String, refreshToken: String? = nil, expiresAt: Date? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// Etwas früher als nötig, damit das Token nicht mitten in einer Anfrage abläuft.
    public func needsRefresh(now: Date = .now) -> Bool {
        expiresAt.map { $0.timeIntervalSince(now) < 3600 } ?? false
    }
}

public struct DeviceCode: Equatable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURL: URL
    public let expiresIn: Int
    public let interval: Int

    public init(deviceCode: String, userCode: String, verificationURL: URL, expiresIn: Int, interval: Int) {
        (self.deviceCode, self.userCode, self.verificationURL, self.expiresIn, self.interval) = (deviceCode, userCode, verificationURL, expiresIn, interval)
    }

    /// Adresse für den QR-Code, möglichst mit ausgefülltem Code. Trakt nimmt ihn am Ende der Adresse an, andere Dienste liefern sie schon fertig.
    public var scanURL: URL {
        guard let host = verificationURL.host(), host == "trakt.tv" || host.hasSuffix(".trakt.tv"), !verificationURL.path().contains(userCode) else { return verificationURL }
        return verificationURL.appending(path: userCode)
    }

    /// Adresse zum Abtippen, ohne alles, was dabei stört.
    public var shortAddress: String {
        let path = verificationURL.path().replacingOccurrences(of: "/\(userCode)", with: "")
        return (verificationURL.host() ?? "") + (path == "/" ? "" : path)
    }
}

public enum TrackerError: LocalizedError, Equatable {
    case notRegistered
    case denied
    case expired
    case signedOut
    case unknownTitle
    case listFull
    case alreadyListed
    case busy
    case http(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .notRegistered: "Der Dienst kennt Pluuu Player nicht. Die App muss dort neu registriert werden."
        case .denied: "Du hast die Verbindung auf der Webseite abgelehnt."
        case .expired: "Der Code ist abgelaufen. Starte die Verbindung neu."
        case .signedOut: "Die Anmeldung ist abgelaufen. Verbinde den Dienst neu."
        case .unknownTitle: "Der Dienst kennt diesen Titel nicht."
        case .listFull: "Deine Liste ist beim Dienst voll. Mehr Platz gibt es dort nur mit einem bezahlten Konto."
        case .alreadyListed: "Der Titel steht dort schon auf einer anderen Liste, zum Beispiel „Schaue ich“ oder „Fertig“."
        case .busy: "Der Dienst braucht eine kurze Pause. Versuch es in einer Minute noch einmal."
        case .http(let status): "Der Dienst meldet einen Fehler (HTTP \(status))."
        case .invalidResponse: "Der Dienst hat unerwartet geantwortet."
        }
    }
}

/// Ein Film oder eine Folge mit allem, woran die Dienste den Titel erkennen.
public struct TrackedItem: Equatable, Sendable {
    public struct Episode: Equatable, Sendable {
        public let season: Int
        public let number: Int
        public let ids: [String: String]

        public init(season: Int, number: Int, ids: [String: String]) {
            self.season = season
            self.number = number
            self.ids = ids
        }
    }

    /// Titel des Films oder der Serie.
    public let title: String
    public let year: Int?
    /// Kennungen des Films oder der Serie, Schlüssel klein geschrieben: "imdb", "tmdb", "tvdb", "anilist" …
    public let ids: [String: String]
    /// nil bei Filmen.
    public let episode: Episode?
    public let isAnime: Bool

    public init(title: String, year: Int?, ids: [String: String], episode: Episode?, isAnime: Bool) {
        self.title = title
        self.year = year
        self.ids = ids
        self.episode = episode
        self.isAnime = isAnime
    }
}

public enum TrackingEvent: String, Sendable {
    case start, pause, stop
}

/// JSON-Wert, der sich ohne eigene Typen für jede Anfrage zusammensetzen lässt.
enum JSONValue: Encodable, Equatable {
    case string(String), int(Int), double(Double), object([String: JSONValue]), array([JSONValue])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        }
    }
}
