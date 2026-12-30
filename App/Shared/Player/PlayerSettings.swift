import AetherEngine
import AVFoundation
import Foundation
import JellyfinKit
import Observation

/// Hochskalierung auf die Auflösung des Displays. Gilt nur für SDR: HDR und Dolby Vision gibt die
/// Engine immer unverändert aus. Braucht iOS/tvOS 26.
enum Upscaling: String, Codable, CaseIterable, Identifiable {
    case off, lowResolution, fullHD, anime

    var id: Self { self }

    var title: String {
        switch self {
        case .off: "Aus"
        case .lowResolution: "Bis 720p"
        case .fullHD: "Bis 1080p"
        case .anime: "Anime (Anime4K)"
        }
    }

    func apply(to options: inout LoadOptions) {
        options.upscalesLowResolutionVideo = self != .off
        options.upscalesFullHDVideo = self == .fullHD
        options.upscaleScaler = self == .anime ? .lineArt : .automatic
    }
}

/// Wie viel vom Film im Voraus geladen wird. Das überbrückt Aussetzer im Netz.
enum BufferSize: String, Codable, CaseIterable, Identifiable {
    case small, normal, large, huge

    var id: Self { self }

    var title: String {
        switch self {
        case .small: "Klein, etwa 20 Sekunden"
        case .normal: "Normal, etwa 40 Sekunden"
        case .large: "Groß, etwa 3 Minuten"
        case .huge: "Sehr groß, etwa 10 Minuten"
        }
    }

    /// Die Engine lädt in Stücken von etwa vier Sekunden und legt sie auf dem Gerät ab. Ist dort wenig Platz, nimmt sie weniger.
    func apply(to options: inout LoadOptions) {
        options.forwardBufferSegments = switch self {
        case .small: 5
        case .normal: nil
        case .large: 45
        case .huge: 150
        }
    }
}

/// Wann vor dem Abspielen nach der Fassung gefragt wird.
enum SourceChoice: String, Codable, CaseIterable, Identifiable {
    case always, whenSeveral, never

    var id: Self { self }

    var title: String {
        switch self {
        case .always: "Immer"
        case .whenSeveral: "Bei mehreren"
        case .never: "Nie"
        }
    }
}

/// Welche Fassung ein Download nimmt, wenn der Server mehrere kennt.
enum DownloadQuality: String, Codable, CaseIterable, Identifiable {
    case ask, best, fullHD, small

    var id: Self { self }

    var title: String {
        switch self {
        case .ask: "Jedes Mal fragen"
        case .best: "Beste Qualität"
        case .fullHD: "Bis 1080p"
        case .small: "Kleinste Datei"
        }
    }

    /// Bei einer ganzen Staffel fragt die App nicht für jede Folge einzeln.
    var seasonTitle: String { self == .ask ? DownloadQuality.fullHD.title : title }

    func pick(from versions: [JellyfinMediaSource]) -> JellyfinMediaSource? {
        func size(_ source: JellyfinMediaSource) -> Int64 { source.size ?? 0 }
        switch self {
        case .best:
            return versions.max { size($0) < size($1) }
        case .small:
            return versions.filter { size($0) > 0 }.min { size($0) < size($1) } ?? versions.last
        case .ask, .fullHD:
            for resolution in ["1080p", "720p"] {
                if let match = versions.first(where: { VersionInfo($0).resolution == resolution }) { return match }
            }
            return versions.first
        }
    }
}

/// Einstellungen im Speicher des Geräts.
enum Preferences {
    /// Fehlen gespeicherten Werten neue Felder, kommen diese aus `default`. So überstehen sie jedes Update.
    static func load<Value: Codable>(_ key: String, default fallback: Value) -> Value {
        guard let saved = UserDefaults.standard.data(forKey: key).flatMap(object),
              let base = (try? JSONEncoder().encode(fallback)).flatMap(object),
              let data = try? JSONSerialization.data(withJSONObject: base.merging(saved) { _, new in new })
        else { return fallback }
        return (try? JSONDecoder().decode(Value.self, from: data)) ?? fallback
    }

