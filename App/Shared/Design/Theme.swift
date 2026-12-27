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
        case bubble, rounded, angular

        var id: Self { self }

        var title: String {
            switch self {
            case .bubble: "Blase"
            case .rounded: "Rund"
            case .angular: "Eckig"
            }
        }

        var shape: AnyShape {
            switch self {
            case .bubble: AnyShape(Capsule())
            case .rounded: AnyShape(RoundedRectangle(cornerRadius: 14))
            case .angular: AnyShape(RoundedRectangle(cornerRadius: 3))
            }
        }
    }

    enum ButtonLook: String, Codable, CaseIterable, Identifiable {
        case comic, flat, outline

        var id: Self { self }

        var title: String {
            switch self {
            case .comic: "Comic"
            case .flat: "Flach"
            case .outline: "Kontur"
            }
        }
    }

    enum Pattern: String, Codable, CaseIterable, Identifiable {
        case dots, stripes, none

        var id: Self { self }

        var title: String {
            switch self {
            case .dots: "Punkte"
            case .stripes: "Streifen"
            case .none: "Keins"
            }
        }
    }

    var palette: Palette
    var buttonShape = ButtonShape.bubble
    var buttonLook = ButtonLook.comic
    var pattern = Pattern.dots
    var hasThickOutlines = true

    /// Farbe der Comic-Konturen. Auf fast schwarzem Grund wären dunkle Linien unsichtbar.
    var outline: Color {
        palette.background.luminance < 0.02 ? palette.accent.color : Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18)
    }

    var outlineWidth: CGFloat { hasThickOutlines ? 3 : 1 }
    /// Versatz des harten Schattens.
    var depth: CGFloat { hasThickOutlines ? 4 : 0 }
    var colorScheme: ColorScheme { palette.background.isDark ? .dark : .light }
}

extension AppTheme {
    struct Preset: Identifiable {
        let name: String
        let palette: Palette
        var id: String { name }
    }

    static let pluuu = AppTheme(palette: presets[0].palette)

    static let presets = [
        Preset(name: "Pluuu", palette: Palette(
            background: RGB(0x5A2DD6), surface: RGB(0x7444E8), accent: RGB(0xFFD23F), highlight: RGB(0xFF7AB6)
        )),
        Preset(name: "Kaugummi", palette: Palette(
            background: RGB(0xFFC2E2), surface: RGB(0xFFFFFF), accent: RGB(0xE8207A), highlight: RGB(0x5CE1E6)
        )),
        Preset(name: "Ozean", palette: Palette(
            background: RGB(0x0B5F9A), surface: RGB(0x1577B8), accent: RGB(0xFFE066), highlight: RGB(0x7CF5D6)
        )),
        Preset(name: "Dschungel", palette: Palette(
            background: RGB(0x1B6B36), surface: RGB(0x27803F), accent: RGB(0xFFB703), highlight: RGB(0xC6F16D)
        )),
        Preset(name: "Popcorn", palette: Palette(
            background: RGB(0xFFF1D0), surface: RGB(0xFFFFFF), accent: RGB(0xD62839), highlight: RGB(0xFFC300)
        )),
        Preset(name: "Mitternacht", palette: Palette(
            background: RGB(0x0B0D1A), surface: RGB(0x1B1F3B), accent: RGB(0x4DE1FF), highlight: RGB(0xFF6BDE)
        )),
    ]
}

extension EnvironmentValues {
    @Entry var theme = AppTheme.pluuu
}

@MainActor
@Observable
final class DesignStore {
    private static let key = "theme"

    var theme: AppTheme {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(theme), forKey: Self.key) }
    }

    init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        theme = data.flatMap { try? JSONDecoder().decode(AppTheme.self, from: $0) } ?? .pluuu
    }
}
