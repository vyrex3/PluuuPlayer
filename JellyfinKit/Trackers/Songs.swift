import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein erkanntes Lied.
public struct Song: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String?
    public var year: Int?
    public var artwork: URL?
    /// Seite mit dem Lied bei allen Musikdiensten.
    public var link: URL?

    public init(title: String, artist: String, album: String? = nil, year: Int? = nil, artwork: URL? = nil, link: URL? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.artwork = artwork
        self.link = link
    }
}

public enum SongError: LocalizedError, Equatable {
    case unknown, noSound, limitReached, invalidKey, offline, failed

    public var errorDescription: String? {
        switch self {
        case .unknown: "Kein Lied erkannt. Am besten klappt es, wenn die Musik laut ist und niemand spricht."
        case .noSound: "Gerade ist kein Ton zu hören, der sich prüfen lässt."
        case .limitReached: "Für heute sind die kostenlosen Erkennungen aufgebraucht. Mit einem eigenen Schlüssel von AudD geht es weiter."
        case .invalidKey: "AudD nimmt den Schlüssel nicht an. Prüfe ihn in den Einstellungen unter „Liederkennung“."
        case .offline: "Keine Verbindung zur Liederkennung."
        case .failed: "Die Liederkennung hat unerwartet geantwortet."
        }
    }
}

/// Erkennt Lieder über AudD. Die App nimmt zuerst Shazam, das geht aber nur, wenn sie mit einem bezahlten Entwicklerkonto unterschrieben ist.
/// Verschickt wird nur ein kurzes Stück Ton, und nur, wenn jemand danach fragt.
public struct SongFinder: Sendable {
    /// So viele Sekunden Ton gehen an den Dienst.
    public static let seconds = 10
    /// Öffentlicher Schlüssel zum Ausprobieren, zehn Erkennungen am Tag. Steht so in der Anleitung von AudD.
    private static let trialKey = "test"

    private let key: String
    private let session: URLSession

    public init(key: String, session: URLSession = .shared) {
        let own = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = own.isEmpty ? Self.trialKey : own
        self.session = session
    }

    /// - Parameter sound: Eine kurze WAV-Datei.
    public func find(_ sound: Data) async throws -> Song {
        guard Self.hasSound(sound) else { throw SongError.noSound }
        let data: Data
        do {
            data = try await session.data(for: request(sound)).0
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw SongError.offline
        }
        return try Self.read(data)
    }

    func request(_ sound: Data, boundary: String = "pluuu-\(UUID().uuidString)") throws -> URLRequest {
        guard let url = URL(string: "https://api.audd.io/") else { throw SongError.failed }
        var body = Data()
        for (name, value) in [("api_token", key), ("return", "apple_music,spotify")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"ton.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(sound)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func read(_ data: Data) throws -> Song {
        guard let answer = try? JSONNode(data: data) else { throw SongError.failed }
        guard answer["status"].text == "success" else {
            switch answer["error"]["error_code"].int {
            case 900: throw SongError.invalidKey
            case 901, 902: throw SongError.limitReached
            // Der Ton war zu kurz oder leer.
            case 300, 700: throw SongError.noSound
            default: throw SongError.failed
            }
        }
        let result = answer["result"], apple = result["apple_music"]
        guard let title = result["title"].text else { throw SongError.unknown }
        var song = Song(title: title, artist: result["artist"].text ?? "Unbekannt", album: result["album"].text)
        song.year = result["release_date"].text.flatMap { Int($0.prefix(4)) }.flatMap { $0 > 1000 ? $0 : nil }
        let picture = apple["artwork"]["url"].text?.replacingOccurrences(of: "{w}", with: "300").replacingOccurrences(of: "{h}", with: "300")
        song.artwork = secure(picture ?? result["spotify"]["album"]["images"].list.lazy.compactMap { $0["url"].text }.first)
        song.link = secure(result["song_link"].text) ?? secure(apple["url"].text)
        return song
    }

    private static func secure(_ text: String?) -> URL? { text.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }

    /// Macht aus Tonwerten eine WAV-Datei mit einem Kanal und 16 Bit.
    public static func wav(_ samples: [Int16], rate: Int) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func add<Number: FixedWidthInteger>(_ number: Number) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        data.append(Data("RIFF".utf8))
        add(Int32(36 + samples.count * 2))
        data.append(Data("WAVEfmt ".utf8))
        add(Int32(16))
        add(Int16(1))
        add(Int16(1))
        add(Int32(rate))
        add(Int32(rate * 2))
        add(Int16(2))
        add(Int16(16))
        data.append(Data("data".utf8))
        add(Int32(samples.count * 2))
        for sample in samples { add(sample) }
        return data
    }

    /// Stille oder ein leerer Ausschnitt muss niemand verschicken.
    static func hasSound(_ wav: Data) -> Bool {
        guard wav.count >= 44 + 8000 else { return false }
        return wav.withUnsafeBytes { bytes in
            stride(from: 44, to: bytes.count - 1, by: 2).contains { abs(Int(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self)))) > 200 }
        }
    }
}
