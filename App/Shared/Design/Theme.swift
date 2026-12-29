import SwiftUI
import UIKit

/// Farbe, die sich speichern und auf Lesbarkeit prüfen lässt.
struct RGB: Codable, Hashable {
    var red: Double
    var green: Double
    var blue: Double

    init(_ hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        // Der Farbwähler liefert auch Farben außerhalb von sRGB.
        self.red = min(max(Double(red), 0), 1)
        self.green = min(max(Double(green), 0), 1)
        self.blue = min(max(Double(blue), 0), 1)
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// Helligkeit nach WCAG, 0 = schwarz, 1 = weiß.
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Ab diesem Wert hat schwarzer Text mehr Kontrast als weißer.
    var isDark: Bool { luminance < 0.18 }
    /// Schwarz oder Weiß, je nachdem, was auf dieser Farbe besser lesbar ist.
    var text: Color { isDark ? .white : Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18) }
}

struct AppTheme: Codable, Equatable {
    struct Palette: Codable, Hashable {
        var background: RGB
        /// Flächen wie Textfelder, Listenzeilen und Kästen.
        var surface: RGB
        /// Wichtige Knöpfe, Regler und Auswahl.
        var accent: RGB
        /// Überschriften und Aufkleber.
        var highlight: RGB
    }

    enum ButtonShape: String, Codable, CaseIterable, Identifiable {
        case bubble, rounded, angular, slanted, cut, wobbly

        var id: Self { self }

        var title: String {
            switch self {
            case .bubble: "Blase"
            case .rounded: "Rund"
            case .angular: "Eckig"
            case .slanted: "Schräg"
            case .cut: "Abgeschnitten"
            case .wobbly: "Krumm"
            }
        }

        var shape: AnyShape {
            switch self {
            case .bubble: AnyShape(Capsule())
            case .rounded: AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            case .angular: AnyShape(RoundedRectangle(cornerRadius: 3))
            case .slanted: AnyShape(SlantedShape())
            case .cut: AnyShape(CutCornerShape(cut: 12))
            case .wobbly: AnyShape(WobblyShape())
            }
        }
    }

    enum ButtonLook: String, Codable, CaseIterable, Identifiable {
        case comic, flat, outline, glow, glass

        var id: Self { self }

        var title: String {
            switch self {
            case .comic: "Comic"
            case .flat: "Flach"
            case .outline: "Kontur"
            case .glow: "Leuchtend"
            case .glass: "Glas"
            }
        }
    }

    enum Pattern: String, Codable, CaseIterable, Identifiable {
        case dots, stripes, petals, speedLines, grid, glow, stars, webs, sprinkles, blobs, paper, circuit, none

        var id: Self { self }

        var title: String {
            switch self {
            case .dots: "Punkte"
            case .stripes: "Streifen"
            case .petals: "Kirschblüten"
            case .speedLines: "Speedlines"
            case .grid: "Neon-Gitter"
            case .glow: "Lichtschein"
            case .stars: "Sterne"
            case .webs: "Spinnweben"
            case .sprinkles: "Streusel"
            case .blobs: "Farbwolken"
            case .paper: "Papier"
            case .circuit: "Leiterbahnen"
            case .none: "Keins"
            }
        }
    }

    /// Was sich im Hintergrund bewegt.
    enum Motion: String, Codable, CaseIterable, Identifiable {
        case auto, off, stars, petals, confetti, bubbles, snow, embers, bats, doodles, data, grid, clouds, stripes, speedLines, spotlight

        var id: Self { self }

        var title: String {
            switch self {
            case .auto: "Passend zum Stil"
            case .off: "Aus"
            case .stars: "Sternenhimmel"
            case .petals: "Blütenregen"
            case .confetti: "Konfetti"
            case .bubbles: "Blasen"
            case .snow: "Schnee"
            case .embers: "Funken"
            case .bats: "Fledermäuse"
            case .doodles: "Kritzeleien"
            case .data: "Datenstrom"
            case .grid: "Neon-Fahrt"
            case .clouds: "Farbwolken"
            case .stripes: "Streifen"
            case .speedLines: "Speedlines"
            case .spotlight: "Scheinwerfer"
            }
        }

        /// Zeichnet die Bewegung dasselbe wie das Muster, bleibt das unbewegte weg.
        func replaces(_ pattern: Pattern) -> Bool {
            switch (self, pattern) {
            case (.grid, .grid), (.stripes, .stripes), (.clouds, .blobs): true
            default: false
            }
        }
    }

    enum Level: String, Codable, CaseIterable, Identifiable {
        case low, medium, high

        var id: Self { self }
        var factor: Double { self == .low ? 0.5 : self == .medium ? 1 : 1.9 }
        var speedTitle: String { self == .low ? "Langsam" : self == .medium ? "Normal" : "Schnell" }
        var amountTitle: String { self == .low ? "Wenig" : self == .medium ? "Normal" : "Viel" }
    }

    var motion = Motion.auto
    var motionSpeed = Level.medium
    var motionAmount = Level.medium
    /// Auftritte von Seiten und Kacheln, unabhängig vom Hintergrund.
    var liveliness = Liveliness.full

    var activeMotion: Motion {
        guard motion == .auto else { return motion }
        if style.isQuiet { return .off }
        return switch pattern {
        case .dots: .bubbles
        case .stripes: .stripes
        case .petals: .petals
        case .speedLines: .speedLines
        case .grid: .grid
        case .glow: .spotlight
        case .stars: .stars
        case .webs: .bats
        case .sprinkles: .confetti
        case .blobs, .none: .clouds
        case .paper: .doodles
        case .circuit: .data
        }
    }

    var style = AppStyle.cartoon
    var palette: Palette
    var buttonShape = ButtonShape.bubble
    var buttonLook = ButtonLook.comic
    var pattern = Pattern.dots
    var hasThickOutlines = true

