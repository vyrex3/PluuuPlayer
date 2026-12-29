import Foundation

/// Eine Watch Party. Auf dem Server ist das eine Gruppe von „SyncPlay", der Code steht in ihrem Namen.
public struct PartyGroup: Decodable, Hashable, Sendable {
    public var groupId: String
    public var groupName: String?
    public var participants: [String]?

    public init(groupId: String, groupName: String? = nil, participants: [String]? = nil) {
        self.groupId = groupId
        self.groupName = groupName
        self.participants = participants
    }
}

/// Kurzer Code, mit dem Freunde beitreten.
public enum PartyCode {
    // Ohne Zeichen, die sich leicht verwechseln lassen, wie 0 und O oder 1 und I.
    private static let letters = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
    private static let prefix = "Pluuu "
    public static let length = 5

    public static func new() -> String { String((0 ..< length).map { _ in letters.randomElement() ?? "A" }) }

    /// Eingabe ohne Leerzeichen und Striche, in Großbuchstaben.
    public static func clean(_ input: String) -> String {
        String(input.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.map { character -> Character in
            switch character {
            case "O", "0": "Q"
            case "I", "1": "L"
            default: character
            }
        })
    }

    public static func groupName(_ code: String) -> String { prefix + code }

    public static func of(_ group: PartyGroup) -> String? {
        guard let name = group.groupName, name.hasPrefix(prefix), name.count == prefix.count + length else { return nil }
        return String(name.dropFirst(prefix.count))
    }

    public static func find(_ code: String, in groups: [PartyGroup]) -> PartyGroup? {
        groups.first { group in of(group).map { clean($0) == clean(code) } ?? false }
    }
}

/// Kennungen kommen mal mit, mal ohne Striche.
public func plainID(_ id: String?) -> String { (id ?? "").replacingOccurrences(of: "-", with: "").lowercased() }

/// Befehl an alle: zu diesem Zeitpunkt an dieser Stelle weiterspielen, anhalten oder springen.
public struct PartyCommand: Equatable, Sendable {
    public enum Action: String, Sendable { case unpause = "Unpause", pause = "Pause", seek = "Seek", stop = "Stop" }

    public let action: Action
    public let playlistItemId: String
    public let at: Date
    public let seconds: Double
    public let emittedAt: Date

    public static func read(_ data: RawJSON) -> PartyCommand? {
        guard let action = data["Command"].text.flatMap(Action.init), let at = data["When"].time else { return nil }
        return PartyCommand(action: action, playlistItemId: plainID(data["PlaylistItemId"].text), at: at, seconds: data["PositionTicks"].seconds ?? 0, emittedAt: data["EmittedAt"].time ?? at)
    }
}

/// Was die Gruppe schaut.
public struct PartyQueue: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let itemId: String
        public let playlistItemId: String
    }

    public let reason: String
    public let lastUpdate: Date?
    public let playlist: [Entry]
    public var index: Int
    public let startSeconds: Double
    public let isPlaying: Bool

    public var current: Entry? { playlist.indices.contains(index) ? playlist[index] : nil }
}

/// Neuigkeiten aus der Gruppe.
public enum PartyNews: Equatable, Sendable {
    case joined(PartyGroup)
    case left
    case gone(String, endsParty: Bool)
    case userJoined(String)
    case userLeft(String)
    case stateChanged(String, reason: String)
    case queueChanged(PartyQueue)

    public static func read(_ message: RawJSON) -> PartyNews? {
        let data = message["Data"]
        switch message["Type"].text ?? "" {
        case "GroupJoined":
            return .joined(PartyGroup(groupId: plainID(data["GroupId"].text ?? message["GroupId"].text), groupName: data["GroupName"].text, participants: data["Participants"].exists ? data["Participants"].texts : nil))
        case "GroupLeft", "NotInGroup": return .left
        case "GroupDoesNotExist": return .gone("Diese Watch Party gibt es nicht mehr.", endsParty: true)
        case "LibraryAccessDenied": return .gone("Dein Benutzer darf diesen Titel auf dem Server nicht sehen.", endsParty: false)
        case "CreateGroupDenied", "JoinGroupDenied": return .gone("Dein Benutzer darf auf diesem Server keine Watch Party machen. Der Verwalter kann es freischalten.", endsParty: true)
        case "UserJoined": return .userJoined(data.text ?? "Jemand")
        case "UserLeft": return .userLeft(data.text ?? "Jemand")
        case "StateUpdate": return .stateChanged(data["State"].text ?? "", reason: data["Reason"].text ?? "")
        case "PlayQueue":
            return .queueChanged(PartyQueue(
                reason: data["Reason"].text ?? "", lastUpdate: data["LastUpdate"].time,
                playlist: data["Playlist"].list.map { PartyQueue.Entry(itemId: plainID($0["ItemId"].text), playlistItemId: plainID($0["PlaylistItemId"].text)) },
                index: data["PlayingItemIndex"].int ?? -1, startSeconds: data["StartPositionTicks"].seconds ?? 0, isPlaying: data["IsPlaying"].bool == true
            ))
        default: return nil
        }
    }
}

/// Gleicht die eigene Uhr mit der des Servers ab, so wie es Uhren im Internet tun. Von den letzten Messungen gilt die mit dem kürzesten Weg, denn die ist am genauesten.
public struct PartyClock: Sendable {
    private var measured: [(offset: TimeInterval, way: TimeInterval)] = []

    public init() {}