    static func save(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func object(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// Wie der Player Tonspuren ausgibt, die Apple nicht selbst abspielt (TrueHD, DTS, DTS-HD).
struct AudioOutput: Codable, Equatable {
    var conversion = AudioConversion.automatic
    /// Höhenkanäle aus TrueHD Atmos und DTS:X.
    var rendersHeightChannels = true

    init() {}

    private enum CodingKeys: String, CodingKey { case conversion, rendersHeightChannels, isLossless }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        rendersHeightChannels = try values.decodeIfPresent(Bool.self, forKey: .rendersHeightChannels) ?? true
        if let saved = try values.decodeIfPresent(AudioConversion.self, forKey: .conversion) {
            conversion = saved
        } else if let wasLossless = try values.decodeIfPresent(Bool.self, forKey: .isLossless) {
            // Bis 0.12.0 gab es nur an und aus. Wer damals etwas anderes als die Vorgabe gewählt hat, behält es.
            #if os(tvOS)
            conversion = wasLossless ? .lossless : .automatic
            #else
            conversion = wasLossless ? .automatic : .dolby
            #endif
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(conversion, forKey: .conversion)
        try values.encode(rendersHeightChannels, forKey: .rendersHeightChannels)
    }

    func plan(for route: AudioRoute) -> AudioPlan { AudioPlan(conversion, wantsHeights: rendersHeightChannels, route: route) }
}

extension AudioConversion {
    var title: String {
        switch self {
        case .automatic: "Automatisch"
        case .lossless: "PCM, ohne Verlust"
        case .dolby: "Dolby Digital Plus 5.1"
        }
    }
}

extension AudioPlan {
    func apply(to options: inout LoadOptions) {
        options.audioBridgeMode = isLossless ? .lossless : .surroundCompat
        options.objectAudioRendering = rendersHeights ? .render(.l714) : .off
    }
}

extension AudioRoute {
    /// Was das System gerade meldet. Am Apple TV steht die Zahl der Kanäle manchmal erst fest, wenn der Ton läuft.
    static var current: AudioRoute {
        let session = AVAudioSession.sharedInstance(), ports = session.currentRoute.outputs.map(\.portType)
        let kind: Kind = ports.contains(.HDMI) ? .hdmi : ports.contains(.airPlay) ? .airPlay : .other
        #if os(tvOS)
        // Ein Apple TV hat keine eigenen Lautsprecher. Nennt er nichts, ist es HDMI.
        return AudioRoute(kind: ports.isEmpty ? .hdmi : kind, channels: session.maximumOutputNumberOfChannels)
        #else
        return AudioRoute(kind: kind, channels: session.maximumOutputNumberOfChannels)
        #endif
    }
}

@MainActor
@Observable
final class PlayerSettings {
    struct Values: Codable {
        var sourceChoice = SourceChoice.whenSeveral
        var upscaling = Upscaling.lowResolution
        /// Wählt für Titel mit dem Genre "Anime" automatisch Anime4K.
        var detectsAnime = true
        var audioOutput = AudioOutput()
        /// Alles außer dem Original rechnet der Server vorher kleiner.
        var quality = StreamQuality.original
        var buffer = BufferSize.normal
        /// Leer: Standardspur der Datei.
        var audioLanguage = ""
        /// Leer: keine Untertitel.
        var subtitleLanguage = ""
        /// Andere Geräte am selben Server dürfen hier abspielen und steuern.
        var allowsControl = true
        var playsNextEpisode = true
        var downloadQuality = DownloadQuality.ask
        var downloadsOnlyOnWifi = true
    }

    private static let key = "playerSettings"

    var values: Values {
        didSet {
            Preferences.save(values, Self.key)
        }
    }

    init() {
        values = Preferences.load(Self.key, default: Values())
    }
}
