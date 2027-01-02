import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Anmeldung am Fernseher mit dem Handy, für Dienste, die dazu einen Browser brauchen. Der Fernseher zeigt einen QR-Code mit seiner Kennung und einem Schlüssel,
/// den es nur dieses eine Mal gibt. Pluuu Player auf dem Handy schickt die Anmeldung damit verschlüsselt über den Jellyfin-Server zurück. Lesen kann sie nur
/// der Fernseher, der den Code gezeigt hat.
public struct Handover: Equatable, Sendable {
    public let service: TrackerService
    public let deviceId: String
    public let deviceName: String
    let key: Data

    /// Kopf der Nachricht. Daran erkennt der Fernseher sie.
    public static let header = "pluuu-anmeldung"

    public init(service: TrackerService, deviceId: String, deviceName: String) {
        self.init(service: service, deviceId: deviceId, deviceName: deviceName, key: Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }))
    }

    init(service: TrackerService, deviceId: String, deviceName: String, key: Data) {
        (self.service, self.deviceId, self.deviceName, self.key) = (service, deviceId, deviceName, key)
    }

    /// Inhalt des QR-Codes. Das Handy öffnet damit Pluuu Player.
    public var link: URL {
        var parts = URLComponents()
        (parts.scheme, parts.host) = (TrackerService.callbackScheme, "tv")
        parts.queryItems = [
            URLQueryItem(name: "dienst", value: service.rawValue.lowercased()), URLQueryItem(name: "geraet", value: deviceId), URLQueryItem(name: "name", value: deviceName),
            URLQueryItem(name: "schluessel", value: Self.text(key)),
        ]
        return parts.url!
    }

    public init?(link: URL) {
        guard link.scheme?.lowercased() == TrackerService.callbackScheme, link.host()?.lowercased() == "tv",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        guard let service = TrackerService.allCases.first(where: { $0.rawValue.lowercased() == value("dienst") }), let deviceId = value("geraet"),
              let key = value("schluessel").flatMap(Self.data), key.count == 32 else { return nil }
        self.init(service: service, deviceId: deviceId, deviceName: value("name") ?? "Fernseher", key: key)
    }

    struct Message: Codable {
        let service: String
        let token: String
        let until: Int?
        /// Damit erneuert der Fernseher die Anmeldung selbst.
        var refresh: String?
    }

    func message(_ token: TrackerToken) throws -> Data {
        try JSONEncoder().encode(Message(service: service.rawValue.lowercased(), token: token.accessToken, until: token.expiresAt.map { Int($0.timeIntervalSince1970) }, refresh: token.refreshToken))
    }

    func token(from message: Data) -> TrackerToken? {
        guard let found = try? JSONDecoder().decode(Message.self, from: message), found.service == service.rawValue.lowercased(), !found.token.isEmpty else { return nil }
        return TrackerToken(accessToken: found.token, refreshToken: found.refresh, expiresAt: found.until.map { Date(timeIntervalSince1970: Double($0)) })
    }

    /// Base64 mit Zeichen, die auch in einer Adresse stehen dürfen.
    static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func data(_ text: String) -> Data? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

extension Handover {
    public func seal(_ token: TrackerToken) throws -> String {
        guard let sealed = try AES.GCM.seal(message(token), using: SymmetricKey(data: key)).combined else { throw TrackerError.invalidResponse }
        return Self.text(sealed)
    }

    /// nil, wenn die Nachricht nicht zu diesem Code gehört.
    public func open(_ text: String) -> TrackerToken? {
        guard let data = Self.data(text), let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key)) else { return nil }
        return token(from: plain)
    }
}
