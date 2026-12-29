import Foundation

/// Ein Feld in der Programmübersicht. Anfang und Breite sind Anteile des gezeigten Zeitraums, von 0 bis 1.
public struct GuideCell: Hashable, Sendable {
    /// nil: Für diese Zeit gibt es keine Angaben.
    public let program: LiveProgram?
    public let start: Double
    public let width: Double

    public init(program: LiveProgram?, start: Double, width: Double) {
        self.program = program
        self.start = start
        self.width = width
    }
}

/// Rechnet aus Sendungen die Felder der Programmübersicht aus.
public enum Guide {
    /// Felder eines Senders, lückenlos vom Anfang bis zum Ende des Zeitraums.
    public static func cells(_ programs: [LiveProgram], from: Date, span: TimeInterval) -> [GuideCell] {
        func at(_ time: Date) -> Double { min(max(time.timeIntervalSince(from) / span, 0), 1) }
        var cells: [GuideCell] = []
        var end = 0.0
        for (first, last, program) in sorted(programs) {
            // Manche Programmlisten überschneiden sich. Dann gilt die frühere Sendung bis zu ihrem Ende.
            var start = max(at(first), end)
            let stop = at(last)
            if stop - start < 0.002 { continue }
            // Eine Lücke von wenigen Sekunden ist keine.
            if start - end > 0.01 { cells.append(GuideCell(program: nil, start: end, width: start - end)) } else { start = end }
            cells.append(GuideCell(program: program, start: start, width: stop - start))
            end = stop
        }
        if 1 - end > 0.01 { cells.append(GuideCell(program: nil, start: end, width: 1 - end)) }
        return cells
    }

    /// Was zu einem Zeitpunkt läuft.
    public static func current(_ programs: [LiveProgram], at now: Date) -> LiveProgram? {
        sorted(programs).first { $0.start <= now && $0.end > now }?.program
    }

    /// Was danach kommt, das Nächste zuerst.
    public static func upcoming(_ programs: [LiveProgram], after now: Date, count: Int) -> [LiveProgram] {
        sorted(programs).filter { $0.start > now }.prefix(count).map(\.program)
    }

    /// Alte und neue Sendungen zusammen. Nennt der Server eine Sendung noch einmal, gilt die neue Angabe.
    public static func merged(_ known: [LiveProgram], _ fresh: [LiveProgram]) -> [LiveProgram] {
        var all: [String: LiveProgram] = [:]
        for program in known + fresh { all[program.id] = program }
        return sorted(Array(all.values)).map(\.program)
    }

    private static func sorted(_ programs: [LiveProgram]) -> [(start: Date, end: Date, program: LiveProgram)] {
        programs.compactMap { program in
            guard let start = program.start, let end = program.end, end > start else { return nil }
            return (start, end, program)
        }.sorted { $0.start < $1.start }
    }