    /// - Parameters:
    ///   - sent: Eigene Uhr beim Fragen.
    ///   - received: Eigene Uhr beim Eintreffen der Antwort.
    public mutating func add(sent: Date, serverReceived: Date, serverSent: Date, received: Date) {
        let offset = (serverReceived.timeIntervalSince(sent) + serverSent.timeIntervalSince(received)) / 2
        measured.append((offset, received.timeIntervalSince(sent) - serverSent.timeIntervalSince(serverReceived)))
        if measured.count > 8 { measured.removeFirst() }
    }

    public var isSet: Bool { !measured.isEmpty }
    /// So weit geht die Uhr des Servers vor.
    public var offset: TimeInterval { measured.min { $0.way < $1.way }?.offset ?? 0 }
    /// Einfacher Weg zum Server.
    public var ping: TimeInterval { (measured.map(\.way).min() ?? 0) / 2 }

    public func toServer(_ local: Date) -> Date { local.addingTimeInterval(offset) }
    public func toLocal(_ server: Date) -> Date { server.addingTimeInterval(-offset) }
}

/// Was zu tun ist, damit alle dieselbe Stelle sehen.
public enum PartyStep: Equatable, Sendable {
    case stay
    /// Unmerklich schneller oder langsamer laufen, bis es wieder passt.
    case pace(Double)
    case jump(Double)

    /// Kleinste Abweichung, die beim gemeinsamen Schauen auffällt.
    private static let close = 0.12, far = 2.5

    /// - Parameters:
    ///   - position: Wo der eigene Player steht.
    ///   - wanted: Wo er stehen müsste.
    ///   - isPaced: Er läuft gerade schon schneller oder langsamer. Dann darf er es ganz ausgleichen.
    public static func next(position: Double, wanted: Double, isPaced: Bool) -> PartyStep {
        let late = wanted - position
        if abs(late) >= far { return .jump(wanted) }
        if abs(late) < (isPaced ? close / 3 : close) { return .stay }
        // In etwa fünf Sekunden ausgeglichen, nie mehr als acht Prozent. Das hört niemand.
        return .pace(1 + min(max(late / 5, -0.08), 0.08))
    }
}

/// Gemeinsam schauen. Der Server sorgt dafür, dass alle zugleich starten, anhalten und springen.
extension JellyfinClient {
    private struct ServerTime: Decodable {
        let requestReceptionTime: String?
        let responseTransmissionTime: String?
    }

    public func parties() async throws -> [PartyGroup] {
        let groups: [PartyGroup] = try await send("GET", "/SyncPlay/List")
        return groups.map { PartyGroup(groupId: plainID($0.groupId), groupName: $0.groupName, participants: $0.participants) }
    }

    /// Eröffnet eine Party. Ob es geklappt hat, meldet der Server über die Leitung des `ServerSocket`, ältere sagen es nur dort.
    public func startParty(_ code: String) async throws { try await post("/SyncPlay/New", ["GroupName": PartyCode.groupName(code)]) }
    public func joinParty(_ groupId: String) async throws { try await post("/SyncPlay/Join", ["GroupId": groupId]) }
    public func leaveParty() async throws { try await sendWithoutResult("POST", "/SyncPlay/Leave") }

    /// Alle schauen ab jetzt diese Titel, beginnend mit dem ersten.
    public func setPartyQueue(_ itemIds: [String], startSeconds: Double) async throws {
        try await post("/SyncPlay/SetNewQueue", ["PlayingQueue": itemIds, "PlayingItemPosition": 0, "StartPositionTicks": Ticks.from(seconds: startSeconds)])
    }

    public func partyNext(_ playlistItemId: String) async throws { try await post("/SyncPlay/NextItem", ["PlaylistItemId": playlistItemId]) }
    /// Die Gruppe wartet nicht mehr auf dieses Gerät.
    public func partyIgnoresMe(_ isIgnored: Bool) async throws { try await post("/SyncPlay/SetIgnoreWait", ["IgnoreWait": isIgnored]) }
    public func partyPause() async throws { try await sendWithoutResult("POST", "/SyncPlay/Pause") }
    public func partyUnpause() async throws { try await sendWithoutResult("POST", "/SyncPlay/Unpause") }
    public func partySeek(_ seconds: Double) async throws { try await post("/SyncPlay/Seek", ["PositionTicks": Ticks.from(seconds: seconds)]) }

    /// „Bei mir hängt es" oder „Ich bin so weit". Der Server hält die anderen so lange an.
    public func reportParty(isReady: Bool, serverTime: Date, seconds: Double, isPlaying: Bool, playlistItemId: String) async throws {
        try await post(isReady ? "/SyncPlay/Ready" : "/SyncPlay/Buffering", [
            "When": Moments.write(serverTime), "PositionTicks": Ticks.from(seconds: seconds), "IsPlaying": isPlaying, "PlaylistItemId": playlistItemId,
        ])
    }

    /// Misst einmal die Uhr des Servers und sagt ihm, wie lange der Weg dauert.
    public func measured(_ clock: PartyClock) async throws -> PartyClock {
        var clock = clock
        let sent = Date.now
        let time: ServerTime = try await send("GET", "/GetUtcTime")
        let received = Date.now
        guard let serverReceived = time.requestReceptionTime.flatMap(Moments.read), let serverSent = time.responseTransmissionTime.flatMap(Moments.read) else { return clock }
        clock.add(sent: sent, serverReceived: serverReceived, serverSent: serverSent, received: received)
        try await post("/SyncPlay/Ping", ["Ping": Int(clock.ping * 1000)])
        return clock
    }
}
