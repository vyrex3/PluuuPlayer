import SwiftUI

/// Aussehen und Verhalten des Players. Unabhängig vom Rest der App einstellbar.
struct PlayerLook: Codable, Equatable {
    enum ButtonSize: String, Codable, CaseIterable, Identifiable {
        case small, medium, large

        var id: Self { self }

        var title: String {
            switch self {
            case .small: "Klein"
            case .medium: "Mittel"
            case .large: "Groß"
            }
        }

        var scale: CGFloat {
            switch self {
            case .small: 0.8
            case .medium: 1
            case .large: 1.3
            }
        }
    }

    enum BarStyle: String, Codable, CaseIterable, Identifiable {
        case line, tube, energy

        var id: Self { self }

        var title: String {
            switch self {
            case .line: "Linie"
            case .tube: "Comic-Röhre"
            case .energy: "Energie"
            }
        }
    }

    static let skipChoices = [5, 10, 15, 30]

    /// nil: derselbe Stil wie die App.
    var style: AppStyle?
    var usesOwnColors = false
    var accent = RGB(0xFFD23F)
    var controls = RGB(0xFFFFFF)
    var buttonSize = ButtonSize.medium
    var bar = BarStyle.tube
    var skipSeconds = 10
    /// Wie stark das Bild hinter den Knöpfen abdunkelt.
    var dimming = 0.45
    var showsFormats = true
    var subtitleSize = 1.0
    var subtitleColor = RGB(0xFFFFFF)
    var hasSubtitleBox = false

    /// Design, mit dem der Player gezeichnet wird.
    func theme(for app: AppTheme) -> AppTheme {
        var theme = style.map(AppTheme.standard) ?? app
        if usesOwnColors { theme.palette.accent = accent }
        return theme
    }

    var controlColor: Color { usesOwnColors ? controls.color : .white }

    /// Stellt alles auf einen Stil ein, einschließlich der passenden Leiste.
    /// - Parameter style: nil übernimmt den Stil der App.
    mutating func apply(_ style: AppStyle?, app: AppStyle) {
        self.style = style
        switch style ?? app {
        case .cartoon: bar = .tube
        case .anime, .retro: bar = .energy
        case .modern, .cinema: bar = .line
        }
    }
}
