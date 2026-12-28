import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein Eintrag bei AniList. Jede Staffel ist dort ein eigener Eintrag.
struct AnimeEntry: Decodable, Equatable, Sendable {
    struct Title: Decodable, Equatable, Sendable {
        var romaji: String?
        var english: String?
        var native: String?
    }

    struct Relations: Decodable, Equatable, Sendable {
        struct Edge: Decodable, Equatable, Sendable {
            struct Node: Decodable, Equatable, Sendable {
                let id: Int
                let type: String?
                let format: String?
            }

            let relationType: String?
            let node: Node
        }

        let edges: [Edge]
    }

    let id: Int
    let idMal: Int?
    let format: String?
    let episodes: Int?
    let title: Title
    let synonyms: [String]?
    let relations: Relations?

    var names: [String] { [title.romaji, title.english, title.native].compactMap { $0 } + (synonyms ?? []) }

    /// Fortsetzung als Serie. Filme und Specials zählen nicht als Staffel.
    var sequelID: Int? {
        relations?.edges.first {
            $0.relationType == "SEQUEL" && $0.node.type != "MANGA" && ["TV", "TV_SHORT", "ONA"].contains($0.node.format ?? "")
        }?.node.id
    }
}

private struct GraphQLResponse<Result: Decodable>: Decodable {
    let data: Result?
}

enum AnimeMatcher {
    static func normalized(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Nur eine genaue Übereinstimmung zählt. Lieber nichts eintragen als den falschen Anime.
    static func exactMatch(for title: String, isMovie: Bool, in entries: [AnimeEntry]) -> AnimeEntry? {
        let wanted = normalized(title)
        return entries.first { entry in
            (entry.format == "MOVIE") == isMovie && entry.names.contains { normalized($0) == wanted }
        }
    }

    /// Staffelnummer aus Titeln wie "… Season 2", "… 2nd Season", "… II" oder "… 3".
    static func seasonNumber(in title: String) -> Int? {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for (index, word) in words.enumerated() where word == "season" {
            if index + 1 < words.count, let number = Int(words[index + 1]) { return number }
            if index > 0, let number = Int(words[index - 1].prefix { $0.isNumber }) { return number }
        }
        guard words.count > 1, let last = words.last else { return nil }
        if let numeral = ["ii": 2, "iii": 3, "iv": 4, "v": 5][last] { return numeral }
        return Int(last).flatMap { (2 ... 20).contains($0) ? $0 : nil }
    }
}

extension TrackerClient {
    private static let entryFields = """
    id idMal format episodes title { romaji english native } synonyms
    relations { edges { relationType node { id type format } } }
    """

    /// Trägt eine gesehene Folge oder einen Film bei AniList oder MyAnimeList ein.
    /// - Returns: false, wenn sich der Titel nicht sicher zuordnen ließ oder schon weiter eingetragen ist.
    public func markWatched(_ item: TrackedItem, token: TrackerToken) async throws -> Bool {
        guard item.isAnime, let (entry, number) = try await findEntry(for: item) else { return false }
        return try await service == .aniList
            ? updateAniList(entry, episode: number, token: token)
            : updateMyAnimeList(entry, episode: number, token: token)
    }

    /// Sucht den Eintrag zur richtigen Staffel. Die Suche bei AniList geht ohne Anmeldung.
    private func findEntry(for item: TrackedItem) async throws -> (AnimeEntry, Int)? {
        var first: AnimeEntry?
        if let id = item.ids["anilist"].flatMap({ Int($0) }) {
            first = try await entry(id: id)
        }
        if first == nil {
            first = AnimeMatcher.exactMatch(
                for: item.title, isMovie: item.episode == nil, in: try await search(item.title)
            )
        }
        guard var entry = first else { return nil }
        guard let episode = item.episode else { return (entry, 1) }
        // Staffel 0 sind Extras, die gibt es dort nicht als Folge.
        guard episode.season > 0 else { return nil }

        if episode.season > 1 {
            var match: AnimeEntry?
            for _ in 0 ..< 12 {
                guard let next = entry.sequelID, let sequel = try await self.entry(id: next) else { break }
                entry = sequel
                if entry.names.contains(where: { AnimeMatcher.seasonNumber(in: $0) == episode.season }) {
                    match = entry
                    break
                }
            }
            guard let match else { return nil }
            entry = match
        }
        // Zweigeteilte Staffeln sind bei AniList zwei Einträge.
        var number = episode.number
        while let count = entry.episodes, number > count {
            guard let next = entry.sequelID, let sequel = try await self.entry(id: next) else { return nil }
            number -= count
            entry = sequel
        }
        return (entry, number)
    }

