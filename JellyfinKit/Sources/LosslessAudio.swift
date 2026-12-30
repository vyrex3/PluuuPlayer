import Foundation

/// Beurteilt, ob beim Hörer wirklich verlustfreier Ton ankommt. Dafür müssen die Tonspur selbst und
/// der Weg durch den Player verlustfrei sein.
public enum LosslessAudio {
    public enum State: Sendable {
        case active
        /// Die Tonspur liegt schon in der Datei komprimiert vor.
        case sourceIsLossy
        /// Der Player wandelt eine verlustfreie Spur in Dolby Digital Plus um.
        case convertedToDolby
        /// Statt des originalen 7.1 kommt die berechnete Fassung mit Höhenkanälen.
        case heightChannels
    }

    public static func isLossless(codec: String, profile: String?) -> Bool {
        let codec = codec.lowercased()
        switch codec {
        case "truehd", "mlp", "flac", "alac", "wmalossless":
            return true
        case "dts", "dca":
            // Nur DTS-HD Master Audio ist verlustfrei. DTS und DTS-HD High Resolution sind es nicht.
            return profile?.uppercased().contains("DTS-HD MA") == true
        case "pcm_alaw", "pcm_mulaw":
            return false
        default:
            return codec.hasPrefix("pcm_")
        }
    }

    /// - Parameter pipeline: Beschreibung des Tonwegs von AetherEngine, etwa "TRUEHD → FLAC bridge".
    ///   Der Wortlaut gehört zur fest eingestellten Version in project.yml. Bei einem Update mitprüfen.
    public static func state(codec: String, profile: String?, pipeline: String) -> State {
        guard isLossless(codec: codec, profile: profile) else { return .sourceIsLossy }
        if pipeline.contains("Atmos →") || pipeline.hasPrefix("DTS:X →") { return .heightChannels }
        return pipeline.contains("EAC3") ? .convertedToDolby : .active
    }

    /// Ob im Player „Lossless“ steht. Auch der Raumklang mit Höhenkanälen zählt dazu, solange er als PCM hinausgeht und nichts mehr zusammengepresst wird.
    public static func isShown(_ state: State?, pipeline: String) -> Bool {
        switch state {
        case .active: true
        case .heightChannels: pipeline.contains("PCM")
        case .sourceIsLossy, .convertedToDolby, nil: false
        }
    }
}

/// Was gerade zu hören ist: das Format der Tonspur und das, was wirklich an die Lautsprecher geht.
public struct AudioFormat: Equatable, Sendable {
    public let source: String
    public let output: String

    /// "Dolby Atmos" oder, wenn der Player umwandelt, "DTS-HD MA → PCM".
    public var label: String { source == output ? source : "\(source) → \(output)" }

    /// - Parameter pipeline: siehe `LosslessAudio.state`.
    public init(codec: String, profile: String?, isAtmos: Bool, isDTSX: Bool, pipeline: String) {
        let profile = (profile ?? "").lowercased()
        // Die Engine nennt den Weg des Tons, zum Beispiel „Stream-copy (EAC3+JOC Atmos)“. Auch daran ist Atmos zu erkennen.
        let hasAtmos = isAtmos || profile.contains("atmos") || pipeline.contains("Atmos")
        source = switch codec.lowercased() {
        case "truehd": hasAtmos ? "TrueHD Atmos" : "Dolby TrueHD"
        case "eac3": hasAtmos ? "Dolby Atmos" : "Dolby Digital+"
        case "ac3": "Dolby Digital"
        case "dts", "dca":
            if isDTSX || profile.contains("dts:x") { "DTS:X" }
            else if profile.contains("dts-hd ma") { "DTS-HD MA" }
            else if profile.contains("dts-hd") { "DTS-HD" }
            else { "DTS" }
        case let other where other.hasPrefix("pcm_"): "PCM"
        case let other: other.uppercased()
        }

        if pipeline.contains("Atmos →") || pipeline.hasPrefix("DTS:X →") {
            output = pipeline.contains("7.1.4") ? "Raumklang 7.1.4" : "Raumklang"
        } else if pipeline.contains("EAC3 bridge") {
            output = "Dolby Digital+"
        } else if pipeline.contains("bridge") || pipeline.contains("CoreAudio") {
            output = "PCM"
        } else {
            output = source
        }
    }
}
