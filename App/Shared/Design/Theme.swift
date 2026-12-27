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

/// Grundstil der App. Bestimmt Schrift, Rahmen, Überschriften und die passende Vorauswahl für alles andere.
enum AppStyle: String, Codable, CaseIterable, Identifiable {
    case cartoon, anime, modern, retro, cinema

    var id: Self { self }

    var title: String {
        switch self {
        case .cartoon: "Cartoon"
        case .anime: "Anime"
        case .modern: "Modern"
        case .retro: "Retro"
        case .cinema: "Kino"
        }
    }

    var symbol: String {
        switch self {
        case .cartoon: "face.smiling.inverse"
        case .anime: "sparkles"
        case .modern: "square.on.circle"
        case .retro: "gamecontroller.fill"
        case .cinema: "theatermasks.fill"
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .cartoon: .rounded
        case .anime, .modern: .default
        case .retro: .monospaced
        case .cinema: .serif
        }
    }

    /// Verspielte Stile zeigen das Maskottchen, die anderen ein schlichtes Symbol.
    var showsMascot: Bool { self == .cartoon || self == .anime || self == .retro }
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
        case bubble, rounded, angular, slanted

        var id: Self { self }

        var title: String {
            switch self {
            case .bubble: "Blase"
            case .rounded: "Rund"
            case .angular: "Eckig"
            case .slanted: "Schräg"
            }
        }

        var shape: AnyShape {
            switch self {
            case .bubble: AnyShape(Capsule())
            case .rounded: AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            case .angular: AnyShape(RoundedRectangle(cornerRadius: 3))
            case .slanted: AnyShape(SlantedShape())
            }
        }
    }

    enum ButtonLook: String, Codable, CaseIterable, Identifiable {
        case comic, flat, outline, glow

        var id: Self { self }

        var title: String {
            switch self {
            case .comic: "Comic"
            case .flat: "Flach"
            case .outline: "Kontur"
            case .glow: "Leuchtend"
            }
        }
    }

    enum Pattern: String, Codable, CaseIterable, Identifiable {
        case dots, stripes, petals, speedLines, grid, glow, none

        var id: Self { self }

        var title: String {
            switch self {
            case .dots: "Punkte"
            case .stripes: "Streifen"
            case .petals: "Kirschblüten"
            case .speedLines: "Speedlines"
            case .grid: "Neon-Gitter"
            case .glow: "Lichtschein"
            case .none: "Keins"
            }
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
        palette.background.luminance < 0.02 ? palette.accent.color : Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18)
    }

    var outlineWidth: CGFloat { hasThickOutlines ? 3 : 1 }
    /// Versatz des harten Schattens.
    var depth: CGFloat { hasThickOutlines ? 4 : 2 }
    var colorScheme: ColorScheme { palette.background.isDark ? .dark : .light }
}

extension AppTheme {
    /// Gespeicherte Designs aus älteren Versionen kennen neue Felder noch nicht und behalten den Rest.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(palette: try values.decode(Palette.self, forKey: .palette))
        style = (try? values.decode(AppStyle.self, forKey: .style)) ?? style
        buttonShape = (try? values.decode(ButtonShape.self, forKey: .buttonShape)) ?? buttonShape
        buttonLook = (try? values.decode(ButtonLook.self, forKey: .buttonLook)) ?? buttonLook
        pattern = (try? values.decode(Pattern.self, forKey: .pattern)) ?? pattern
        hasThickOutlines = (try? values.decode(Bool.self, forKey: .hasThickOutlines)) ?? hasThickOutlines
    }

    /// Fertig abgestimmtes Design für einen Stil. Danach lässt sich alles einzeln ändern.
    static func standard(for style: AppStyle) -> AppTheme {
        switch style {
        case .cartoon:
            pluuu
        case .anime:
            AppTheme(style: .anime, palette: palette("Sakura"), buttonShape: .slanted, buttonLook: .glow, pattern: .petals, hasThickOutlines: false)
        case .modern:
            AppTheme(style: .modern, palette: palette("Graphit"), buttonShape: .rounded, buttonLook: .flat, pattern: .none, hasThickOutlines: false)
        case .retro:
            AppTheme(style: .retro, palette: palette("Arcade"), buttonShape: .angular, buttonLook: .outline, pattern: .grid, hasThickOutlines: true)
        case .cinema:
            AppTheme(style: .cinema, palette: palette("Samt"), buttonShape: .angular, buttonLook: .flat, pattern: .glow, hasThickOutlines: false)
        }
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
        Preset("Papier", 0xF4F5F7, 0xFFFFFF, 0x0A63E0, 0x1C1D21),
        Preset("Arcade", 0x120826, 0x24104A, 0xFF3FA4, 0x2DE2FF),
        Preset("Samt", 0x1C0A0E, 0x33141B, 0xE0B84C, 0xF3DFA8),
        Preset("Mitternacht", 0x0B0D1A, 0x1B1F3B, 0x4DE1FF, 0xFF6BDE),
    ]
}

extension EnvironmentValues {
    @Entry var theme = AppTheme.pluuu
}

@MainActor
@Observable
final class DesignStore {
    var theme: AppTheme { didSet { Self.save(theme, "theme") } }
    var player: PlayerLook { didSet { Self.save(player, "playerLook") } }

    init() {
        theme = Self.load("theme") ?? .pluuu
        player = Self.load("playerLook") ?? PlayerLook()
    }

    private static func load<Value: Decodable>(_ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private static func save(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
