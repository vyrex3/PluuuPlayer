import Foundation

/// Kurze Qualitätsangaben für die Detailseite, zum Beispiel ["4K", "Dolby Vision", "TrueHD Atmos", "7.1"].
public enum MediaBadges {
    public static func badges(for source: JellyfinMediaSource) -> [String] {
        // Kennt der Server die Datei noch nicht, steht das Wichtigste meistens in ihrem Namen.
        if source.mediaStreams?.contains(where: { $0.type != "Subtitle" }) != true {
            let info = VersionInfo(source)
            return [info.resolution].compactMap { $0 } + info.dynamicRange + info.audio
        }
        let audio = source.audioStreams.first { $0.isDefault == true } ?? source.audioStreams.first
        return (source.videoStream.map(video) ?? []) + (audio.map(self.audio) ?? [])
    }

    /// Alles Wichtige in einer Zeile, zum Beispiel ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"].
    public static func line(for source: JellyfinMediaSource, audioIndex: Int? = nil) -> [String] {
        let info = VersionInfo(source)
        let stream = source.audioStreams.first { audioIndex != nil && $0.index == audioIndex } ?? source.audioStreams.first { $0.isDefault == true } ?? source.audioStreams.first
        let sound: [String] = stream.map { stream in
            let name = [audioFormat(stream), channelLayout(stream.channels ?? 0)].compactMap { $0 }.joined(separator: " ")
            return [name.isEmpty ? nil : name, LosslessAudio.isLossless(codec: stream.codec ?? "", profile: stream.profile) ? "Lossless" : nil].compactMap { $0 }
        } ?? info.audio
        return [info.resolution].compactMap { $0 } + info.dynamicRange.prefix(1) + [info.release].compactMap { $0 } + sound + [megabits(source.totalBitrate)].compactMap { $0 }
    }

    /// „62 MBit/s“ oder „4,8 MBit/s“.
    public static func megabits(_ bitsPerSecond: Double?) -> String? {
        guard let bits = bitsPerSecond, bits > 0 else { return nil }
        return String(format: bits < 9_950_000 ? "%.1f" : "%.0f", bits / 1_000_000).replacingOccurrences(of: ".", with: ",") + " MBit/s"
    }

    /// Eine Tonspur mit allem, was sie ausmacht: „Deutsch · TrueHD Atmos · 7.1 · Lossless“ ohne die Sprache.
    public static func sound(_ stream: JellyfinStream) -> String { audio(stream).joined(separator: " · ") }

    static func video(_ stream: JellyfinStream) -> [String] {
        [resolution(width: stream.width ?? 0, height: stream.height ?? 0)].compactMap { $0 }
            + dynamicRange(stream.videoRangeType ?? "")
    }

    /// Prüft Breite und Höhe, weil Kinofilme oft ohne schwarze Balken gespeichert sind (3840x1600).
    public static func resolution(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        if width >= 3200 || height >= 2000 { return "4K" }
        if width >= 1800 || height >= 1000 { return "1080p" }
        if width >= 1200 || height >= 700 { return "720p" }
        return "SD"
    }

    /// Bildformate einer Datei, das beste zuerst. Leer bei SDR.
    public static func dynamicRange(_ type: String) -> [String] {
        switch type {
        case "DOVIInvalid": []
        case "HDR10Plus": ["HDR10+"]
        case "HDR10", "HLG": [type]
        case _ where type.hasPrefix("DOVI"): type.hasSuffix("HDR10Plus") ? ["Dolby Vision", "HDR10+"] : ["Dolby Vision"]
        default: []
        }
    }

    static func audio(_ stream: JellyfinStream) -> [String] {
        [audioFormat(stream), channelLayout(stream.channels ?? 0), LosslessAudio.isLossless(codec: stream.codec ?? "", profile: stream.profile) ? "Lossless" : nil].compactMap { $0 }
    }

    private static func audioFormat(_ stream: JellyfinStream) -> String? {
        let profile = (stream.profile ?? "").lowercased()
        let isAtmos = stream.isAtmos
        let isDTSX = stream.audioSpatialFormat == "DTSX" || profile.contains("dts:x")

        guard let codec = stream.codec?.lowercased() else { return nil }
        switch codec {
        case "truehd": return isAtmos ? "TrueHD Atmos" : "Dolby TrueHD"
        case "eac3": return isAtmos ? "Dolby Atmos" : "Dolby Digital+"
        case "ac3": return "Dolby Digital"
        case "dts", "dca":
            if isDTSX { return "DTS:X" }
            if profile.contains("dts-hd ma") { return "DTS-HD MA" }
            return profile.contains("dts-hd") ? "DTS-HD" : "DTS"
        default: return codec.uppercased()
        }
    }

    public static func channelLayout(_ channels: Int) -> String? {
        switch channels {
        case 1: "Mono"
        case 2: "Stereo"
        case 6: "5.1"
        case 7: "6.1"
        case 8: "7.1"
        default: nil
        }
    }
}
