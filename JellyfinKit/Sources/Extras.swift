import Foundation

/// Vorschaubilder zum Spulen: Der Server legt viele kleine Bilder als Kacheln in große Bilder.
public struct TrickplayInfo: Codable, Hashable, Sendable {
    public struct Place: Hashable, Sendable {
        public let sheet, column, row: Int

        public init(_ sheet: Int, _ column: Int, _ row: Int) { (self.sheet, self.column, self.row) = (sheet, column, row) }
    }

    public var width: Int
    public var height: Int
    public var tileWidth: Int
    public var tileHeight: Int
    public var thumbnailCount: Int
    /// Abstand zweier Bilder in Millisekunden.
    public var interval: Int

    public init(width: Int, height: Int, tileWidth: Int, tileHeight: Int, thumbnailCount: Int, interval: Int) {
        (self.width, self.height, self.tileWidth, self.tileHeight) = (width, height, tileWidth, tileHeight)
        (self.thumbnailCount, self.interval) = (thumbnailCount, interval)
    }

    /// In welchem großen Bild die Vorschau zu dieser Stelle liegt, und in welcher Spalte und Zeile. nil: Es gibt keine.
    public func place(at seconds: Double) -> Place? {
        guard interval > 0, tileWidth > 0, tileHeight > 0, width > 0, height > 0, thumbnailCount > 0, seconds >= 0 else { return nil }
        let number = Int(min(seconds * 1000 / Double(interval), Double(thumbnailCount - 1)))
        let each = tileWidth * tileHeight
        return Place(number / each, number % each % tileWidth, number % each / tileWidth)
    }

    /// Die passende Größe: scharf genug für eine kleine Vorschau, aber nicht unnötig groß.
    public static func best(_ all: [String: [String: TrickplayInfo]]?, sourceId: String?) -> TrickplayInfo? {
        guard let all else { return nil }
        // Der Server schreibt Kennungen mal mit und mal ohne Striche.
        func plain(_ id: String?) -> String { (id ?? "").replacingOccurrences(of: "-", with: "").lowercased() }
        // Gehören die Bilder zu einer anderen Fassung, passen die Stellen vielleicht nicht. Bei nur einer ist es dieselbe.
        let sizes = all.first { plain($0.key) == plain(sourceId) }?.value ?? (all.count == 1 ? all.values.first : nil)
        func rank(_ info: TrickplayInfo) -> Int { info.width < 300 ? 10_000 - info.width : info.width }
        return sizes?.values.filter { $0.place(at: 0) != nil }.min { rank($0) < rank($1) }
    }
}

/// Reihenfolge beim zufälligen Abspielen. Steht der laufende Titel nicht darin, gilt sie nicht mehr.
public struct Mix: Sendable {
    public let items: [JellyfinItem]

    public init(_ items: [JellyfinItem]) { self.items = items }

    public func contains(_ id: String?) -> Bool { items.contains { $0.id == id } }

    public func item(after id: String) -> JellyfinItem? {
        guard let index = items.firstIndex(where: { $0.id == id }), index + 1 < items.count else { return nil }
        return items[index + 1]
    }
}

/// Fragt nach einigen Folgen von selbst, ob noch jemand zuschaut. Nach `limit` Folgen hintereinander, bei 0 nie.
public struct StillThere: Sendable {
    public var limit: Int
    private var alone = 0

    public init(limit: Int) { self.limit = limit }

    /// Jemand hat etwas bedient.
    public mutating func seen() { alone = 0 }

    /// Die nächste Folge soll von selbst starten. true: vorher fragen.
    public mutating func asksBeforeNext() -> Bool {
        guard limit > 0 else { return false }
        if alone + 1 >= limit { return true }
        alone += 1
        return false
    }
}

/// Hält den Film nach einer Weile an, oder am Ende des Titels, wenn `until` nil ist.
public struct SleepTimer: Hashable, Sendable {
    public static let minutes = [15, 30, 45, 60, 90, 120]
    public let until: Date?

    public init(until: Date?) { self.until = until }