    /// Volle oder halbe Stunde davor. Dort beginnt die Übersicht.
    public static func halfHour(_ time: Date) -> Date {
        Date(timeIntervalSince1970: (time.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
    }

    /// 20:15 Uhr heute. Spät in der Nacht, wenn der Hauptfilm vorbei ist, der von morgen.
    public static func evening(_ now: Date, calendar: Calendar = .current) -> Date {
        guard let today = calendar.date(bySettingHour: 20, minute: 15, second: 0, of: now) else { return now }
        guard now.timeIntervalSince(today) > 7200 else { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }

    /// Die Nacht gehört noch zum Abend davor: 5 Uhr am nächsten Morgen, auch wenn in dieser Nacht die Uhr umgestellt wird.
    public static func dayEnd(_ day: Date, calendar: Calendar = .current) -> Date {
        let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? day.addingTimeInterval(86400)
        return calendar.date(bySettingHour: 5, minute: 0, second: 0, of: next) ?? next
    }

    /// Sender, deren Name, Nummer oder laufende Sendung zur Suche passt.
    public static func matches(_ channel: JellyfinItem, current: LiveProgram?, term: String) -> Bool {
        let wanted = plain(term.trimmingCharacters(in: .whitespacesAndNewlines))
        if wanted.isEmpty || plain(channel.title).contains(wanted) || channel.channelNumber == wanted { return true }
        return current.map { plain($0.title).contains(wanted) } ?? false
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
    }
}

extension JellyfinClient {
    /// So viele Sender holt eine Anfrage.
    public static let channelPage = 200

    /// Sender seitenweise und ohne laufende Sendung. Die sucht der Server für jeden Sender einzeln heraus, und bei tausenden Sendern
    /// dauert das länger, als irgendjemand wartet. Das Programm kommt deshalb getrennt, nur für die Sender, die zu sehen sind.
    public func channels(startIndex: Int, limit: Int = channelPage) async throws -> ItemsPage {
        try await send("GET", "/LiveTv/Channels", query: userQuery + [
            URLQueryItem(name: "addCurrentProgram", value: "false"),
            URLQueryItem(name: "enableImageTypes", value: "Primary"),
            URLQueryItem(name: "imageTypeLimit", value: "1"),
            URLQueryItem(name: "startIndex", value: String(startIndex)),
            URLQueryItem(name: "limit", value: String(limit)),
        ], timeout: 60)
    }

    private struct ProgramPage: Decodable { let items: [LiveProgram]? }

    /// So viele Sendungen holt eine Anfrage. Zwei Wochen mit lauter halben Stunden sind 672.
    static let programPage = 600

    /// Was auf einem Sender läuft und danach kommt, mit Beschreibung.
    /// - Parameter limit: nil holt alles, was der Server kennt, notfalls in mehreren Teilen.
    public func programs(on channelId: String, from now: Date = .now, limit: Int? = nil) async throws -> [LiveProgram] {
        var all: [LiveProgram] = [], ids: Set<String> = []
        while all.count < 10 * Self.programPage {
            let page: ProgramPage = try await send("GET", "/LiveTv/Programs", query: userQuery + [
                URLQueryItem(name: "channelIds", value: channelId),
                URLQueryItem(name: "minEndDate", value: Self.moment(now)),
                URLQueryItem(name: "sortBy", value: "StartDate"),
                URLQueryItem(name: "enableTotalRecordCount", value: "false"),
                URLQueryItem(name: "fields", value: "Overview"),
                URLQueryItem(name: "limit", value: String(limit ?? Self.programPage)),
            ] + (all.isEmpty ? [] : [URLQueryItem(name: "startIndex", value: String(all.count))]))
            let items = page.items ?? [], fresh = items.filter { ids.insert($0.id).inserted }
            all += fresh
            // Mancher Server kennt keine Seiten und schickt immer dasselbe.
            if limit != nil || fresh.isEmpty || items.count < Self.programPage { break }
        }
        return all
    }

    /// Programm mehrerer Sender in einem Zeitraum. Höchstens vierzig Sender je Anfrage, denn die Kennungen stehen in der Adresse.
    public func programs(on channelIds: [String], from: Date, to: Date) async throws -> [LiveProgram] {
        let page: ProgramPage = try await send("GET", "/LiveTv/Programs", query: userQuery + [
            URLQueryItem(name: "channelIds", value: channelIds.joined(separator: ",")),
            URLQueryItem(name: "minEndDate", value: Self.moment(from)),
            URLQueryItem(name: "maxStartDate", value: Self.moment(to)),
            URLQueryItem(name: "sortBy", value: "StartDate"),
            URLQueryItem(name: "enableTotalRecordCount", value: "false"),
            URLQueryItem(name: "enableImageTypes", value: "Primary"),
            URLQueryItem(name: "enableImageTypes", value: "Thumb"),
            URLQueryItem(name: "imageTypeLimit", value: "1"),
            URLQueryItem(name: "enableUserData", value: "false"),
        ], timeout: 60)
        return page.items ?? []
    }

    /// Gibt einen geöffneten Sender wieder frei. Ohne das bleibt er auf dem Server belegt, und viele Anbieter erlauben nur einen zur selben Zeit.
    public func closeLiveStream(_ id: String) async throws {
        try await sendWithoutResult("POST", "/LiveStreams/Close", query: [URLQueryItem(name: "liveStreamId", value: id)])
    }

    static func moment(_ time: Date) -> String { time.formatted(.iso8601) }
}
