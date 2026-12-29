import Foundation

/// So nennt der Server ein Kapitel.
public struct JellyfinChapter: Codable, Hashable, Sendable {
    public let startPositionTicks: Int64?
    public let name: String?
    public let imageTag: String?
}

public struct Chapter: Hashable, Sendable {
    /// Anfang in Sekunden.
    public let start: Double
    public let title: String
    /// Vorschaubild, falls der Server eines hat.
    public let image: URL?

    public init(start: Double, title: String, image: URL? = nil) {
        self.start = start
        self.title = title
        self.image = image
    }
}

/// Räumt Kapitel auf. Dieselbe Logik gibt es in C# und Kotlin.
public enum Chapters {
    /// Kapitel, denen jemand nur eine Nummer oder ihre Uhrzeit gegeben hat.
    private static let nameless = "^\\s*((chapter|kapitel|chapitre|cap[ií]tulo|capitolo|scene|szene)?\\s*#?\\s*[0-9]{0,3}|[0-9]{1,2}:[0-9]{2}(:[0-9]{2})?([.,][0-9]+)?)\\s*$"

    /// Leer, wenn es nichts zum Auswählen gibt. Ein einzelnes Kapitel ist nur der ganze Film.
    public static func tidy(_ found: [(start: Double, name: String?, image: URL?)], duration: Double) -> [Chapter] {
        var chapters: [Chapter] = []
        for entry in found.filter({ $0.start >= 0 && (duration <= 0 || $0.start < duration - 1) }).sorted(by: { $0.start < $1.start }) {
            if let last = chapters.last, entry.start - last.start < 1 { continue }
            let name = entry.name ?? ""
            let isNameless = name.range(of: nameless, options: [.regularExpression, .caseInsensitive]) != nil
            chapters.append(Chapter(start: entry.start, title: isNameless ? "Kapitel \(chapters.count + 1)" : name.trimmingCharacters(in: .whitespaces), image: entry.image))
        }
        return chapters.count < 2 ? [] : chapters
    }

    /// Gibt es keine Kapitel, helfen feste Schritte beim Springen.
    public static func sections(duration: Double) -> [Chapter] {
        guard duration >= 600 else { return [] }
        let step: Double = duration <= 45 * 60 ? 300 : 600
        return (0 ..< Int(((duration - 60) / step).rounded(.up))).map { Chapter(start: Double($0) * step, title: "Abschnitt \($0 + 1)") }
    }

    /// Nummer des Kapitels an dieser Stelle, -1 vor dem ersten.
    public static func current(_ chapters: [Chapter], at position: Double) -> Int { chapters.lastIndex { $0.start <= position + 0.5 } ?? -1 }

    /// Anfang des nächsten oder vorigen Kapitels. Zurück geht es erst an den Anfang des laufenden, wie bei einer DVD.
    public static func step(_ chapters: [Chapter], from position: Double, direction: Int) -> Double? {
        guard !chapters.isEmpty else { return nil }
        let number = current(chapters, at: position)
        if direction > 0 { return chapters.indices.contains(number + 1) ? chapters[number + 1].start : nil }
        guard number >= 0 else { return 0 }
        if position - chapters[number].start > 4 { return chapters[number].start }
        return number > 0 ? chapters[number - 1].start : 0
    }
}

extension JellyfinClient {
    /// Kapitel, wie der Server sie kennt, mit Vorschaubildern.
    public func chapters(of item: JellyfinItem, duration: Double, width: Int = 320) -> [Chapter] {
        Chapters.tidy((item.chapters ?? []).enumerated().map { number, chapter in
            (Ticks.seconds(chapter.startPositionTicks ?? 0), chapter.name, chapter.imageTag.map { imageURL(itemId: item.id, type: "Chapter/\(number)", tag: $0, width: width) })
        }, duration: duration)
    }

    /// Bestätigt eine Anmeldung per Quick Connect mit dem Konto dieser App, zum Beispiel für Seerr.
    public func approveQuickConnect(_ code: String) async throws {
        try await sendWithoutResult("POST", "/QuickConnect/Authorize", query: [URLQueryItem(name: "code", value: code)] + userQuery)
    }
}
