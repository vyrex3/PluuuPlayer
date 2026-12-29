import Foundation

/// Eine geplante oder laufende Aufnahme auf dem Server.
public struct RecordingTimer: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let channelId: String?
    public let channelName: String?
    public let programId: String?
    public let seriesTimerId: String?
    public let startDate: String?
    public let endDate: String?
    public let status: String?

    public var start: Date? { startDate.flatMap(LiveProgram.date) }
    public var end: Date? { endDate.flatMap(LiveProgram.date) }
    public var isRunning: Bool { status == "InProgress" }
    /// Läuft oder kommt noch. Abgebrochene und fertige bleiben beim Server eine Weile in der Liste.
    public var isOpen: Bool { status.map { ["New", "InProgress", "ConflictedOk", "ConflictedNotOk"].contains($0) } ?? true }
}

/// Was der Verwalter des Servers diesem Benutzer erlaubt.
public struct Permissions: Sendable {
    /// Aufnahmen planen und löschen.
    public let records: Bool
    /// Bei einer Watch Party mitmachen.
    public let parties: Bool
    /// Selbst eine Watch Party eröffnen.
    public let startsParties: Bool
}

/// Live-TV aufnehmen. Das erledigt der Server, auch wenn die App längst aus ist.
extension JellyfinClient {
    private struct TimerPage: Decodable { let items: [RecordingTimer]? }
    private struct GuideRange: Decodable { let endDate: String? }
    private struct Me: Decodable {
        struct Policy: Decodable {
            let enableLiveTvManagement: Bool?
            let syncPlayAccess: String?
        }

        let policy: Policy?
    }

    public func permissions() async throws -> Permissions {
        let me: Me = try await send("GET", "/Users/Me")
        let party = me.policy?.syncPlayAccess ?? "CreateAndJoinGroups"
        return Permissions(records: me.policy?.enableLiveTvManagement ?? true, parties: party != "None", startsParties: party == "CreateAndJoinGroups")
    }

    /// Bis wann der Server das Programm kennt. nil, wenn er es nicht sagt.
    public func guideEnd() async throws -> Date? {
        let range: GuideRange = try await send("GET", "/LiveTv/GuideInfo")
        return range.endDate.flatMap(LiveProgram.date)
    }

    /// Laufende und geplante Aufnahmen, die nächste zuerst.
    public func timers() async throws -> [RecordingTimer] {
        let page: TimerPage = try await send("GET", "/LiveTv/Timers")
        return (page.items ?? []).filter(\.isOpen).sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }

    /// Fertige Aufnahmen, die neueste zuerst.
    public func recordings(limit: Int = 200) async throws -> [JellyfinItem] {
        let page: ItemsPage = try await send("GET", "/LiveTv/Recordings", query: userQuery + [
            URLQueryItem(name: "isInProgress", value: "false"),
            URLQueryItem(name: "fields", value: "Overview"),
            URLQueryItem(name: "enableTotalRecordCount", value: "false"),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        return page.items
    }

    /// Nimmt eine Sendung auf, mit dem Vorlauf und Nachlauf, den der Server vorgibt.
    /// - Parameter wholeSeries: Auch alle weiteren Folgen.
    public func record(_ program: LiveProgram, wholeSeries: Bool = false) async throws {
        let timer = try await data("GET", "/LiveTv/Timers/Defaults", query: [URLQueryItem(name: "programId", value: program.id)])
        try await post(wholeSeries ? "/LiveTv/SeriesTimers" : "/LiveTv/Timers", json: timer)
    }

    /// Nimmt einen Sender für eine bestimmte Zeit auf. Für Sender, zu denen es kein Programm gibt.
    public func record(_ channel: JellyfinItem, from: Date, to: Date) async throws {
        let known = try await data("GET", "/LiveTv/Timers/Defaults")
        var timer = (try? JSONSerialization.jsonObject(with: known)) as? [String: Any] ?? [:]
        timer["ChannelId"] = channel.id
        timer["ChannelName"] = channel.title
        timer["Name"] = "\(channel.title) \(from.formatted(.dateTime.day().month().hour().minute()))"
        timer["StartDate"] = Moments.write(from)
        timer["EndDate"] = Moments.write(to)
        timer["PrePaddingSeconds"] = 0
        timer["PostPaddingSeconds"] = 0
        try await post("/LiveTv/Timers", json: JSONSerialization.data(withJSONObject: timer))
    }

    /// Beendet eine laufende Aufnahme oder streicht eine geplante. Was schon aufgenommen ist, bleibt.
    public func cancel(_ timer: RecordingTimer) async throws { try await sendWithoutResult("DELETE", "/LiveTv/Timers/\(timer.id)") }
    public func cancelSeries(_ seriesTimerId: String) async throws { try await sendWithoutResult("DELETE", "/LiveTv/SeriesTimers/\(seriesTimerId)") }

    /// Löscht eine fertige Aufnahme samt Datei auf dem Server.
    public func deleteRecording(_ itemId: String) async throws { try await sendWithoutResult("DELETE", "/LiveTv/Recordings/\(itemId)") }
}
