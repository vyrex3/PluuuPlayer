import Foundation
import JellyfinKit
import Security

struct SavedSession: Codable {
    let baseURL: URL
    let serverName: String
    let credentials: Credentials
}

/// Legt die Anmeldung im Schlüsselbund ab. Das Passwort wird nie gespeichert, nur das Token des Servers.
enum SessionStore {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            // Alter Name der App. Bleibt so, sonst müssten sich alle nach dem Update neu anmelden.
            kSecAttrService as String: "JellyPlayer",
            kSecAttrAccount as String: "session",
        ]
    }

    static func load() -> SavedSession? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SavedSession.self, from: data)
    }

    static func save(_ session: SavedSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        delete()
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