    private func search(_ title: String) async throws -> [AnimeEntry] {
        struct Result: Decodable {
            struct Page: Decodable { let media: [AnimeEntry] }
            let Page: Page
        }
        let result: Result? = try await graphQL(
            "query($t:String){ Page(perPage:10){ media(search:$t, type:ANIME){ \(Self.entryFields) } } }",
            ["t": .string(title)]
        )
        return result?.Page.media ?? []
    }

    private func entry(id: Int) async throws -> AnimeEntry? {
        struct Result: Decodable { let Media: AnimeEntry? }
        let result: Result? = try await graphQL(
            "query($id:Int){ Media(id:$id, type:ANIME){ \(Self.entryFields) } }", ["id": .int(id)]
        )
        return result?.Media
    }

    private func updateAniList(_ entry: AnimeEntry, episode: Int, token: TrackerToken) async throws -> Bool {
        struct Current: Decodable {
            struct Media: Decodable {
                struct Entry: Decodable {
                    let progress: Int?
                    let status: String?
                }

                let mediaListEntry: Entry?
            }

            let Media: Media?
        }
        struct Saved: Decodable {
            struct Entry: Decodable { let id: Int }
            let SaveMediaListEntry: Entry?
        }
        let current: Current? = try await graphQL(
            "query($id:Int){ Media(id:$id){ mediaListEntry { progress status } } }", ["id": .int(entry.id)], token: token
        )
        let known = current?.Media?.mediaListEntry
        // Beim zweiten Ansehen nie einen fertigen oder weiteren Stand überschreiben.
        guard known?.status != "COMPLETED", episode > (known?.progress ?? 0) else { return false }
        let saved: Saved? = try await graphQL(
            "mutation($id:Int,$p:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$id, progress:$p, status:$s){ id } }",
            [
                "id": .int(entry.id), "p": .int(episode),
                "s": .string(episode == entry.episodes ? "COMPLETED" : "CURRENT"),
            ],
            token: token
        )
        return saved?.SaveMediaListEntry != nil
    }

    private func graphQL<Result: Decodable>(
        _ query: String, _ variables: [String: JSONValue], token: TrackerToken? = nil
    ) async throws -> Result? {
        try await graphQLData(query, variables, token: token).flatMap { try decode(GraphQLResponse<Result>.self, $0).data }
    }

    /// Antwort von AniList, noch nicht gelesen. nil, wenn es den Titel nicht gibt.
    func graphQLData(_ query: String, _ variables: [String: JSONValue], token: TrackerToken? = nil) async throws -> Data? {
        var request = try jsonRequest("https://graphql.anilist.co", [
            "query": .string(query), "variables": .object(variables),
        ])
        if let token { request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization") }
        let (data, status) = try await send(request)
        switch status {
        case 200: return data
        case 404: return nil
        case 400 where token != nil, 401: throw TrackerError.signedOut
        case 429: throw TrackerError.busy
        default: throw TrackerError.http(status)
        }
    }

    private func updateMyAnimeList(_ entry: AnimeEntry, episode: Int, token: TrackerToken) async throws -> Bool {
        struct Current: Decodable {
            struct Status: Decodable {
                let status: String?
                let num_episodes_watched: Int?
            }

            let my_list_status: Status?
        }
        guard let id = entry.idMal else { return false }
        let address = "https://api.myanimelist.net/v2/anime/\(id)"

        var read = URLRequest(url: URL(string: address + "?fields=my_list_status")!)
        read.timeoutInterval = 20
        read.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        let (data, status) = try await send(read)
        guard status == 200 else { throw status == 401 ? TrackerError.signedOut : TrackerError.http(status) }
        let known = try decode(Current.self, data).my_list_status
        guard known?.status != "completed", episode > (known?.num_episodes_watched ?? 0) else { return false }

        var write = formRequest(address + "/my_list_status", [
            ("num_watched_episodes", String(episode)),
            ("status", episode == entry.episodes ? "completed" : "watching"),
        ])
        write.httpMethod = "PUT"
        write.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        let (_, written) = try await send(write)
        guard (200 ..< 300).contains(written) else {
            throw written == 401 ? TrackerError.signedOut : TrackerError.http(written)
        }
        return true
    }
}
