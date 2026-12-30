import Foundation
import JellyfinKit
import Security

/// Speichert Anmeldungen verschlüsselt im Schlüsselbund des Geräts.
enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            // Alter Name der App. Bleibt so, sonst müssten sich alle nach dem Update neu anmelden.
            kSecAttrService as String: "JellyPlayer",
            kSecAttrAccount as String: account,
        ]
    }

    static func load<Value: Decodable>(_ account: String) -> Value? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    static func save(_ value: some Encodable, _ account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        delete(account)
        var attributes = query(account)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

struct SavedSession: Codable, Identifiable {
    let baseURL: URL
    let serverName: String
    let credentials: Credentials

    var id: String { "\(baseURL.absoluteString) \(credentials.userId)" }
    func isSame(as other: SavedSession) -> Bool { id == other.id }
}

/// Anmeldung beim Jellyfin-Server. Das Passwort wird nie gespeichert, nur das Token des Servers.
enum SessionStore {
    static func load() -> SavedSession? { Keychain.load("session") }
    static func save(_ session: SavedSession) { Keychain.save(session, "session") }
    static func delete() { Keychain.delete("session") }

    /// Alle Konten, die schon einmal angemeldet waren. Zum Wechseln genügt ein Tipp.
    static var accounts: [SavedSession] { Keychain.load("accounts") ?? [] }

    static func remember(_ session: SavedSession) { Keychain.save([session] + accounts.filter { !$0.isSame(as: session) }, "accounts") }
    static func forget(_ session: SavedSession) { Keychain.save(accounts.filter { !$0.isSame(as: session) }, "accounts") }
}
