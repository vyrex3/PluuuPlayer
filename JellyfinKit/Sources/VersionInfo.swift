import Foundation

/// Lesbare Angaben zu einer Fassung eines Titels, für die Auswahl vor dem Abspielen.
/// Kennt der Server die Datei noch nicht genau, liest es die Angaben aus ihrem Namen.
public struct VersionInfo: Equatable, Sendable {
    public let title: String
    /// Weitere Zeilen, die der Server zum Namen liefert.
    public let details: [String]
    public let resolution: String?
    public let dynamicRange: [String]
    public let audio: [String]
    /// Sprachen des Tons als Kürzel, zum Beispiel ["DE", "EN"].
    public let languages: [String]
    public let codec: String?
    public let sizeInGigabytes: Double?
    /// Woher die Datei stammt, zum Beispiel „Blu-ray Remux“ oder „WEB-DL“.
    public let release: String?

    public var badges: [String] { [resolution].compactMap { $0 } + dynamicRange + audio + languages }

    public init(_ source: JellyfinMediaSource) {
        let name = source.name ?? ""
        let lines = name.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        title = lines.first ?? "Original"
        details = Array(lines.dropFirst())

        func has(_ pattern: String) -> Bool {
            name.range(
                of: "(?<![A-Za-z0-9])(?:\(pattern))(?![A-Za-z0-9+])", options: [.regularExpression, .caseInsensitive]
            ) != nil
        }
        func first(_ choices: [(String, String)]) -> String? { choices.first { has($0.1) }?.0 }

        // Der Dateiname sagt es meistens deutlicher als der Name der Fassung.
        let path: String = source.path?.components(separatedBy: "?").first ?? ""
        let file: String = path.components(separatedBy: CharacterSet(charactersIn: "/\\")).last ?? ""
        func names(_ pattern: String) -> Bool {
            [name, file].contains { $0.range(of: "(?<![A-Za-z0-9])(?:\(pattern))(?![A-Za-z0-9])", options: [.regularExpression, .caseInsensitive]) != nil }
        }
        release = if names("(?:BD|UHD)?[ ._-]?Remux") { "Blu-ray Remux" }
            else if names("Blu-?Ray|BD-?Rip|BR-?Rip|BDMV|BD(?:25|50|66|100)") || ["m2ts", "bluray"].contains(source.container?.lowercased()) || file.lowercased().hasSuffix(".m2ts") { "Blu-ray" }
            else if names("WEB-?Rip") { "WEBRip" } else if names("WEB(?:-?DL)?") { "WEB-DL" }
            else if names("U?HDTV") { "HDTV" } else if names("DVD(?:-?Rip|5|9)?") { "DVD" } else { nil }

        let video = source.videoStream
        resolution = video.flatMap { MediaBadges.resolution(width: $0.width ?? 0, height: $0.height ?? 0) }
            ?? first([("4K", "2160p|4K|UHD"), ("1080p", "1080[pi]|FHD"), ("720p", "720p"), ("SD", "576[pi]|480[pi]|SD")])

        let knownRange = MediaBadges.dynamicRange(video?.videoRangeType ?? "")
        dynamicRange = !knownRange.isEmpty || video?.videoRangeType == "SDR" ? knownRange : [
            has("DV|DoVi|Dolby ?Vision") ? "Dolby Vision" : nil,
            first([("HDR10+", "HDR10\\+|HDR10P|HDR10Plus"), ("HDR10", "HDR10"), ("HDR", "HDR")]),
        ].compactMap { $0 }

        if let stream = source.audioStreams.first(where: { $0.isDefault == true }) ?? source.audioStreams.first {
            audio = MediaBadges.audio(stream)
        } else {
            let (trueHD, channels) = ("TrueHD(?:[ .]?[57]\\.1)?", "(?:[ .]?[257]\\.[01])?")
            let isLossless = has("\(trueHD)|DTS-?HD[ .-]?MA\(channels)|DTS[:-]?X\(channels)|FLAC\(channels)|LPCM\(channels)")
            audio = [has(trueHD) && has("Atmos") ? "TrueHD Atmos" : first([
                ("Dolby Atmos", "Atmos|DDPA\(channels)"), ("Dolby TrueHD", trueHD), ("DTS:X", "DTS[:-]?X\(channels)"), ("DTS-HD MA", "DTS-?HD[ .-]?MA\(channels)"),
                ("DTS-HD", "DTS-?HD\(channels)"), ("DTS", "DTS\(channels)"), ("FLAC", "FLAC\(channels)"), ("PCM", "LPCM\(channels)"),
                ("Dolby Digital+", "DDP\(channels)|E-?AC-?3\(channels)|DD\\+\(channels)"), ("Dolby Digital", "AC-?3\(channels)|DD[ .]?[25]\\.[01]"),
            ]), isLossless ? "Lossless" : nil].compactMap { $0 }
        }

        var found = source.audioStreams.compactMap { $0.language.flatMap(Self.languageCode) }
        if found.isEmpty {
            found = Self.flagLanguages(in: name)
            if has("German|Deutsch|GER|DEU") { found.append("DE") }
            if has("English|ENG") { found.append("EN") }
            if has("Multi") { found.append("Multi") }
        }
        var seen = Set<String>()
        languages = found.filter { seen.insert($0).inserted }

        codec = video?.codec.map(Self.codecName)
            ?? first([("HEVC", "HEVC|[xH]\\.?265"), ("AV1", "AV1"), ("H.264", "AVC|[xH]\\.?264")])
        sizeInGigabytes = source.size.flatMap { $0 > 0 ? Double($0) / 1_000_000_000 : nil }
    }

