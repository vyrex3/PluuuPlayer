import Foundation

/// Ein angefangener Titel und die Stelle, die sich ein Dienst gemerkt hat.
public struct PausedTitle: Sendable, Equatable {
    /// Film oder Serie.
    public let item: DiscoverItem
    /// Staffel und Folge, nur bei Serien.
    public let season: Int?
    public let number: Int?
    /// In Prozent. Eine Zeit in Sekunden kennen die Dienste nicht.
    public let progress: Double
    public let at: Date

    /// Stelle in Sekunden bei einer Laufzeit. Ganz am Anfang oder am Ende lohnt sich das Weiterschauen nicht.
    public static func seconds(_ progress: Double, of runtime: Double?) -> Double? {
        guard let runtime, runtime > 0, (0.5 ... 97).contains(progress) else { return nil }
        return runtime * progress / 100
    }
}

/// Weiterschauen: die gemerkten Stellen bei Trakt, Simkl und WeTrakr.
extension TrackerClient {
    public static func keepsPosition(_ service: TrackerService) -> Bool { [.trakt, .simkl, .weTrakr].contains(service) }

    /// Angefangene Filme und Folgen, der zuletzt geschaute zuerst.
    public func paused(token: TrackerToken, limit: Int = 30) async throws -> [PausedTitle] {
        let found: [PausedTitle?]
        switch service {
        case .trakt:
            found = try await nodes("https://api.trakt.tv/sync/playback?extended=full,images&page=1&limit=\(limit)", token).map(Self.pausedTrakt)
        case .simkl:
            let address = "https://api.simkl.com/sync/playback?" + Self.form([
                ("limit", "\(limit)"), ("client_id", clientID), ("app-name", "pluuu-player"), ("app-version", appVersion),
            ])
            found = try await nodes(address, token).map(Self.pausedSimkl)
        case .weTrakr:
            let base = "https://api.wetrakr.com/sync/tracking/playing/"
            async let movies = weTrakrList(base + "movies?limit=\(limit)&extended=movie_level_1", token)
            async let episodes = weTrakrList(base + "episodes?limit=\(limit)&extended=show_level_1", token)
            found = try await movies + episodes
        default:
            return []
        }
        return Array(found.compactMap { $0 }.sorted { $0.at > $1.at }.prefix(limit))
    }

    private func weTrakrList(_ address: String, _ token: TrackerToken) async throws -> [PausedTitle?] {
        try await nodes(address, token).map(Self.pausedWeTrakr)
    }

    static func pausedTrakt(_ entry: JSONNode) -> PausedTitle? {
        guard let item = trakt(entry) else { return nil }
        return paused(item, entry["episode"], "season", "number", entry["progress"], entry["paused_at"])
    }

    static func pausedSimkl(_ entry: JSONNode) -> PausedTitle? {
        let name = ["movie", "anime"].first { entry[$0].isObject } ?? "show"
        guard let item = simkl(entry[name], name == "movie" ? .movie : name == "anime" ? .anime : .show) else { return nil }
        let episode = entry["episode"]
        // Simkl zählt Anime ohne Staffeln. Jellyfin zählt wie TVDB, und diese Nummern nennt Simkl daneben.
        let prefix = episode["tvdb_number"].int == nil ? "" : "tvdb_"
        return paused(item, episode, prefix + "season", prefix + "number", entry["progress"], entry["paused_at"])
    }

    static func pausedWeTrakr(_ entry: JSONNode) -> PausedTitle? {
        let (progress, time) = (entry["playback"]["progress_percent"], entry["playback"]["tracked_at"])
        if entry["show"].isObject {
            // Bei Folgen steht die Serie nur mit Titel und Kennungen dabei, ohne zu sagen, dass es eine ist.
            guard let series = weTrakr(entry["show"].adding(["type": "show"])) else { return nil }
            return paused(series, entry, "season_number", "number", progress, time)
        }
        guard let film = weTrakr(entry), film.isMovie else { return nil }
        return paused(film, entry, "", "", progress, time)
    }

    private static func paused(
        _ item: DiscoverItem, _ episode: JSONNode, _ season: String, _ number: String, _ progress: JSONNode, _ time: JSONNode
    ) -> PausedTitle? {
        guard let percent = progress.number, let at = time.date else { return nil }
        if item.isMovie { return PausedTitle(item: item, season: nil, number: nil, progress: percent, at: at) }
        guard let count = episode[number].int else { return nil }
        return PausedTitle(item: item, season: episode[season].int ?? 1, number: count, progress: percent, at: at)
    }
}
