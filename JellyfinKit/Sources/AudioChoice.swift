import Foundation

/// Wohin der Ton gerade geht und wie viele Kanäle dort unkomprimiert ankommen.
public struct AudioRoute: Equatable, Sendable {
    public enum Kind: Sendable { case hdmi, airPlay, other }

    public let kind: Kind
    /// Höchste Zahl an PCM-Kanälen. 0, solange das System sie nicht nennt.
    public let channels: Int

    public init(kind: Kind, channels: Int) { (self.kind, self.channels) = (kind, channels) }

    /// Über das ältere ARC und zu einfachen Fernsehern gehen höchstens zwei Kanäle PCM. Mehr nimmt nur ein Receiver oder eine Soundbar an HDMI oder eARC.
    public var isStereoOnly: Bool { kind == .hdmi && (1 ..< 6).contains(channels) }

    public var title: String {
        switch kind {
        case .hdmi where channels > 8: "HDMI mit Dolby Atmos"
        case .hdmi where channels >= 6: "HDMI, PCM bis \(channels == 8 ? "7.1" : "5.1")"
        case .hdmi where channels > 0: "HDMI, PCM nur in Stereo"
        case .hdmi: "HDMI"
        case .airPlay: "AirPlay"
        case .other: "Dieses Gerät"
        }
    }
}

/// Was aus Tonspuren wird, die Apple-Geräte nicht selbst abspielen: TrueHD, DTS und DTS-HD.
public enum AudioConversion: String, Codable, CaseIterable, Sendable {
    /// Ohne Verlust, wenn es am Ausgang ankommt, sonst Dolby Digital Plus.
    case automatic
    case lossless
    case dolby
}

/// Was der Player daraus für diesen Ausgang macht.
public struct AudioPlan: Equatable, Sendable {
    /// PCM bis 7.1 statt Dolby Digital Plus 5.1.
    public let isLossless: Bool
    /// Höhenkanäle aus TrueHD Atmos und DTS:X. Sie gehen als PCM hinaus, das der Apple TV für den Receiver in Dolby Atmos verpackt.
    public let rendersHeights: Bool

    public init(_ conversion: AudioConversion, wantsHeights: Bool, route: AudioRoute) {
        switch conversion {
        case .lossless: isLossless = true
        case .dolby: isLossless = false
        // Zu Lautsprechern über AirPlay kommt PCM nur in Stereo an. Nennt HDMI keine Zahl, ist Dolby die sichere Wahl.
        case .automatic: isLossless = route.kind == .other || route.kind == .hdmi && route.channels >= 6
        }
        // Wo nur zwei Kanäle ankommen, bliebe von Höhenkanälen Stereo übrig. Dolby Digital Plus behält dort 5.1.
        rendersHeights = wantsHeights && (conversion == .lossless || !route.isStereoOnly)
    }
}

/// Wählt unter den Tonspuren einer Sprache die beste. Dateien nennen oft eine einfache Spur als Standard, obwohl daneben eine verlustfreie liegt.
public struct AudioTrack: Equatable, Sendable {
    public let id: Int
    public let language: String?
    public let codec: String
    public let profile: String?
    /// 0, wenn unbekannt.
    public let channels: Int
    public let isDefault: Bool
    public let isAtmos: Bool
    public let isDTSX: Bool
    /// Kommentar oder Beschreibung für Blinde.
    public let isSpecial: Bool

    public init(id: Int, language: String?, codec: String, profile: String?, channels: Int, isDefault: Bool, isAtmos: Bool, isDTSX: Bool, isSpecial: Bool) {
        (self.id, self.language, self.codec, self.profile, self.channels) = (id, language, codec.lowercased(), profile, channels)
        (self.isDefault, self.isAtmos, self.isDTSX, self.isSpecial) = (isDefault, isAtmos, isDTSX, isSpecial)
    }

    public init?(_ stream: JellyfinStream) {
        guard let index = stream.index, let codec = stream.codec, stream.isExternal != true else { return nil }
        let name = "\(stream.title ?? "") \(stream.displayTitle ?? "")".lowercased()
        self.init(
            id: index, language: stream.language, codec: codec, profile: stream.profile, channels: stream.channels ?? 0, isDefault: stream.isDefault == true,
            isAtmos: stream.isAtmos, isDTSX: stream.audioSpatialFormat == "DTSX" || stream.profile?.lowercased().contains("dts:x") == true,
            isSpecial: ["comment", "kommentar", "audio description", "audiodeskription", "hörfilm"].contains { name.contains($0) }
        )
    }

    private var tongue: String? { language.flatMap(VersionInfo.languageCode) }

    /// - Parameter isLossless: Kommt verlustfreier Ton am Ausgang auch so an? Sonst ist fertiges Dolby besser als umgewandeltes.
    private func quality(isLossless: Bool) -> Int {
        let quality: Int
        if LosslessAudio.isLossless(codec: codec, profile: profile) {
            quality = codec == "truehd" && isAtmos ? 100 : isDTSX ? 98 : 90
        } else {
            quality = switch codec {
            case "eac3": isAtmos ? (isLossless ? 85 : 110) : 60
            case "dts", "dca": profile?.uppercased().contains("DTS-HD") == true ? 58 : 55
            case "ac3": 50
            default: 40
            }
        }
        // Raumklang geht vor: ein verlustfreies Stereo ersetzt kein 5.1.
        return quality + (channels == 0 || channels >= 6 ? 1000 : 0)
    }

    /// Ob beide dieselbe Spur meinen. Server und Player nennen DTS verschieden.
    public func matches(_ other: AudioTrack) -> Bool {
        func name(_ codec: String) -> String { codec == "dca" ? "dts" : codec }
        return id == other.id && name(codec) == name(other.codec) && (tongue == other.tongue || tongue == nil || other.tongue == nil)
    }

    /// Die beste Spur der gewünschten Sprache, notfalls die Standardspur.
    public static func best(language: String, in tracks: [AudioTrack], isLossless: Bool) -> Int? {
        better(than: nil, language: language, in: tracks, isLossless: isLossless) ?? standard(language: language, in: tracks)?.id
    }

    private static func standard(language: String, in tracks: [AudioTrack]) -> AudioTrack? {
        let wanted = language.isEmpty ? nil : VersionInfo.languageCode(language)
        let matching = tracks.filter { !$0.isSpecial && wanted != nil && $0.tongue == wanted }
        let choice = matching.isEmpty ? tracks : matching
        return choice.first(where: \.isDefault) ?? choice.first
    }

    /// Die bessere Spur zu der, die sonst laufen würde. nil, wenn es keine gibt.
    /// - Parameter current: Spur, die ohne Zutun läuft. nil: die Standardspur der gewünschten Sprache.
    /// - Parameter language: gewünschte Sprache, leer: die der laufenden Spur.
    public static func better(than current: Int?, language: String, in tracks: [AudioTrack], isLossless: Bool) -> Int? {
        let spoken = tracks.filter { !$0.isSpecial }
        let base = if let current { tracks.first { $0.id == current } } else { standard(language: language, in: tracks) }
        // Ohne Angabe der Sprache könnte die andere Spur eine andere Sprache sein.
        guard let base, let tongue = base.tongue else { return nil }
        let best = spoken.filter { $0.tongue == tongue }.max {
            ($0.quality(isLossless: isLossless), $0.channels, -$0.id) < ($1.quality(isLossless: isLossless), $1.channels, -$1.id)
        }
        guard let best, best.id != base.id else { return nil }
        let isBetter = base.isSpecial || best.quality(isLossless: isLossless) > base.quality(isLossless: isLossless)
        return isBetter ? best.id : nil
    }
}