    /// Sucht zu einer Fassung die ähnlichste, damit die nächste Folge in derselben Qualität und Sprache läuft.
    public static func closest(to previous: JellyfinMediaSource, in versions: [JellyfinMediaSource]) -> JellyfinMediaSource? {
        guard versions.count > 1 else { return versions.first }
        let wanted = VersionInfo(previous)
        func score(_ source: JellyfinMediaSource) -> Int {
            let info = VersionInfo(source)
            var score = 0
            if info.resolution == wanted.resolution { score += 4 }
            if !Set(info.languages).isDisjoint(with: wanted.languages) { score += 4 }
            if info.dynamicRange == wanted.dynamicRange { score += 2 }
            if info.codec == wanted.codec { score += 1 }
            return score
        }
        return versions.enumerated()
            .max { (score($0.element), -$0.offset) < (score($1.element), -$1.offset) }?.element
    }

    private static func codecName(_ codec: String) -> String {
        switch codec.lowercased() {
        case "hevc", "h265": "HEVC"
        case "h264", "avc": "H.264"
        case let other: other.uppercased()
        }
    }

    static func languageCode(_ language: String) -> String? {
        let code = language.lowercased().split(separator: "-").first.map(String.init) ?? ""
        guard !["", "und", "zxx", "mis"].contains(code) else { return nil }
        let short = [
            "ger": "de", "deu": "de", "german": "de", "deutsch": "de", "eng": "en", "fre": "fr", "fra": "fr", "spa": "es", "ita": "it", "jpn": "ja",
            "kor": "ko", "tur": "tr", "pol": "pl", "rus": "ru", "por": "pt", "dut": "nl", "nld": "nl", "ara": "ar",
            "chi": "zh", "zho": "zh", "hin": "hi", "swe": "sv", "dan": "da", "nor": "no", "fin": "fi", "ukr": "uk",
        ]
        return (short[code] ?? code).uppercased()
    }

    /// Flaggen-Emojis bestehen aus zwei Buchstaben des Länderkürzels.
    private static func flagLanguages(in text: String) -> [String] {
        let letters = text.unicodeScalars.map { scalar -> Character? in
            (0x1F1E6 ... 0x1F1FF).contains(scalar.value) ? Character(UnicodeScalar(scalar.value - 0x1F1E6 + 65)!) : nil
        }
        var result: [String] = []
        var index = 0
        while index + 1 < letters.count {
            if let first = letters[index], let second = letters[index + 1] {
                let country = String([first, second])
                result.append(["GB": "EN", "US": "EN", "JP": "JA", "KR": "KO", "AT": "DE", "CN": "ZH"][country] ?? country)
                index += 2
            } else {
                index += 1
            }
        }
        return result
    }
}