    /// Dunkle Tinte für Konturen. Auf fast schwarzem Grund wäre sie unsichtbar, dort leuchtet die Akzentfarbe.
    var outline: Color {
        if style.isQuiet { return palette.background.text.opacity(0.28) }
        return palette.background.luminance < 0.02 ? palette.accent.color : Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18)
    }

    var outlineWidth: CGFloat { hasThickOutlines ? 3 : 1 }
    /// Versatz des harten Schattens.
    var depth: CGFloat { hasThickOutlines ? 4 : 2 }
    var colorScheme: ColorScheme { palette.background.isDark ? .dark : .light }
}

extension AppTheme {
    /// Fertig abgestimmtes Design für einen Stil. Danach lässt sich alles einzeln ändern.
    static func standard(for style: AppStyle) -> AppTheme {
        let spec = style.spec
        return AppTheme(
            style: style, palette: palette(spec.palette), buttonShape: spec.buttonShape, buttonLook: spec.buttonLook,
            pattern: spec.pattern, hasThickOutlines: spec.hasThickOutlines
        )
    }

    /// Wechselt den Stil und behält, wie stark sich der Hintergrund bewegen soll.
    func switched(to style: AppStyle) -> AppTheme {
        var theme = AppTheme.standard(for: style)
        theme.motionSpeed = motionSpeed
        theme.motionAmount = motionAmount
        theme.liveliness = liveliness
        if motion == .off { theme.motion = .off }
        return theme
    }

    struct Preset: Identifiable {
        let name: String
        let palette: Palette
        var id: String { name }

        init(_ name: String, _ background: UInt32, _ surface: UInt32, _ accent: UInt32, _ highlight: UInt32) {
            self.name = name
            palette = Palette(
                background: RGB(background), surface: RGB(surface), accent: RGB(accent), highlight: RGB(highlight)
            )
        }
    }

    static let pluuu = AppTheme(palette: presets[0].palette)

    private static func palette(_ name: String) -> Palette {
        (presets.first { $0.name == name } ?? presets[0]).palette
    }

    static let presets = [
        Preset("Pluuu", 0x5A2DD6, 0x7444E8, 0xFFD23F, 0xFF7AB6),
        Preset("Kaugummi", 0xFFC2E2, 0xFFFFFF, 0xE8207A, 0x5CE1E6),
        Preset("Popcorn", 0xFFF1D0, 0xFFFFFF, 0xD62839, 0xFFC300),
        Preset("Ozean", 0x0B5F9A, 0x1577B8, 0xFFE066, 0x7CF5D6),
        Preset("Dschungel", 0x1B6B36, 0x27803F, 0xFFB703, 0xC6F16D),
        Preset("Sakura", 0x2A1533, 0x43224F, 0xFF6FA8, 0xFFC4DD),
        Preset("Shonen", 0x101C3D, 0x1D2F60, 0xFF7A1A, 0xFFD60A),
        Preset("Graphit", 0x101114, 0x1E2026, 0x4C9BFF, 0xE8EAEE),
        Preset("Dunkel", 0x15161A, 0x23252B, 0xF1F2F4, 0xA9AFBA),
        Preset("Tiefschwarz", 0x000000, 0x0C0C0F, 0xD5D8DE, 0x858B96),
        Preset("Papier", 0xF4F5F7, 0xFFFFFF, 0x0A63E0, 0x1C1D21),
        Preset("Arcade", 0x120826, 0x24104A, 0xFF3FA4, 0x2DE2FF),
        Preset("Samt", 0x1C0A0E, 0x33141B, 0xE0B84C, 0xF3DFA8),
        Preset("Mitternacht", 0x0B0D1A, 0x1B1F3B, 0x4DE1FF, 0xFF6BDE),
        Preset("Tinte", 0xF1F0EC, 0xFFFFFF, 0x17171C, 0xE5383B),
        Preset("Eisblau", 0x123B66, 0x2A5F94, 0x8FE3FF, 0xFFC4EA),
        Preset("Neon City", 0x0B0C14, 0x1A1D2B, 0xFCEE0A, 0x00E5FF),
        Preset("Weltall", 0x0A0F2C, 0x17204D, 0xFF8A3D, 0x7FB2FF),
        Preset("Gruft", 0x140F1F, 0x261B38, 0x8BE04E, 0xFF7A1A),
        Preset("Zuckerwatte", 0xFFD9EC, 0xFFFFFF, 0xC42579, 0x5CE1E6),
        Preset("Skizzenblock", 0xFFFBEF, 0xFFFFFF, 0x2F5DFF, 0xFFE066),
        Preset("Lava", 0x2B0B0B, 0x4A1414, 0xFF6B1A, 0xFFC23D),
        Preset("Minze", 0xD4F5E4, 0xFFFFFF, 0x0B7F57, 0xFF9BB3),
        Preset("Lavendel", 0x3A2E5F, 0x51437F, 0xC9A7FF, 0xFFD6F2),
        Preset("Abendrot", 0x4A1942, 0x6B2A5B, 0xFFA04D, 0xFF8FA8),
    ]
}

extension EnvironmentValues {
    @Entry var theme = AppTheme.pluuu
}

@MainActor
@Observable
final class DesignStore {
    var theme: AppTheme { didSet { Preferences.save(theme, "theme") } }
    var player: PlayerLook { didSet { Preferences.save(player, "playerLook") } }
    var mascot: MascotLook { didSet { Preferences.save(mascot, "mascot") } }

    init() {
        theme = Preferences.load("theme", default: .pluuu)
        player = Preferences.load("playerLook", default: PlayerLook())
        mascot = Preferences.load("mascot", default: MascotLook())
    }
}
