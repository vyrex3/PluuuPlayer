import Foundation
import JellyfinKit
import Observation

/// Kennt alle Titel des Servers in Kurzform. Damit erscheinen Suchvorschläge schon beim ersten Buchstaben.
@MainActor
@Observable
final class TitleIndex {
    private(set) var items: [JellyfinItem] = []
    private(set) var genres: [String] = []
    @ObservationIgnored private var opened: String?

    /// Liest die gemerkte Liste und erneuert sie höchstens alle paar Stunden.
    func open(_ client: JellyfinClient) async {
        let key = client.cacheKey("titel-2"), genreKey = client.cacheKey("genres")
        guard opened != key else { return }
        opened = key
        items = await DiskCache.load(key) ?? []
        genres = await DiskCache.load(genreKey) ?? []
        guard items.isEmpty || DiskCache.age(key) > 4 * 3600 else { return }
        async let found = client.titleIndex()
        async let foundGenres = client.genres(types: ["Movie", "Series"])
        if let found = try? await found, opened == key {
            items = found
            DiskCache.save(found, key)
        }
        if let foundGenres = try? await foundGenres, opened == key {
            genres = foundGenres
            DiskCache.save(foundGenres, genreKey)
        }
        // Ohne Verbindung beim nächsten Öffnen noch einmal versuchen.
        if items.isEmpty { opened = nil }
    }

    func close() {
        opened = nil
        items = []
        genres = []
    }

    func matches(_ term: String, limit: Int = 30) async -> [JellyfinItem] {
        let items = items
        return await Task.detached(priority: .userInitiated) { SearchRanking.matches(items, for: term, limit: limit) }.value
    }

    func correction(for term: String) async -> String? {
        let items = items
        return await Task.detached(priority: .userInitiated) { SearchRanking.correction(for: term, in: items) }.value
    }
}
