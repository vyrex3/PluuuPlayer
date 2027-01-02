import Foundation

/// Eine Tonspur oder ein Untertitel. Was die Kennung bedeutet, weiß nur das Gerät, das sie gemeldet hat.
public struct RemoteChoice: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isOn: Bool

    public init(_ id: String, _ name: String, isOn: Bool = false) { (self.id, self.name, self.isOn) = (id, name, isOn) }

    /// Kotlin lässt weg, was dem Üblichen entspricht.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
    }
}

/// Was ein anderer Pluuu Player gerade abspielt, von ihm selbst gemeldet. Der Server weiß vieles davon nicht, vor allem bei Online-Quellen.
/// Dieselben Namen stehen in Kotlin und C#.
public struct RemoteReport: Codable, Equatable, Sendable {
    public struct Part: Codable, Hashable, Sendable {
        public var start: Double
        public var title: String

        public init(start: Double, title: String) { (self.start, self.title) = (start, title) }
    }

    /// Kopf der Nachricht, in der die Meldung reist.
    public static let header = "pluuu-antwort"
    /// Ab dieser Fassung erzählt ein Pluuu Player der Fernbedienung selbst, was bei ihm läuft.
    public static let since = "0.15.2"

    /// Kennung des Geräts und des Titels. Passt eine nicht mehr, gilt die Meldung nicht.
    public var device: String
    public var item: String
    /// Kurz: ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"].
    public var labels: [String] = []
    public var picture: String?
    public var sound: String?
    public var file: String?
    public var way: String?
    public var audio: [RemoteChoice] = []
    public var subtitles: [RemoteChoice] = []
    public var chapters: [Part] = []
    /// Name einer `StreamQuality` und eines `AudioLayout`.
    public var quality: String?
    public var layout: String?
    /// Arten der Hochskalierung, die dieses Gerät kann, und was sie gerade bewirkt. Leer: Es kann keine. Seit `upscalesSince`.
    public var upscaling: [RemoteChoice] = []
    public var upscalingStatus: String?
    public static let upscalesSince = "0.20.0"

    public init(device: String, item: String) { (self.device, self.item) = (device, item) }

    /// Fehlt etwas, weil dort eine andere Fassung läuft, gilt der Rest trotzdem.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        device = try values.decode(String.self, forKey: .device)
        item = try values.decode(String.self, forKey: .item)
        labels = try values.decodeIfPresent([String].self, forKey: .labels) ?? []
        picture = try values.decodeIfPresent(String.self, forKey: .picture)
        sound = try values.decodeIfPresent(String.self, forKey: .sound)
        file = try values.decodeIfPresent(String.self, forKey: .file)
        way = try values.decodeIfPresent(String.self, forKey: .way)
        audio = try values.decodeIfPresent([RemoteChoice].self, forKey: .audio) ?? []
        subtitles = try values.decodeIfPresent([RemoteChoice].self, forKey: .subtitles) ?? []
        chapters = try values.decodeIfPresent([Part].self, forKey: .chapters) ?? []
        quality = try values.decodeIfPresent(String.self, forKey: .quality)
        layout = try values.decodeIfPresent(String.self, forKey: .layout)
        upscaling = try values.decodeIfPresent([RemoteChoice].self, forKey: .upscaling) ?? []
        upscalingStatus = try values.decodeIfPresent(String.self, forKey: .upscalingStatus)
    }

    public var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    public static func read(_ text: String) -> RemoteReport? { try? JSONDecoder().decode(RemoteReport.self, from: Data(text.utf8)) }
}

extension StreamQuality {
    /// So heißt die Stufe in allen drei Fassungen der App.
    public var remoteName: String {
        switch self {
        case .original: "Original"
        case .uhdHigh: "UhdHigh"
        case .uhd: "Uhd"
        case .fullHDHigh: "FullHdHigh"
        case .fullHD: "FullHd"
        case .hd: "Hd"
        case .sd: "Sd"
        case .mini: "Mini"
        }
    }
}

/// Befehle, die nur ein Pluuu Player versteht. Sie reisen im Text einer Nachricht, eigene lässt der Server nicht durch.
public enum PluuuOrder: Equatable, Sendable {
    /// Kopf der Nachricht.
    public static let header = "pluuu-befehl"

