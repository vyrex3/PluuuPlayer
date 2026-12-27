import Foundation
import JellyfinKit

/// Merkt sich geladene Listen auf dem Gerät. Beim nächsten Öffnen stehen sie sofort da, bis der Server antwortet.
/// Das System darf diesen Speicher leeren, wenn der Platz knapp wird.
enum DiskCache {
    private static let folder = URL.cachesDirectory.appending(path: "Listen", directoryHint: .isDirectory)

    static func load<Value: Decodable & Sendable>(_ key: String, as _: Value.Type = Value.self) async -> Value? {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file(key)) else { return nil }
            return try? JSONDecoder().decode(Value.self, from: data)
        }.value
    }

    static func save(_ value: some Encodable & Sendable, _ key: String) {
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file(key), options: .atomic)
        }
    }

    static func age(_ key: String) -> TimeInterval {
        let date = try? file(key).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return date.map { -$0.timeIntervalSinceNow } ?? .infinity
    }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func file(_ key: String) -> URL {
        folder.appending(path: key.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".json")
    }
}

extension JellyfinClient {
    /// Trennt die gemerkten Listen verschiedener Server und Benutzer.
    func cacheKey(_ name: String) -> String {
        "\(name)-\(baseURL.host() ?? "")-\(credentials?.userId ?? "")"
    }
}
