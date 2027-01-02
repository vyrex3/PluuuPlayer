import Foundation

/// Wie groß der Film beim Schauen sein darf. Alles außer dem Original rechnet der Server vorher kleiner.
public enum StreamQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, uhdHigh, uhd, fullHDHigh, fullHD, hd, sd, mini

    public var id: Self { self }

    /// Bit pro Sekunde und Bildhöhe, mehr darf es nicht sein.
    var limits: (bitrate: Int, height: Int) {
        switch self {
        case .original: (DeviceProfile.maxBitrate, .max)
        case .uhdHigh: (40_000_000, 2160)
        case .uhd: (25_000_000, 2160)
        case .fullHDHigh: (20_000_000, 1080)
        case .fullHD: (10_000_000, 1080)
        case .hd: (5_000_000, 720)
        case .sd: (2_000_000, 480)
        case .mini: (1_000_000, 360)
        }
    }

    public var title: String {
        self == .original ? "Original (Direct Play)" : "\(limits.height == 2160 ? "4K" : "\(limits.height)p") · \(limits.bitrate / 1_000_000) Mbit/s"
    }

    /// Was eine Stunde höchstens verbraucht, in Gigabyte.
    public var gigabytesPerHour: Double? { self == .original ? nil : Double(limits.bitrate) * 3600 / 8 / 1_000_000_000 }

    /// Name samt Verbrauch, für die Auswahl.
    public var description: String {
        guard let size = gigabytesPerHour else { return title }
        var text = String(format: "%.2f", size).replacingOccurrences(of: ".", with: ",")
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(",") { text.removeLast() }
        return "\(title) · höchstens \(text) GB pro Stunde"
    }

    /// So groß kommt das Bild an, wenn der Server es auf diese Stufe verkleinert. nil, wenn er die Größe der Datei nicht kennt.
    public func size(of source: JellyfinMediaSource?) -> (width: Int, height: Int)? {
        guard let stream = source?.videoStream, let width = stream.width, let height = stream.height, width > 0, height > 0 else { return nil }
        return height - 8 <= limits.height ? (width, height) : (width * limits.height / height / 2 * 2, limits.height)
    }

    /// Ob die Datei schon klein genug ist. Weiß der Server es nicht, gilt sie als zu groß.
    public func fits(_ source: JellyfinMediaSource) -> Bool {
        if self == .original { return true }
        var real = source.bitrate.map(Double.init)
        if real == nil, let size = source.size, size > 0, let ticks = source.runTimeTicks, ticks > 0 { real = Double(size) * 8 / Ticks.seconds(ticks) }
        guard let real else { return false }
        // 1088 statt 1080 Zeilen kommen bei älteren Aufnahmen vor.
        return real <= Double(limits.bitrate) && (source.videoStream?.height ?? 0) <= limits.height + 8
    }
}

/// Wie die App einen Titel haben möchte.
public struct StreamOptions: Hashable, Sendable {
    public var quality: StreamQuality
    /// Letzter Ausweg, wenn sich nichts anderes öffnen ließ: das Format, das jedes Gerät versteht.
    public var forcesTranscode: Bool

    public init(quality: StreamQuality = .original, forcesTranscode: Bool = false) {
        self.quality = quality
        self.forcesTranscode = forcesTranscode
    }
}