    case layout(AudioLayout), quality(StreamQuality), audio(String), subtitles(String)
    /// Kennung aus `RemoteReport.upscaling`. Jede Plattform hat eigene Arten.
    case upscaling(String)
    /// Was läuft bei dir? Die Antwort geht an das Gerät mit dieser Kennung.
    case report(String)

    public var text: String {
        switch self {
        case .layout(let layout): "ton=\(layout.rawValue)"
        case .quality(let quality): "qualitaet=\(quality.remoteName)"
        case .audio(let id): "tonspur=\(id)"
        case .subtitles(let id): "untertitel=\(id)"
        case .upscaling(let id): "hochskalieren=\(id)"
        case .report(let device): "frage=\(device)"
        }
    }

    public static func read(_ text: String) -> PluuuOrder? {
        let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "ton": return AudioLayout(rawValue: parts[1]).map(PluuuOrder.layout)
        case "qualitaet": return StreamQuality.allCases.first { $0.remoteName == parts[1] }.map(PluuuOrder.quality)
        case "tonspur": return .audio(parts[1])
        case "untertitel": return .subtitles(parts[1])
        case "hochskalieren": return .upscaling(parts[1])
        case "frage": return .report(parts[1])
        default: return nil
        }
    }
}

extension JellyfinClient {
    public func order(_ order: PluuuOrder, on device: RemoteDevice) async throws {
        try await command(device, "DisplayMessage", ["Header": PluuuOrder.header, "Text": order.text, "TimeoutMs": "1000"])
    }

    public func answer(_ report: RemoteReport, to device: RemoteDevice) async throws {
        try await command(device, "DisplayMessage", ["Header": RemoteReport.header, "Text": report.text, "TimeoutMs": "1000"])
    }
}

extension RemoteDevice {
    /// Erzählt auf Nachfrage selbst, was dort läuft.
    public var reports: Bool { isPluuu && Self.isAtLeast(applicationVersion, RemoteReport.since) }

    /// „0.9.10“ ist neuer als „0.9.9“.
    static func isAtLeast(_ version: String?, _ wanted: String) -> Bool {
        func parts(_ text: String) -> [Int] { text.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        guard let version else { return false }
        let own = parts(version), needed = parts(wanted)
        for index in 0 ..< max(own.count, needed.count) {
            let difference = (index < own.count ? own[index] : 0) - (index < needed.count ? needed[index] : 0)
            if difference != 0 { return difference > 0 }
        }
        return true
    }
}

/// Alles, was die Fernbedienung über den laufenden Titel zeigt. Am besten weiß es das Gerät selbst (`report`), sonst hilft, was der Server kennt.
/// Fehlt etwas, sagt ein Hinweis, warum. So verschwindet nichts einfach.
public struct RemoteState {
    public let report: RemoteReport?
    /// Die Quelle, die dort läuft. Kennt der Titel ihre Spuren nicht, stehen sie manchmal in der Sitzung.
    public let source: JellyfinMediaSource?
    public let labels: [String]
    public let picture: String?
    public let sound: String?
    public let file: String?
    public let way: String?
    public let audio: [RemoteChoice]
    public let subtitles: [RemoteChoice]
    public let quality: StreamQuality?
    public let layout: AudioLayout?
    /// Warum sich etwas nicht umstellen lässt. nil: Es geht.
    public let audioNote: String?
    public let subtitleNote: String?
    public let layoutNote: String?
    public let qualityNote: String?
    public let upscaling: [RemoteChoice]
    public let upscalingNote: String?

