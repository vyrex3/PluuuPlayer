import Foundation

/// Jellyfin schreibt JSON-Schlüssel groß ("RunTimeTicks"), Swift-Eigenschaften klein ("runTimeTicks").
/// Decoder und Encoder übersetzen dazwischen, damit die Modelle ohne CodingKeys auskommen.
enum JellyfinJSON {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            guard let key = path.last, key.intValue == nil else { return path.last ?? AnyCodingKey("") }
            return AnyCodingKey(changingFirst(of: key.stringValue) { $0.lowercased() })
        }
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .custom { path in
            guard let key = path.last, key.intValue == nil else { return path.last ?? AnyCodingKey("") }
            return AnyCodingKey(changingFirst(of: key.stringValue) { $0.uppercased() })
        }
        return encoder
    }

    private static func changingFirst(of text: String, _ change: (String) -> String) -> String {
        change(String(text.prefix(1))) + text.dropFirst()
    }
}

private struct AnyCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init?(stringValue: String) {
        self.init(stringValue)
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}