    public static func after(_ minutes: Int, now: Date) -> SleepTimer { SleepTimer(until: now.addingTimeInterval(Double(minutes) * 60)) }

    public func isOver(_ now: Date) -> Bool { until.map { now >= $0 } ?? false }

    public func title(_ now: Date) -> String {
        guard let until else { return "Am Ende des Titels" }
        return "Noch \(max(Int((until.timeIntervalSince(now) / 60).rounded(.up)), 1)) Min."
    }
}

public struct RemoteTrailer: Codable, Hashable, Sendable {
    public let url: String?
    public let name: String?
}

/// Ein Untertitel, den der Server im Internet gefunden hat.
public struct RemoteSubtitle: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let providerName: String?
    public let format: String?
    public let downloadCount: Int?
    public let isHashMatch: Bool?
    public let forced: Bool?
    public let hearingImpaired: Bool?
    public let aiTranslated: Bool?
    public let machineTranslated: Bool?

    public var details: String {
        [
            isHashMatch == true ? "passt genau zu dieser Datei" : nil, providerName, format?.uppercased(), downloadCount.flatMap { $0 > 0 ? "\($0) Mal geladen" : nil },
            forced == true ? "Erzwungen" : nil, hearingImpaired == true ? "Für Hörgeschädigte" : nil,
            aiTranslated == true || machineTranslated == true ? "maschinell übersetzt" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

extension JellyfinClient {
    /// Eines der großen Bilder mit Vorschaubildern.
    public func trickplaySheet(itemId: String, width: Int, sheet: Int, sourceId: String?) async throws -> Data {
        try await data("GET", "/Videos/\(itemId)/Trickplay/\(width)/\(sheet).jpg", query: [URLQueryItem(name: "mediaSourceId", value: sourceId)])
    }

    /// Trailer und Extras, die als Datei auf dem Server liegen. Fehlt etwas, bleibt es einfach weg.
    public func bonus(of itemId: String) async -> [JellyfinItem] {
        func find(_ path: String) async -> [JellyfinItem] { (try? await send("GET", "/Items/\(itemId)/\(path)", query: userQuery)) ?? [] }
        async let trailers = find("LocalTrailers")
        async let extras = find("SpecialFeatures")
        var known: Set<String> = []
        return (await trailers + extras).filter { known.insert($0.id).inserted }
    }

    /// Titel in zufälliger Reihenfolge. `parentId`: Serie oder Mediathek, nil: der ganze Server.
    public func shuffled(in parentId: String?, types: [String], limit: Int = 100) async throws -> [JellyfinItem] {
        var query = userQuery + types.map { URLQueryItem(name: "includeItemTypes", value: $0) }
        if let parentId { query.append(URLQueryItem(name: "parentId", value: parentId)) }
        let page: ItemsPage = try await send("GET", "/Items", query: query + [
            URLQueryItem(name: "recursive", value: "true"),
            URLQueryItem(name: "sortBy", value: "Random"),
            URLQueryItem(name: "isMissing", value: "false"),
            URLQueryItem(name: "excludeLocationTypes", value: "Virtual"),
            URLQueryItem(name: "enableTotalRecordCount", value: "false"),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        return page.items.filter(\.isPlayable)
    }

    /// Sucht Untertitel im Internet. Der Server braucht dafür ein Plugin wie „Open Subtitles“, und der Benutzer das Recht dazu.
    /// - Parameter language: drei Buchstaben, zum Beispiel „ger“.
    public func searchSubtitles(for itemId: String, language: String) async throws -> [RemoteSubtitle] {
        try await send("GET", "/Items/\(itemId)/RemoteSearch/Subtitles/\(language)", timeout: 60)
    }

    /// Der Server lädt den Untertitel und legt ihn neben den Film.
    public func addSubtitle(_ subtitleId: String, to itemId: String) async throws {
        // Die Kennung kommt vom Plugin und kann alles enthalten, auch Leerzeichen und Schrägstriche.
        let id = subtitleId.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? subtitleId
        try await sendWithoutResult("POST", "/Items/\(itemId)/RemoteSearch/Subtitles/\(id)")
    }
}
