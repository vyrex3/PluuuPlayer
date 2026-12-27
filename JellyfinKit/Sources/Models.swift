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

public struct JellyfinItem: Decodable, Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case movie, series, season, episode, video, collection, other
    }

    public struct UserData: Decodable, Hashable, Sendable {
        public let playbackPositionTicks: Int64?
        public let playedPercentage: Double?
        public let played: Bool?
        public let unplayedItemCount: Int?
    }

    public let id: String
    public let name: String?
    public let type: String?
    public let collectionType: String?
    public let overview: String?
    public let genres: [String]?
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
    public let userData: UserData?
    public let mediaSources: [JellyfinMediaSource]?
    public let people: [JellyfinPerson]?
    /// Kennungen bei Datenbanken wie IMDb und TMDB. Der Name der Datenbank ist der Schlüssel.
    public let providerIds: [String: String?]?

    public var title: String { name ?? "Ohne Titel" }

    public var kind: Kind {
        switch type ?? "" {
        case "Movie": .movie
        case "Series": .series
        case "Season": .season
        case "Episode": .episode
        case "Video", "MusicVideo", "Trailer", "Recording": .video
        case "CollectionFolder", "UserView", "Folder", "BoxSet": .collection
        default: .other
        }
    }

    public var isPlayable: Bool {
        switch kind {
        case .movie, .episode, .video: true
        default: false
        }
    }

    public var runtimeSeconds: Double? { runTimeTicks.map(Ticks.seconds) }
    public var resumeSeconds: Double { Ticks.seconds(userData?.playbackPositionTicks ?? 0) }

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

public struct JellyfinPerson: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let role: String?
    public let type: String?
    public let primaryImageTag: String?

    public var isActor: Bool { type == "Actor" || type == "GuestStar" }
}

public struct ItemsPage: Decodable, Sendable {
    public let items: [JellyfinItem]
    public let totalRecordCount: Int?
}

// MARK: - Medien

public struct JellyfinMediaSource: Decodable, Hashable, Sendable {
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
    public let mediaStreams: [JellyfinStream]?

    public var videoStream: JellyfinStream? { mediaStreams?.first { $0.type == "Video" } }
    public var audioStreams: [JellyfinStream] { mediaStreams?.filter { $0.type == "Audio" } ?? [] }
    public var subtitleStreams: [JellyfinStream] { mediaStreams?.filter { $0.type == "Subtitle" } ?? [] }
}

public struct JellyfinStream: Decodable, Hashable, Sendable {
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

extension JellyfinItem {
    /// Für Beispielinhalte: liest einen Titel aus dem JSON-Format des Servers.
    public init(demoJSON: String) throws {
        self = try JellyfinJSON.decoder().decode(JellyfinItem.self, from: Data(demoJSON.utf8))
    }
}
