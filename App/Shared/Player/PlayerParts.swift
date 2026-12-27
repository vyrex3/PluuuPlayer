import SwiftUI

/// Bausteine, die der echte Player und die Vorschau in den Einstellungen gemeinsam verwenden.

/// Zeigt, welches Bild- und Tonformat gerade läuft.
struct FormatLabels: View {
    let labels: [String]

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(labels, id: \.self) { Sticker($0) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Format: " + labels.joined(separator: ", "))
    }
}

/// Hintergrund des großen Play-Knopfs, passend zum Stil.
struct PlayDisc: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let accent = theme.palette.accent.color
        switch theme.style {
        case .cartoon:
            Circle().fill(accent)
                .overlay { Circle().stroke(theme.outline, lineWidth: theme.outlineWidth) }
                .background { Circle().fill(theme.outline).offset(y: theme.depth) }
        case .anime:
            RoundedRectangle(cornerRadius: 10).fill(accent)
                .overlay { RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 2) }
                .rotationEffect(.degrees(45))
                .scaleEffect(0.78)
                .shadow(color: accent, radius: 14)
        case .modern:
            Circle().fill(.ultraThinMaterial).overlay { Circle().fill(accent.opacity(0.85)) }
        case .retro:
            Rectangle().fill(.black.opacity(0.5))
                .overlay { Rectangle().stroke(accent, lineWidth: 3) }
                .shadow(color: accent, radius: 10)
        case .cinema:
            Circle().fill(.black.opacity(0.45)).overlay { Circle().stroke(accent, lineWidth: 2) }
        }
    }

    /// Farbe des Symbols auf der Scheibe.
    static func symbolColor(in theme: AppTheme) -> Color {
        switch theme.style {
        case .retro, .cinema: theme.palette.accent.color
        default: theme.palette.accent.text
        }
    }
}

struct TransportButtons: View {
    let look: PlayerLook
    let isPlaying: Bool
    let isBusy: Bool
    let skip: (Double) -> Void
    let toggle: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        let scale = look.buttonSize.scale
        HStack(spacing: 44 * scale) {
            skipButton(-1)
            Button(action: toggle) {
                ZStack {
                    if isBusy {
                        ProgressView().controlSize(.large).tint(look.controlColor)
                    } else {
                        PlayDisc()
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 34 * scale, weight: .black))
                            .foregroundStyle(PlayDisc.symbolColor(in: theme))
                    }
                }
                .frame(width: 84 * scale, height: 84 * scale)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(isPlaying ? "Pause" : "Abspielen")
            skipButton(1)
        }
        .buttonStyle(SquishButtonStyle())
    }

    private func skipButton(_ direction: Int) -> some View {
        Button { skip(Double(direction * look.skipSeconds)) } label: {
            Image(systemName: "\(direction < 0 ? "gobackward" : "goforward").\(look.skipSeconds)")
                .font(.system(size: 32 * look.buttonSize.scale, weight: .bold))
                .foregroundStyle(look.controlColor)
                .frame(width: 60 * look.buttonSize.scale, height: 60 * look.buttonSize.scale)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(look.skipSeconds) Sekunden \(direction < 0 ? "zurück" : "vor")")
    }
}

/// Zeichnet die Zeitleiste. `fraction` geht von 0 bis 1.
struct SeekTrack: View {
    let fraction: Double
    let bar: PlayerLook.BarStyle
    var isActive = false

    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geometry in
            let position = geometry.size.width * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(bar == .tube ? 1 : 0.3))
                    .overlay(alignment: .leading) { Rectangle().fill(fill).frame(width: position) }
                    .clipShape(Capsule())
                    .overlay { if bar == .tube { Capsule().stroke(theme.outline, lineWidth: 2.5) } }
                    .shadow(color: bar == .energy ? theme.palette.accent.color : .clear, radius: 8)
                    .frame(height: height)
                knob.scaleEffect(isActive ? 1.35 : 1)
                    .offset(x: position - knobSize / 2)
            }
            .frame(maxHeight: .infinity)
        }
        .animation(.spring(duration: 0.2), value: isActive)
    }

    private var height: CGFloat {
        switch bar {
        case .line: 5
        case .tube: 14
        case .energy: 8
        }
    }

    private var knobSize: CGFloat { bar == .line ? 15 : 24 }

    private var fill: AnyShapeStyle {
        let palette = theme.palette
        guard bar == .energy else { return AnyShapeStyle(palette.accent.color) }
        return AnyShapeStyle(LinearGradient(
            colors: [palette.accent.color, palette.highlight.color], startPoint: .leading, endPoint: .trailing
        ))
    }

    @ViewBuilder
    private var knob: some View {
        let accent = theme.palette.accent.color
        Group {
            switch bar {
            case .line:
                Circle().fill(.white)
            case .tube:
                Circle().fill(accent).overlay { Circle().stroke(theme.outline, lineWidth: 2.5) }
            case .energy:
                Rectangle().fill(.white).rotationEffect(.degrees(45)).scaleEffect(0.6).shadow(color: accent, radius: 8)
            }
        }
        .frame(width: knobSize, height: knobSize)
    }
}
