import Foundation

/// Sortiert Suchtreffer so, wie man sie beim Tippen erwartet.
public enum SearchRanking {
    /// Titel, die mit der Eingabe beginnen, kommen zuerst, danach Treffer am Anfang eines Wortes, dann der Rest.
    /// Derselbe Titel aus mehreren Mediatheken erscheint nur einmal.
    public static func ranked(_ items: [JellyfinItem], for term: String) -> [JellyfinItem] {
        var seen = Set<String>()
        let unique = items.filter {
            seen.insert("\($0.type ?? "")|\(TitleText.plain($0.title))|\($0.productionYear ?? 0)|\($0.seriesName ?? "")").inserted
        }
        let term = TitleText.plain(term)
        return unique.enumerated()
            .sorted { (rank($0.element, term), $0.offset) < (rank($1.element, term), $1.offset) }
            .map(\.element)
    }

    /// Titel, die sofort als Vorschlag passen: Die Eingabe steht am Anfang, an einem Wortanfang oder mittendrin.
    public static func matches(_ items: [JellyfinItem], for term: String, limit: Int) -> [JellyfinItem] {
        let words = TitleText.words(term)
        guard !words.isEmpty else { return [] }
        return Array(ranked(items.filter { fits($0, words) }, for: term).prefix(limit))
    }

    /// Alle Wörter kommen im Titel oder im Originaltitel vor, in beliebiger Reihenfolge.
    public static func fits(_ item: JellyfinItem, _ words: [String]) -> Bool {
        [item.name, item.originalTitle].compactMap { $0 }.map(TitleText.plain).contains { title in words.allSatisfy(title.contains) }
    }

    /// Der ähnlichste Titel bei einem Tippfehler, zum Beispiel „Neonregen" für „Neonrgen".
    public static func correction(for term: String, in items: [JellyfinItem]) -> String? {
        let term = Array(folded(term))
        guard term.count >= 4 else { return nil }
        let allowed = term.count >= 8 ? 2 : 1
        var best: (title: String, distance: Int)?
        for item in items {
            let title = Array(folded(item.title))
            // Beim Tippen fehlt oft noch das Ende, deshalb zählt nur der Anfang des Titels.
            for length in [term.count - 1, term.count, term.count + 1] where length <= title.count {
                let limit = min(allowed, (best?.distance ?? .max) - 1)
                if let found = distance(term, Array(title.prefix(length)), limit: limit) { best = (item.title, found) }
            }
            if best?.distance == 1 { break }
        }
        return best?.title
    }

    /// Zahl der Tippfehler zwischen zwei Wörtern, nil ab mehr als `limit`.
    private static func distance(_ left: [Character], _ right: [Character], limit: Int) -> Int? {
        guard limit >= 0 else { return nil }
        var row = Array(0 ... right.count)
        for (i, character) in left.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, other) in right.enumerated() {
                let cost = min(diagonal + (character == other ? 0 : 1), row[j] + 1, row[j + 1] + 1)
                diagonal = row[j + 1]
                row[j + 1] = cost
            }
            if (row.min() ?? 0) > limit { return nil }
        }
        return row[right.count] <= limit ? row[right.count] : nil
    }

    private static func rank(_ item: JellyfinItem, _ term: String) -> Int {
        let names = [item.title, item.originalTitle].compactMap { $0 }.map(TitleText.plain)
        if names.contains(where: { $0.hasPrefix(term) }) { return 0 }
        if names.contains(where: { (" " + $0).contains(" " + term) }) { return 1 }
        return names.contains { $0.contains(term) } ? 2 : 3
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
