import Foundation

/// Antwort, die mal so und mal anders aussieht. Schlüssel genau so, wie der Server sie schreibt.
public struct RawJSON {
    let value: Any?

    init(_ value: Any?) { self.value = value is NSNull ? nil : value }

    public init?(text: String) {
        guard let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) else { return nil }
        self.value = value
    }

    subscript(name: String) -> RawJSON { RawJSON((value as? [String: Any])?[name]) }
    var exists: Bool { value != nil }
    var text: String? { value as? String }
    var number: Double? { (value as? NSNumber)?.doubleValue }
    var int: Int? { number.map { Int($0) } }
    var bool: Bool? { value as? Bool }
    var list: [RawJSON] { (value as? [Any])?.map(RawJSON.init) ?? [] }
    var texts: [String] { list.compactMap(\.text) }
    /// Stelle im Film. Jellyfin zählt in Ticks zu 100 Nanosekunden.
    var seconds: Double? { number.map { $0 / 10_000_000 } }
    var time: Date? { text.flatMap(Moments.read) }
}

/// Zeitangaben mit Bruchteilen von Sekunden. Beim gemeinsamen Schauen zählen sie.
enum Moments {
    static func read(_ text: String) -> Date? {
        guard let whole = LiveProgram.date(text) else { return nil }
        guard let dot = text.firstIndex(of: ".") else { return whole }
        let digits = text[text.index(after: dot)...].prefix { $0.isNumber }
        return whole.addingTimeInterval(Double("0." + digits) ?? 0)
    }

    static func write(_ time: Date) -> String {
        let seconds = time.timeIntervalSince1970, whole = seconds.rounded(.down)
        let text = Date(timeIntervalSince1970: whole).formatted(.iso8601)
        return text.dropLast() + String(format: ".%06dZ", min(Int((seconds - whole) * 1_000_000), 999_999))
    }
}
