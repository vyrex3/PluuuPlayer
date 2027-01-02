import AetherEngine
import AVFoundation
import Foundation
import JellyfinKit
import Observation

/// Hochskalierung auf die Auflösung des Displays. Gilt nur für SDR: HDR und Dolby Vision gibt die
/// Engine immer unverändert aus. Braucht iOS/tvOS 26.
enum Upscaling: String, Codable, CaseIterable, Identifiable {
    case off, lowResolution, fullHD, sharp, anime, animeStrong

    var id: Self { self }

    var title: String {
        switch self {
        case .off: "Aus"
        case .lowResolution: "Bis 720p"
        case .fullHD: "Bis 1080p"
        case .sharp: "Filme und Serien, scharf"
        case .anime: "Anime (Anime4K)"
        case .animeStrong: "Anime, kräftig (Anime4K)"
        }
    }

    var isAnime: Bool { self == .anime || self == .animeStrong }

    func apply(to options: inout LoadOptions) {
        options.upscalesLowResolutionVideo = self != .off
        options.upscalesFullHDVideo = self == .fullHD || self == .sharp
        options.upscaleScaler = isAnime ? .lineArt : self == .sharp ? .lanczos : .automatic
        // Kommt das Gerät nicht hinterher, schaltet die Engine von selbst eine Stufe zurück.
        options.lineArt = LineArtSettings(size: self == .animeStrong ? .medium : .small)
        options.ewaLanczos = self == .sharp ? EWALanczosSettings(filter: .ewaLanczosSharp, sigmoid: true) : nil
    }
}

/// Wie viel vom Film im Voraus geladen wird. Das überbrückt Aussetzer im Netz.
enum BufferSize: String, Codable, CaseIterable, Identifiable {
    case small, normal, large, huge, whole

    /// Den ganzen Film im Voraus laden lohnt sich nur am Apple TV. Handys haben dafür zu wenig Platz.
    static var allCases: [BufferSize] {
        #if os(tvOS)
        return [.small, .normal, .large, .huge, .whole]
        #else
        return [.small, .normal, .large, .huge]
        #endif
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .small: "Klein, etwa 20 Sekunden"
        case .normal: "Normal, etwa 40 Sekunden"
        case .large: "Groß, etwa 3 Minuten"
        case .huge: "Sehr groß, etwa 10 Minuten"
        case .whole: "So viel wie möglich"
        }
    }

    /// Die Engine lädt in Stücken von etwa vier Sekunden und legt sie auf dem Gerät ab. Ist dort wenig Platz, nimmt sie weniger.
    func apply(to options: inout LoadOptions) {
        options.forwardBufferSegments = switch self {
        case .small: 5
        case .normal: nil
        case .large: 45
        // Ab 151 Stücken hebt die Engine ihre Grenze von 2 GB auf. Bei großen 4K-Filmen wären das sonst nur drei Minuten.
        case .huge: 151
        case .whole: Int.max
        }
    }
}

/// Kleine Anzeige über dem Film: Bildformat, Ton, Datenrate.
enum StatsMode: String, Codable, CaseIterable, Identifiable {
    case off, small, full

    var id: Self { self }
    var title: String {
        switch self {
        case .off: "Aus"
        case .small: "Klein"
        case .full: "Ausführlich"
        }
    }

    var next: StatsMode { self == .off ? .small : self == .small ? .full : .off }
}

/// Was unverändert an einen Receiver am HDMI-Anschluss geht. Nur am Apple TV.
enum Passthrough: String, Codable, CaseIterable, Identifiable {
    case off, dolby, dolbyAndDTS

    var id: Self { self }
    var title: String {
        switch self {
        case .off: "Aus"
        case .dolby: "Dolby Digital und Plus"
        case .dolbyAndDTS: "Dolby und DTS-HD"
        }
    }

    func apply(to options: inout LoadOptions) {
        options.audioBitstreamPassthroughCodecs = switch self {
        case .off: []
        case .dolby: [.ac3, .eac3]
        case .dolbyAndDTS: [.ac3, .eac3, .dts, .dtsHD]
        }
        // DTS:X passt nicht immer ganz durch die Leitung, dann setzt der Ton aus. Entpackt bleibt es ohne Verlust und behält die Höhen.
        options.audioBitstreamDecodesDTSX = true
    }
}

extension AudioShape {
    /// Das Gleiche in der Sprache der Engine. 7.1 und Atmos entstehen schon bei der Umwandlung, nicht hier.
    var shaping: AudioShaping {
        AudioShaping(maxChannels: layout == .surround71 ? nil : maxChannels, dialogueGainDB: Double(dialogDecibels), compressor: isNight ? .night : nil, binaural: isForHeadphones)
    }

    /// Was „7.1“ und „Dolby Atmos“ an der Umwandlung ändern.
    func adjust(_ output: AudioOutput) -> AudioOutput {
        var output = output
        switch layout {
        case .surround71: (output.conversion, output.rendersHeightChannels) = (.lossless, false)
        case .atmos: output.rendersHeightChannels = true
        case .automatic, .stereo, .surround51: break
        }
        return output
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
        /// Lautsprecher, Stimmen und Nachtmodus.
        var shape = AudioShape()
        var passthrough = Passthrough.off
        /// Was bei Intro und Rückblick geschieht, und was bei Abspann und Vorschau.
        var intro = SkipMode.button
        var outro = SkipMode.button
        var stats = StatsMode.off
        /// Textfelder öffnen die Tastatur der App statt der des Geräts. Nicht auf dem iPad.
        var usesOwnKeyboard = false
        /// Alles außer dem Original rechnet der Server vorher kleiner.
        var quality = StreamQuality.original
        /// Im Mobilfunk. nil: wie zu Hause.
        var mobileQuality: StreamQuality?
        var buffer = BufferSize.normal
        /// Leer: Standardspur der Datei.
        var audioLanguage = ""
        /// Leer: keine Untertitel.
        var subtitleLanguage = ""
        /// Andere Geräte am selben Server dürfen hier abspielen und steuern.
        var allowsControl = true
        var playsNextEpisode = true
        /// Nach so vielen Folgen hintereinander fragt der Player, ob noch jemand zuschaut. 0: nie.
        var asksAfter = 4
        /// So viele Sekunden springt er nach einer längeren Pause zurück.
        var rewindsAfterPause = 3
        var downloadQuality = DownloadQuality.ask
        var downloadsOnlyOnWifi = true

        static let askSteps = [0, 3, 4, 6, 10], rewindSteps = [0, 3, 5, 10, 20]
        static func askTitle(_ episodes: Int) -> String { episodes == 0 ? "Nie" : "Nach \(episodes) Folgen" }
        static func rewindTitle(_ seconds: Int) -> String { seconds == 0 ? "Aus" : "\(seconds) Sekunden" }
    }

    private static let key = "playerSettings"

    var values: Values {
        didSet {
            Preferences.save(values, Self.key)
            changed?(values)
        }
    }

    /// Der laufende Film soll neue Einstellungen gleich kennen.
    @ObservationIgnored var changed: ((Values) -> Void)?

    init() {
        values = Preferences.load(Self.key, default: Values())
    }
}
