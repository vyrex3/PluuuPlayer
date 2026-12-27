import AetherEngine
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
    /// An: verlustfrei bis 7.1. Aus: Dolby Digital Plus 5.1, das jeder Receiver versteht.
    var isLossless = AudioOutput.losslessByDefault
    /// Höhenkanäle aus TrueHD Atmos und DTS:X. Hat bei solchen Titeln Vorrang vor `isLossless`.
    var rendersHeightChannels = true

    /// Am Apple TV braucht verlustfreier Ton einen Receiver oder eine Soundbar an HDMI/eARC.
    /// Über das ältere ARC käme sonst nur Stereo an, deshalb ist es dort anfangs aus.
    private static var losslessByDefault: Bool {
        #if os(tvOS)
        return false
        #else
        return true
        #endif
    }

    func apply(to options: inout LoadOptions) {
        options.audioBridgeMode = isLossless ? .lossless : .surroundCompat
        options.objectAudioRendering = rendersHeightChannels ? .render(.l714) : .off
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
        /// Leer: Standardspur der Datei.
        var audioLanguage = ""
        /// Leer: keine Untertitel.
        var subtitleLanguage = ""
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
