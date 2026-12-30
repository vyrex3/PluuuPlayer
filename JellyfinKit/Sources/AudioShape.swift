import Foundation

/// Auf welche Lautsprecher der Ton kommt. Die Namen sind in allen Fassungen gleich, denn die Fernbedienung schickt sie.
public enum AudioLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic = "Automatic", stereo = "Stereo", surround51 = "Surround51", surround71 = "Surround71", atmos = "Atmos"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .automatic: "Automatisch"
        case .stereo: "Stereo 2.0"
        case .surround51: "5.1"
        case .surround71: "7.1"
        case .atmos: "Dolby Atmos"
        }
    }

    /// Die gewünschte Tonausgabe, falls die Nachricht eines anderen Pluuu Players danach fragt.
    public static func order(_ text: String) -> AudioLayout? { text.hasPrefix("ton=") ? AudioLayout(rawValue: String(text.dropFirst(4))) : nil }
}

/// Was der Player am Ton ändert. Dafür muss er ihn selbst umwandeln, Dolby und DTS gehen dann nicht mehr unverändert hinaus.
public struct AudioShape: Codable, Hashable, Sendable {
    public var layout = AudioLayout.automatic
    /// Macht Stimmen lauter, in Dezibel.
    public var dialogDecibels = 0
    /// Laute Stellen leiser, leise Stellen lauter.
    public var isNight = false
    /// Raumklang für Kopfhörer.
    public var isForHeadphones = false

    public init(layout: AudioLayout = .automatic, dialogDecibels: Int = 0, isNight: Bool = false, isForHeadphones: Bool = false) {
        self.layout = layout
        self.dialogDecibels = dialogDecibels
        self.isNight = isNight
        self.isForHeadphones = isForHeadphones
    }

    public static let dialogSteps = [0, 3, 6, 9]
    public static func dialogTitle(_ decibels: Int) -> String { decibels == 0 ? "Aus" : "+\(decibels) dB" }

    /// Höchstzahl der Kanäle, die hinausgehen. nil: so viele, wie die Tonspur hat.
    public var maxChannels: Int? {
        switch layout {
        case .stereo: 2
        case .surround51: 6
        case .surround71: 8
        case .automatic, .atmos: nil
        }
    }

    public var isActive: Bool { self != AudioShape() && self != AudioShape(layout: .atmos) }
}
