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
}
