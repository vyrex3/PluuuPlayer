import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein anderes Gerät, das gerade am selben Server angemeldet ist und sich steuern lässt.
public struct RemoteDevice: Decodable, Hashable, Identifiable, Sendable {
    public struct State: Decodable, Hashable, Sendable {
        public let positionTicks: Int64?
        public let isPaused: Bool?
        public let isMuted: Bool?
        public let volumeLevel: Int?
        /// Welche Fassung des Titels dort läuft.
        public let mediaSourceId: String?
        public let audioStreamIndex: Int?
        public let subtitleStreamIndex: Int?
        public let playMethod: String?
    }

    /// Was der Server für das Gerät gerade umwandelt.
    public struct Transcoding: Decodable, Hashable, Sendable {
        public let audioCodec: String?
        public let videoCodec: String?
        public let isVideoDirect: Bool?
        public let isAudioDirect: Bool?
    }

    public let id: String
    public let deviceId: String?
    public let deviceName: String?
    public let client: String?
    public let applicationVersion: String?
    public let userName: String?
    public let supportsRemoteControl: Bool?
    public let supportedCommands: [String]?
    public let nowPlayingItem: JellyfinItem?
    public let playState: State?
    public let transcodingInfo: Transcoding?

    public var name: String { deviceName.flatMap { $0.isEmpty ? nil : $0 } ?? client ?? "Gerät" }
    public var isPaused: Bool { playState?.isPaused == true }
    /// Pluuu Player versteht mehr als andere Apps, zum Beispiel eine andere Tonausgabe.
    public var isPluuu: Bool { client?.hasPrefix("Pluuu") == true }
    public var seconds: Double { Ticks.seconds(playState?.positionTicks ?? 0) }
    public func can(_ command: String) -> Bool { supportedCommands?.contains(command) == true }

    /// Startet die App dort neu, ändert sich ihre Sitzung. An der Gerätekennung ist sie trotzdem zu erkennen.
    public func isSame(as other: RemoteDevice) -> Bool { find(in: [other]) != nil }

    /// Dieses Gerät in einer neuen Liste. Nach einem Neustart hat es eine andere Sitzung, dann zählt die Gerätekennung, aber nur, wenn sie eindeutig ist.
    public func find(in devices: [RemoteDevice]) -> RemoteDevice? {
        if !id.isEmpty, let same = devices.first(where: { $0.id == id }) { return same }
        guard let deviceId, !deviceId.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let found = devices.filter { $0.deviceId == deviceId }
        return found.count == 1 ? found[0] : nil
    }
}

/// Was ein anderes Gerät von dieser App möchte.
public enum RemoteOrder: Equatable, Sendable {
    case play(itemIds: [String], startSeconds: Double?, mediaSourceId: String?, startIndex: Int)
    case playstate(command: String, seconds: Double?)
    case general(name: String, arguments: [String: String])

    /// - Returns: nil für alles, was keine Bitte an den Player ist.
    public static func read(_ type: String, _ data: RawJSON) -> RemoteOrder? {
        switch type {
        case "Play":
            let ids = data["ItemIds"].texts
            return ids.isEmpty ? nil : .play(itemIds: ids, startSeconds: data["StartPositionTicks"].seconds, mediaSourceId: data["MediaSourceId"].text, startIndex: data["StartIndex"].int ?? 0)
        case "Playstate": return data["Command"].text.map { .playstate(command: $0, seconds: data["SeekPositionTicks"].seconds) }
        case "GeneralCommand":
            guard let name = data["Name"].text else { return nil }
            var arguments: [String: String] = [:]
            for (key, value) in data["Arguments"].value as? [String: Any] ?? [:] where !(value is NSNull) {
                // „Volume“ und „volume“ zugleich: Niemand weiß, was gemeint ist.
                guard arguments.updateValue("\(value)", forKey: key.lowercased()) == nil else { return nil }
            }
            return .general(name: name, arguments: arguments)
        default: return nil
        }
    }
}

/// Andere Geräte steuern und sich selbst steuern lassen. Alles läuft über den eigenen Server.
extension JellyfinClient {
    /// Befehle, die diese App versteht. Tasten wie auf einer Fernbedienung kann iOS keiner App zuspielen, deshalb fehlen sie.
    public static let remoteCommands = [
        "GoHome", "GoToSearch", "GoToSettings", "VolumeUp", "VolumeDown", "Mute", "Unmute", "ToggleMute", "SetVolume", "SetAudioStreamIndex", "SetSubtitleStreamIndex", "DisplayMessage", "Back",
        "ChannelUp", "ChannelDown", "PlayState", "PlayNext", "Play",
    ]

    /// Meldet dem Server, dass sich diese App steuern lässt. Gilt, solange die Leitung des `ServerSocket` steht.
    public func reportCapabilities() async throws {
        try await post("/Sessions/Capabilities/Full", [
            "PlayableMediaTypes": ["Video", "Audio"], "SupportedCommands": Self.remoteCommands, "SupportsMediaControl": true, "SupportsPersistentIdentifier": true,
        ])
    }

    /// Geräte, die dieser Benutzer steuern darf, ohne dieses hier. Was gerade spielt, steht vorn.
    public func devices() async throws -> [RemoteDevice] {
        let all: [RemoteDevice] = try await send("GET", "/Sessions", query: [
            URLQueryItem(name: "controllableByUserId", value: credentials?.userId), URLQueryItem(name: "activeWithinSeconds", value: "960"),
        ])
        return all.filter { $0.supportsRemoteControl == true && $0.deviceId != info.deviceId }.sorted {
            ($0.nowPlayingItem == nil ? 1 : 0, $0.name.lowercased()) < ($1.nowPlayingItem == nil ? 1 : 0, $1.name.lowercased())
        }
    }

