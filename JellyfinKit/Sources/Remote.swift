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
    }

    public let id: String
    public let deviceId: String?
    public let deviceName: String?
    public let client: String?
    public let userName: String?
    public let supportsRemoteControl: Bool?
    public let supportedCommands: [String]?
    public let nowPlayingItem: JellyfinItem?
    public let playState: State?

    public var name: String { deviceName.flatMap { $0.isEmpty ? nil : $0 } ?? client ?? "Gerät" }
    public var isPaused: Bool { playState?.isPaused == true }
    public var seconds: Double { Ticks.seconds(playState?.positionTicks ?? 0) }
    public func can(_ command: String) -> Bool { supportedCommands?.contains(command) == true }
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
            for (key, value) in data["Arguments"].value as? [String: Any] ?? [:] where !(value is NSNull) { arguments[key.lowercased()] = "\(value)" }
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

    public func play(_ itemId: String, on device: RemoteDevice, from startSeconds: Double = 0) async throws {
        var query = [URLQueryItem(name: "playCommand", value: "PlayNow"), URLQueryItem(name: "itemIds", value: itemId)]
        if startSeconds > 0 { query.append(URLQueryItem(name: "startPositionTicks", value: String(Ticks.from(seconds: startSeconds)))) }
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
    private var running: Task<Void, Never>?

    /// - Parameter connected: Die Leitung steht, auch nach einem Abriss wieder.
    public init(client: JellyfinClient, connected: @escaping @MainActor () async -> Void, received: @escaping @MainActor (String, RawJSON) -> Void) {
        running = Task {
            var failures = 0
            while !Task.isCancelled {
                if await Self.listen(client, connected, received) { failures = 0 }
                // Erst schnell, dann immer seltener, höchstens jede Minute.
                try? await Task.sleep(for: .seconds(Self.pause(failures)))
                failures += 1
            }
        }
    }

    public func close() { running?.cancel() }

    static func pause(_ failures: Int) -> Double { min(2 * pow(2, Double(min(failures, 6))), 60) }

    static func read(_ text: String) -> (type: String, data: RawJSON)? {
        guard let message = RawJSON(text: text), let type = message["MessageType"].text else { return nil }
        return (type, message["Data"])
    }

    /// - Returns: true, wenn die Leitung stand.
    private static func listen(_ client: JellyfinClient, _ connected: @MainActor () async -> Void, _ received: @MainActor (String, RawJSON) -> Void) async -> Bool {
        var request = URLRequest(url: client.socketURL)
        request.setValue(client.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let socket = URLSession.shared.webSocketTask(with: request)
        // Eine Liste mit vielen Titeln kann größer werden als das übliche eine Megabyte.
        socket.maximumMessageSize = 8 << 20
        socket.resume()
        var alive: Task<Void, Never>?
        defer {
            alive?.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }
        var isOpen = false
        while !Task.isCancelled {
            let message = try? await withTaskCancellationHandler { try await socket.receive() } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
            guard let message else { return isOpen }
            // Der Server grüßt sofort. Erst dann steht die Leitung wirklich.
            if !isOpen {
                isOpen = true
                await connected()
            }
            guard case .string(let text) = message, let (type, data) = read(text) else { continue }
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
