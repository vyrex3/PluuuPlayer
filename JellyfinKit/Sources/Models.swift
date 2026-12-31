import Foundation

// MARK: - Server und Anmeldung

public struct PublicSystemInfo: Decodable, Sendable {
    public let id: String?
    public let serverName: String?
    public let version: String?
    public let productName: String?
}

public struct QuickConnectState: Decodable, Sendable {
    public let secret: String
    public let code: String
    public let authenticated: Bool
}

public struct Credentials: Codable, Hashable, Sendable {
    public let userId: String
    public let userName: String
    public let accessToken: String

    public init(userId: String, userName: String, accessToken: String) {
        self.userId = userId
        self.userName = userName
        self.accessToken = accessToken
    }
}

struct AuthenticationResult: Decodable {
    struct User: Decodable {
        let id: String
        let name: String?
    }

    let user: User
    let accessToken: String
}

// MARK: - Mediathek

public struct JellyfinItem: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case movie, series, season, episode, video, channel, collection, other
    }

    public struct UserData: Codable, Hashable, Sendable {
        public var playbackPositionTicks: Int64?
        public var playedPercentage: Double?
        public var played: Bool?
        public var unplayedItemCount: Int?
        /// Wann zuletzt geschaut, zum Vergleich mit dem Stand anderer Dienste.
        public var lastPlayedDate: String?
        public var isFavorite: Bool?

        public init(playbackPositionTicks: Int64? = nil, playedPercentage: Double? = nil) {
            self.playbackPositionTicks = playbackPositionTicks
            self.playedPercentage = playedPercentage
        }

        public var lastPlayed: Date? { lastPlayedDate.flatMap(LiveProgram.date) }
    }

    public let id: String
    public let name: String?
    public let type: String?
    public let collectionType: String?
    /// Bei Wiedergabelisten: „Video“ oder „Audio“.
    public let mediaType: String?
    /// Titel in der Sprache des Landes, aus dem der Film kommt.
    public let originalTitle: String?
    public let overview: String?
    public let genres: [String]?
    public internal(set) var tags: [String]?
    public let productionYear: Int?
    public let officialRating: String?
    public let communityRating: Double?
    public let runTimeTicks: Int64?
    public let indexNumber: Int?
    public let parentIndexNumber: Int?
    public let seriesId: String?
    public let seriesName: String?
    public let seasonId: String?
    public let imageTags: [String: String]?
    public let backdropImageTags: [String]?
    public let parentBackdropItemId: String?
    public let parentBackdropImageTags: [String]?
    public let seriesPrimaryImageTag: String?
    public var userData: UserData?
    public let mediaSources: [JellyfinMediaSource]?
    public let people: [JellyfinPerson]?
    public let chapters: [JellyfinChapter]?
    /// Nur beim laufenden Titel eines anderen Geräts: die Spuren der Quelle, die dort läuft.
    public let mediaStreams: [JellyfinStream]?
    /// Kennungen bei Datenbanken wie IMDb und TMDB. Der Name der Datenbank ist der Schlüssel.
    public let providerIds: [String: String?]?
    /// Nur bei Sendern: Programmplatz und laufende Sendung.
    public let channelNumber: String?
    public var currentProgram: LiveProgram?
    /// Vorschaubilder zum Spulen, je Quelle und Breite.
    public let trickplay: [String: [String: TrickplayInfo]]?
    /// Trailer im Internet, meistens bei YouTube.
    public let remoteTrailers: [RemoteTrailer]?

    public var title: String { name ?? "Ohne Titel" }

    public var kind: Kind {
        switch type ?? "" {
        case "Movie": .movie
        case "Series": .series
        case "Season": .season
        case "Episode": .episode
        case "Video", "MusicVideo", "Trailer", "Recording": .video
        case "TvChannel", "LiveTvChannel": .channel
        case "CollectionFolder", "UserView", "Folder", "BoxSet", "Playlist": .collection
        default: .other
        }
    }

    public var isPlaylist: Bool { type == "Playlist" }

    /// Was sich als gesehen markieren lässt.
    public var canBePlayed: Bool {
        switch kind {
        case .movie, .episode, .video, .series, .season: true
        default: false
        }
    }

    public var isPlayable: Bool {
        switch kind {
        case .movie, .episode, .video, .channel: true
        default: false
        }
    }

    public var runtimeSeconds: Double? { runTimeTicks.map(Ticks.seconds) }
    public var resumeSeconds: Double { Ticks.seconds(userData?.playbackPositionTicks ?? 0) }

    /// Anime erkennt man je nach Datenbank des Servers am Genre, am Schlagwort oder an der Herkunft der Daten.
    public var isAnime: Bool {
        let words = (genres ?? []) + (tags ?? [])
        if words.contains(where: { $0.localizedCaseInsensitiveContains("anime") }) { return true }
        let known = Set((providerIds ?? [:]).filter { $0.value?.isEmpty == false }.keys.map { $0.lowercased() })
        return !known.isDisjoint(with: ["anilist", "anidb", "myanimelist"])
    }

    /// Nichts spricht dagegen: Das Genre fehlt oder heißt nur „Animation“. Dann hilft eine Nachfrage bei AniList.
    public var couldBeAnime: Bool {
        guard !isAnime else { return true }
        guard kind == .movie || kind == .series else { return false }
        guard let genres, !genres.isEmpty else { return true }
        return genres.contains { $0.localizedCaseInsensitiveContains("anim") || $0.localizedCaseInsensitiveContains("zeichentrick") }
    }

    /// Derselbe Titel, als Anime gekennzeichnet.
    public func asAnime() -> JellyfinItem {
        guard !isAnime else { return self }
        var item = self
        item.tags = (tags ?? []) + ["Anime"]
        return item
    }

    /// "S2 E5" für Episoden, sonst nil.
    public var episodeLabel: String? {
        guard kind == .episode, let episode = indexNumber else { return nil }
        guard let season = parentIndexNumber else { return "E\(episode)" }
        return "S\(season) E\(episode)"
    }

    func imageTag(_ name: String) -> String? {
        // Ob die Schlüsselumwandlung auch für Wörterbücher gilt, ist je nach Foundation verschieden.
        imageTags?[name] ?? imageTags?[name.prefix(1).lowercased() + name.dropFirst()]
    }
}