    public func play(_ itemId: String, on device: RemoteDevice, from startSeconds: Double = 0, version: String? = nil) async throws {
        var query = [URLQueryItem(name: "playCommand", value: "PlayNow"), URLQueryItem(name: "itemIds", value: itemId)]
        if startSeconds > 0 { query.append(URLQueryItem(name: "startPositionTicks", value: String(Ticks.from(seconds: startSeconds)))) }
        if let version { query.append(URLQueryItem(name: "mediaSourceId", value: version)) }
        try await sendWithoutResult("POST", "/Sessions/\(device.id)/Playing", query: query)
    }

    /// - Parameter command: "PlayPause", "Pause", "Unpause", "Stop", "Seek", "NextTrack" …
    public func steer(_ device: RemoteDevice, _ command: String, seconds: Double? = nil) async throws {
        try await sendWithoutResult("POST", "/Sessions/\(device.id)/Playing/\(command)", query: seconds.map { [URLQueryItem(name: "seekPositionTicks", value: String(Ticks.from(seconds: $0)))] } ?? [])
    }

    public func command(_ device: RemoteDevice, _ name: String, _ arguments: [String: String] = [:]) async throws {
        try await post("/Sessions/\(device.id)/Command", ["Name": name, "Arguments": arguments])
    }

    var socketURL: URL {
        let url = url("/socket", query: [URLQueryItem(name: "deviceId", value: info.deviceId)])
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = parts.scheme?.lowercased() == "https" ? "wss" : "ws"
        return parts.url ?? url
    }
}

/// Dauerhafte Leitung zum Server. Über sie kommen Befehle anderer Geräte und die Absprachen der Watch Party. Reißt sie ab, baut sie sich von selbst neu auf.
@MainActor
public final class ServerSocket {
    private let client: JellyfinClient
    private let connected: @MainActor () async -> Void
    private let received: @MainActor (String, RawJSON) -> Void
    private var running: Task<Void, Never>?
    private(set) var socket: URLSessionWebSocketTask?
    /// Mit Absicht geschlossen, zum Beispiel beim Abmelden. Dann baut sie sich nicht wieder auf.
    private var isClosed = false
    private(set) var starts = 0
    /// Lässt sich für Prüfungen ersetzen.
    var isAlive = ServerSocket.answers

    /// - Parameter connected: Die Leitung steht, auch nach einem Abriss wieder.
    public init(client: JellyfinClient, connected: @escaping @MainActor () async -> Void, received: @escaping @MainActor (String, RawJSON) -> Void) {
        self.client = client
        self.connected = connected
        self.received = received
        start()
    }

    private func start() {
        guard !isClosed else { return }
        starts += 1
        running?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        running = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let wasOpen = await self?.listen() else { return }
                if wasOpen { failures = 0 }
                // Erst schnell, dann immer seltener, höchstens jede Minute.
                try? await Task.sleep(for: .seconds(Self.pause(failures)))
                failures += 1
            }
        }
    }

    public func close() {
        isClosed = true
        running?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    /// Nach einer Pause der App ist die Leitung meistens tot, ohne dass es jemand gemeldet hat.
    public func check() {
        guard let socket else { return start() }
        Task {
            let stands = await isAlive(socket)
            // Vielleicht steht inzwischen schon eine neue.
            if !stands, self.socket === socket || self.socket == nil { start() }
        }
    }

    nonisolated static func answers(_ socket: URLSessionWebSocketTask) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { (try? await socket.send(.string(#"{"MessageType":"KeepAlive"}"#))) != nil }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    nonisolated static func pause(_ failures: Int) -> Double { min(2 * pow(2, Double(min(failures, 6))), 60) }

    nonisolated static func read(_ text: String) -> (type: String, data: RawJSON)? {
        guard let message = RawJSON(text: text), let type = message["MessageType"].text else { return nil }
        return (type, message["Data"])
    }

    /// - Returns: true, wenn die Leitung stand.
    private func listen() async -> Bool {
        var request = URLRequest(url: client.socketURL)
        request.setValue(client.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        // Eine Liste mit vielen Titeln kann größer werden als das übliche eine Megabyte.
        socket.maximumMessageSize = 8 << 20
        socket.resume()
        var alive: Task<Void, Never>?
        defer {
            alive?.cancel()
            socket.cancel(with: .goingAway, reason: nil)
            if self.socket === socket { self.socket = nil }
        }
        var isOpen = false
        while !Task.isCancelled {
            guard let message = try? await socket.receive(), !Task.isCancelled else { return isOpen }
            // Der Server grüßt sofort. Erst dann steht die Leitung wirklich.
            if !isOpen {
                isOpen = true
                await connected()
            }
            guard case .string(let text) = message, let (type, data) = Self.read(text) else { continue }
            if type == "ForceKeepAlive" {
                guard alive == nil else { continue }
                // Der Server trennt, wer sich eine Weile nicht meldet.
                let wait = max((data.number ?? 60) / 2, 5)
                alive = Task {
                    while !Task.isCancelled, (try? await socket.send(.string(#"{"MessageType":"KeepAlive"}"#))) != nil { try? await Task.sleep(for: .seconds(wait)) }
                }
            } else if type != "KeepAlive" {
                received(type, data)
            }
        }
        return isOpen
    }
}
