import Foundation

/// Sortiert Suchtreffer so, wie man sie beim Tippen erwartet.
public enum SearchRanking {
    /// Titel, die mit der Eingabe beginnen, kommen zuerst, danach Treffer am Anfang eines Wortes, dann der Rest.
    /// Derselbe Titel aus mehreren Mediatheken erscheint nur einmal.
    public static func ranked(_ items: [JellyfinItem], for term: String) -> [JellyfinItem] {
        var seen = Set<String>()
        let unique = items.filter {
            seen.insert("\($0.type ?? "")|\(folded($0.title))|\($0.productionYear ?? 0)|\($0.seriesName ?? "")").inserted
        }
        let term = folded(term)
        return unique.enumerated()
            .sorted { (rank($0.element, term), $0.offset) < (rank($1.element, term), $1.offset) }
            .map(\.element)
    }

    private static func rank(_ item: JellyfinItem, _ term: String) -> Int {
        let title = folded(item.title)
        if title.hasPrefix(term) { return 0 }
        if title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(term) }) {
            return 1
        }
        return title.contains(term) ? 2 : 3
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