public struct JellyfinPerson: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let role: String?
    public let type: String?
    public let primaryImageTag: String?

    public var isActor: Bool { type == "Actor" || type == "GuestStar" }
}

/// Eine Sendung im Fernsehprogramm.
public struct LiveProgram: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let episodeTitle: String?
    public let overview: String?
    public let startDate: String?
    public let endDate: String?
    public let channelId: String?
    public let imageTags: [String: String]?
    public let isSeries: Bool?

    func imageTag(_ name: String) -> String? { imageTags?[name] ?? imageTags?[name.prefix(1).lowercased() + name.dropFirst()] }

    public var title: String { name ?? "Ohne Titel" }
    public var start: Date? { startDate.flatMap(Self.date) }
    public var end: Date? { endDate.flatMap(Self.date) }

    /// Wie viel der Sendung zu einem Zeitpunkt schon vorbei ist, von 0 bis 1.
    public func progress(at now: Date) -> Double? {
        guard let start, let end, end > start else { return nil }
        return min(max(now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }

    /// Der Server schreibt sieben Nachkommastellen, das versteht Foundation nicht.
    static func date(_ text: String) -> Date? {
        let whole = text.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
        return try? Date(whole.hasSuffix("Z") || whole.contains("+") ? whole : whole + "Z", strategy: .iso8601)
    }
}

public struct ItemsPage: Decodable, Sendable {
    public let items: [JellyfinItem]
    public let totalRecordCount: Int?
}

// MARK: - Medien

public struct JellyfinMediaSource: Codable, Hashable, Sendable {
    public let id: String?
    public let name: String?
    public let container: String?
    public let eTag: String?
    public let path: String?
    public let `protocol`: String?
    public let isRemote: Bool?
    public let requiredHttpHeaders: [String: String?]?
    public let runTimeTicks: Int64?
    public let size: Int64?
    public let bitrate: Int?
    public let supportsDirectPlay: Bool?
    public let supportsTranscoding: Bool?
    public let transcodingUrl: String?
    /// Gesetzt, wenn der Server einen Sender geöffnet hat.
    public let liveStreamId: String?
    public let isInfiniteStream: Bool?
    public internal(set) var mediaStreams: [JellyfinStream]?
    /// Gesetzt, wenn die Datei zu einem anderen Eintrag desselben Titels gehört. Abgespielt wird dann dieser.
    public internal(set) var owner: JellyfinItem?

    public var isLive: Bool { liveStreamId != nil || isInfiniteStream == true }
    /// Eine Quelle im Netz, die der Server noch nie geöffnet hat. Vorschläge prüft er erst dann, und das kann dauern.
    public var isUnchecked: Bool {
        !isLive && !(mediaStreams ?? []).contains { $0.type == "Video" } && (self.protocol == "Http" || path?.lowercased().hasPrefix("http") == true)
    }
    /// Datenrate der ganzen Datei in Bit je Sekunde. Nennt der Server sie nicht, ergibt sie sich aus Größe und Länge.
    public var totalBitrate: Double? {
        if let bitrate, bitrate > 0 { return Double(bitrate) }
        guard let size, size > 0, let runTimeTicks, runTimeTicks > 0 else { return nil }
        return Double(size) * 8 / Ticks.seconds(runTimeTicks)
    }

    public var videoStream: JellyfinStream? { mediaStreams?.first { $0.type == "Video" } }
    /// Ob diese Tonspur Dolby Atmos hat. Kennt der Server die Datei nicht genau, wie oft bei Online-Quellen, steht es meistens in ihrem Namen.
    /// - Parameter index: Nummer der Spur in der Datei.
    public func hasAtmos(track index: Int, codec: String) -> Bool {
        let codec = codec.lowercased()
        guard ["eac3", "truehd"].contains(codec) else { return false }
        if let stream = audioStreams.first(where: { $0.index == index }), stream.isAtmos { return true }
        let sameCodec = audioStreams.filter { $0.codec?.lowercased() == codec }
        // Bei mehreren Spuren gilt der Name für die erste mit diesem Format.
        guard sameCodec.isEmpty || sameCodec.first?.index == index else { return false }
        return [name, path].contains { $0?.range(of: "(?<![A-Za-z0-9])Atmos(?![A-Za-z0-9])", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    public var audioStreams: [JellyfinStream] { mediaStreams?.filter { $0.type == "Audio" } ?? [] }
    public var subtitleStreams: [JellyfinStream] { mediaStreams?.filter { $0.type == "Subtitle" } ?? [] }
}

public struct JellyfinStream: Codable, Hashable, Sendable {
    public let index: Int?
    public let type: String?
    public let codec: String?
    public let profile: String?
    public let language: String?
    public let title: String?
    public let displayTitle: String?
    public let isDefault: Bool?
    public let isForced: Bool?
    public let isHearingImpaired: Bool?
    public let isExternal: Bool?
    public let deliveryMethod: String?
    public let deliveryUrl: String?
    public let width: Int?
    public let height: Int?
    public let channels: Int?
    public let videoRangeType: String?
    public let audioSpatialFormat: String?
    public let bitRate: Int?
    public let averageFrameRate: Double?

    public var isAtmos: Bool { audioSpatialFormat == "DolbyAtmos" || profile?.lowercased().contains("atmos") == true }
}

struct PlaybackInfoResponse: Decodable {
    let mediaSources: [JellyfinMediaSource]?
    let playSessionId: String?
    let errorCode: String?
}

/// Jellyfin rechnet Zeiten in Ticks zu 100 Nanosekunden.
public enum Ticks {
    public static func seconds(_ ticks: Int64) -> Double { Double(ticks) / 10_000_000 }

    public static func from(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64(seconds * 10_000_000)
    }
}

extension JellyfinMediaSource {
    /// Quelle ohne nähere Angaben, etwa für eine geladene Datei.
    public static func named(_ name: String?, id: String?) -> JellyfinMediaSource {
        JellyfinMediaSource(
            id: id, name: name, container: nil, eTag: nil, path: nil, protocol: nil, isRemote: nil, requiredHttpHeaders: nil,
            runTimeTicks: nil, size: nil, bitrate: nil, supportsDirectPlay: nil, supportsTranscoding: nil, transcodingUrl: nil,
            liveStreamId: nil, isInfiniteStream: nil, mediaStreams: nil
        )
    }
}

extension JellyfinItem {
    /// Für Beispielinhalte: liest einen Titel aus dem JSON-Format des Servers.
    public init(demoJSON: String) throws {
        self = try JellyfinJSON.decoder().decode(JellyfinItem.self, from: Data(demoJSON.utf8))
    }
}

extension JellyfinClient {
    /// Für Beispielinhalte: eine Sendung aus dem Programm.
    public static func demoProgram(_ json: String) throws -> LiveProgram { try JellyfinJSON.decoder().decode(LiveProgram.self, from: Data(json.utf8)) }
    /// Für Beispielinhalte: andere Geräte am selben Server.
    public static func demoDevices(_ json: String) throws -> [RemoteDevice] { try JellyfinJSON.decoder().decode([RemoteDevice].self, from: Data(json.utf8)) }
}