    /// - Parameter details: Der Titel mit allen Angaben, sobald er geladen ist.
    public init(device: RemoteDevice, details: JellyfinItem?, report: RemoteReport?, language: (String?) -> String?) {
        let item = device.nowPlayingItem, state = device.playState
        let told = report.flatMap { $0.device == device.deviceId && $0.item == item?.id ? $0 : nil }
        self.report = told

        let all = details?.mediaSources ?? []
        var source = all.first { $0.id == state?.mediaSourceId } ?? all.first
        if source?.mediaStreams?.isEmpty != false, let streams = item?.mediaStreams, !streams.isEmpty {
            source = source ?? (try? JSONDecoder().decode(JellyfinMediaSource.self, from: Data("{}".utf8)))
            source?.mediaStreams = streams
        }
        self.source = source

        var transcoding: String?
        if state?.playMethod == "Transcode", let change = device.transcodingInfo {
            let parts = [change.isVideoDirect == true ? nil : change.videoCodec?.uppercased(), change.isAudioDirect == true ? nil : change.audioCodec?.uppercased()].compactMap { $0 }
            transcoding = "Umgewandelt" + (parts.isEmpty ? "" : ": " + parts.joined(separator: ", "))
        }

        if let known = told?.labels, !known.isEmpty {
            labels = known
        } else {
            labels = (source.map { MediaBadges.line(for: $0, audioIndex: state?.audioStreamIndex) } ?? []) + [transcoding].compactMap { $0 }
        }
        let info = source.map { VersionInfo($0) }
        let container = source?.container?.split(separator: ",").first?.uppercased()
        picture = told?.picture ?? Self.words([info?.resolution, info?.dynamicRange.first, source?.videoStream?.codec?.uppercased()])
        file = told?.file ?? Self.words([info?.release, container, MediaBadges.megabits(source?.totalBitrate)])
        if let known = told?.way {
            way = known
        } else if state?.playMethod == "Transcode" {
            way = transcoding?.replacingOccurrences(of: "Umgewandelt", with: "Vom Server umgewandelt")
        } else {
            way = state?.playMethod == nil ? nil : "Original"
        }

        let sounds = source?.audioStreams ?? []
        let active = sounds.firstIndex { state?.audioStreamIndex != nil && $0.index == state?.audioStreamIndex } ?? sounds.firstIndex { $0.isDefault == true } ?? 0
        let audio = told?.audio ?? sounds.enumerated().map { RemoteChoice("\($1.index ?? 0)", Self.name($1, language), isOn: $0 == active) }
        self.audio = audio
        let texts = source?.subtitleStreams ?? [], chosen = state?.subtitleStreamIndex ?? -1
        var subtitles = texts.map { RemoteChoice("\($0.index ?? 0)", $0.displayTitle ?? language($0.language) ?? "Untertitel", isOn: $0.index == chosen) }
        if !subtitles.isEmpty { subtitles.insert(RemoteChoice("-1", "Aus", isOn: chosen < 0), at: 0) }
        self.subtitles = told?.subtitles ?? subtitles
        sound = told?.sound ?? audio.first { $0.isOn }?.name

        quality = StreamQuality.allCases.first { $0.remoteName == told?.quality }
        layout = told?.layout.flatMap { AudioLayout(rawValue: $0) }

        let fixed = "Dieses Gerät lässt sich nicht umstellen."
        audioNote = audio.isEmpty ? "Zu diesem Titel sind keine Tonspuren bekannt." : told == nil && !device.can("SetAudioStreamIndex") ? fixed : nil
        subtitleNote = self.subtitles.isEmpty ? "Dieser Titel hat keine Untertitel." : told == nil && !device.can("SetSubtitleStreamIndex") ? fixed : nil
        layoutNote = Self.needs("0.15.0", device)
        qualityNote = Self.needs(RemoteReport.since, device)
        let upscaling = told?.upscaling ?? []
        self.upscaling = upscaling
        upscalingNote = Self.needs(RemoteReport.upscalesSince, device)
            ?? (told == nil ? "Das Gerät hat noch nicht geantwortet." : upscaling.isEmpty ? "Dieses Gerät kann nicht hochskalieren." : nil)
    }

    private static func needs(_ version: String, _ device: RemoteDevice) -> String? {
        guard device.isPluuu else { return "Geht nur, wenn dort Pluuu Player läuft." }
        return RemoteDevice.isAtLeast(device.applicationVersion, version) ? nil : "Braucht dort Pluuu Player \(version), es läuft \(device.applicationVersion ?? "eine ältere Fassung")."
    }

    /// Kapitel vom Server mit ihren Bildern, sonst die vom Gerät, sonst feste Schritte zum Springen.
    public func chapters(_ known: [Chapter], duration: Double) -> [Chapter] {
        if !known.isEmpty { return known }
        if let parts = report?.chapters, !parts.isEmpty { return parts.map { Chapter(start: $0.start, title: $0.title) } }
        return Chapters.sections(duration: duration)
    }

    private static func words(_ parts: [String?]) -> String? {
        let text = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    private static func name(_ stream: JellyfinStream, _ language: (String?) -> String?) -> String {
        words([language(stream.language) ?? stream.title ?? "Tonspur", MediaBadges.sound(stream)]) ?? "Tonspur"
    }
}
