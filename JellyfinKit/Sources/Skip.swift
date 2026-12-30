import Foundation

/// Teile eines Titels, die man meistens nicht sehen will.
public enum SkipKind: String, Codable, Sendable {
    case intro, recap, commercial, preview, outro

    public var label: String {
        switch self {
        case .intro: "Intro überspringen"
        case .recap: "Rückblick überspringen"
        case .commercial: "Werbung überspringen"
        case .preview: "Vorschau überspringen"
        case .outro: "Abspann überspringen"
        }
    }

    public var isAtEnd: Bool { self == .outro || self == .preview }
}

/// Anfang und Ende in Sekunden.
public struct SkipPart: Hashable, Sendable {
    public let kind: SkipKind
    public let start: Double
    public let end: Double

    public init(_ kind: SkipKind, _ start: Double, _ end: Double) {
        self.kind = kind
        self.start = start
        self.end = end
    }
}

/// Was der Player mit Intro und Abspann macht.
public enum SkipMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case button, automatic, off

    public var id: Self { self }
    public var title: String {
        switch self {
        case .button: "Knopf zeigen"
        case .automatic: "Automatisch überspringen"
        case .off: "Nichts"
        }
    }
}

/// Findet Intro, Rückblick und Abspann. Dieselbe Logik gibt es in Kotlin und C#.
public enum SkipParts {
    private static let names: [(kind: SkipKind, pattern: String)] = [
        (.recap, "recap|rückblick|rueckblick|was bisher geschah|previously( on)?.*"),
        (.preview, "preview|vorschau|next (episode|time).*|nächste folge"),
        (.intro, "(the )?intro(duction)?|opening( credits| theme| song)?|op ?[0-9]*|vorspann|titelsong|title sequence|main titles?"),
        (.outro, "outro|ending( credits| theme| song)?|ed ?[0-9]*|abspann|(end |closing )?credits|end titles?"),
    ]

    /// Der Teil, der gerade läuft. Kurz vor seinem Ende lohnt sich das Überspringen nicht mehr.
    public static func current(_ parts: [SkipPart], at position: Double) -> SkipPart? { parts.first { position >= $0.start && position < $0.end - 2 } }

    /// Kennt der Server die Teile nicht, verraten sie oft die Namen der Kapitel.
    public static func from(chapters: [Chapter], duration: Double) -> [SkipPart] {
        chapters.enumerated().compactMap { index, chapter in
            let title = chapter.title.trimmingCharacters(in: .whitespaces)
            guard let found = names.first(where: { title.range(of: "^(?:\($0.pattern))$", options: [.regularExpression, .caseInsensitive]) != nil }) else { return nil }
            return tidy(found.kind, chapter.start, index + 1 < chapters.count ? chapters[index + 1].start : duration)
        }
    }

    private static func tidy(_ kind: SkipKind, _ start: Double, _ end: Double) -> SkipPart? {
        start >= 0 && (5 ... 900).contains(end - start) ? SkipPart(kind, start, end) : nil
    }

    /// Antwort des Servers oder eines seiner Plugins.
    static func read(_ json: RawJSON) -> [SkipPart] {
        let found: [SkipPart]
        if json["Items"].exists {
            found = json["Items"].list.compactMap { item in
                guard let kind = item["Type"].text.flatMap({ SkipKind(rawValue: $0.lowercased()) }), let start = item["StartTicks"].seconds, let end = item["EndTicks"].seconds else { return nil }
                return tidy(kind, start, end)
            }
        } else {
            // Älteres Plugin „Intro Skipper“
            let kinds: [(String, SkipKind)] = [("Introduction", .intro), ("Recap", .recap), ("Commercial", .commercial), ("Preview", .preview), ("Credits", .outro)]
            found = kinds.compactMap { name, kind in
                let part = json[name]
                guard let start = part["Start"].number ?? part["IntroStart"].number, let end = part["End"].number ?? part["IntroEnd"].number else { return nil }
                return tidy(kind, start, end)
            }
        }
        return found.sorted { $0.start < $1.start }
    }
}

extension JellyfinClient {
    /// Intro und Abspann, wie der Server sie kennt. Ab Jellyfin 10.10 mit einem passenden Plugin, davor nur mit „Intro Skipper“. Leer, wenn er nichts weiß.
    public func skipParts(of item: JellyfinItem) async -> [SkipPart] {
        for path in ["/MediaSegments/\(item.id)"] + (item.kind == .episode ? ["/Episode/\(item.id)/IntroSkipperSegments"] : []) {
            guard let answer = try? await data("GET", path), let json = RawJSON(text: String(decoding: answer, as: UTF8.self)) else { continue }
            let found = SkipParts.read(json)
            if !found.isEmpty { return found }
        }
        return []
    }

    /// Auf die Liste der Favoriten in Jellyfin, oder wieder herunter.
    public func setFavorite(_ isFavorite: Bool, itemId: String) async throws {
        try await sendWithoutResult(isFavorite ? "POST" : "DELETE", "/UserFavoriteItems/\(itemId)", query: userQuery)
    }

    /// Kopf einer Nachricht zwischen zwei Pluuu Playern. Eigene Befehle lässt der Server nicht durch, eine Nachricht schon.
    public static let pluuuOrder = "pluuu-befehl"

    /// Bittet ein anderes Gerät um eine andere Tonausgabe.
    public func setAudioLayout(_ layout: AudioLayout, on device: RemoteDevice) async throws {
        try await command(device, "DisplayMessage", ["Header": Self.pluuuOrder, "Text": "ton=\(layout.rawValue)", "TimeoutMs": "1000"])
    }
}
