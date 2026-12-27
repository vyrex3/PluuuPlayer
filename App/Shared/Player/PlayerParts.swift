import AetherEngine
import JellyfinKit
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
        let highlight = theme.palette.highlight.color
        switch theme.style.spec.disc {
        case .comic:
            Circle().fill(accent)
                .overlay { Circle().stroke(theme.outline, lineWidth: theme.outlineWidth) }
                .background { Circle().fill(theme.outline).offset(y: theme.depth) }
        case .diamond:
            RoundedRectangle(cornerRadius: 10).fill(accent)
                .overlay { RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 2) }
                .rotationEffect(.degrees(45)).scaleEffect(0.78).shadow(color: accent, radius: 14)
        case .frosted:
            Circle().fill(.ultraThinMaterial).overlay { Circle().fill(accent.opacity(0.7)) }
                .overlay { Circle().stroke(.white.opacity(0.5)) }
        case .square:
            Rectangle().fill(.black.opacity(0.5)).overlay { Rectangle().stroke(accent, lineWidth: 3) }
                .shadow(color: accent, radius: 10)
        case .ring:
            Circle().fill(.black.opacity(0.45)).overlay { Circle().stroke(accent, lineWidth: 2) }
                .overlay { Circle().stroke(accent.opacity(0.5), lineWidth: 1).padding(6) }
        case .burst:
            BurstShape(points: 14, depth: 0.76).fill(.white)
                .overlay { BurstShape(points: 14, depth: 0.76).stroke(.black, lineWidth: 3) }.scaleEffect(1.15)
        case .planet:
            Circle().fill(LinearGradient(colors: [highlight, accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                .scaleEffect(0.86)
                .overlay { Ellipse().stroke(highlight, lineWidth: 4).scaleEffect(x: 1.3, y: 0.3).rotationEffect(.degrees(-18)).opacity(0.9) }
                .shadow(color: accent, radius: 14)
        case .glow:
            Circle().fill(accent).shadow(color: accent, radius: 18).shadow(color: accent, radius: 6)
        case .scalloped:
            BurstShape(points: 12, depth: 0.9, isRound: true).fill(accent)
                .overlay { BurstShape(points: 12, depth: 0.9, isRound: true).stroke(.white, lineWidth: 5) }
        case .sketch:
            Circle().fill(theme.palette.surface.color).overlay { Circle().stroke(theme.outline, lineWidth: 2.5) }
                .overlay { Circle().stroke(theme.outline.opacity(0.5), lineWidth: 1.5).scaleEffect(x: 1.05, y: 0.97).rotationEffect(.degrees(12)) }
        case .hexagon:
            HexagonShape().fill(accent).background { HexagonShape().fill(highlight).offset(x: 4, y: 4) }
        }
    }

    /// Farbe des Symbols auf der Scheibe.
    static func symbolColor(in theme: AppTheme) -> Color {
        switch theme.style.spec.disc {
        case .square, .ring: theme.palette.accent.color
        case .burst: .black
        case .sketch: theme.palette.surface.text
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
                Rectangle().fill(.white.opacity(bar == .tube || bar == .candy ? 1 : 0.3))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(fill)
                            .overlay { if bar == .candy { CandyStripes().fill(.white.opacity(0.6)) } }
                            .frame(width: position)
                            .clipped()
                    }
                    .clipShape(barShape)
                    .overlay { if bar == .tube { Capsule().stroke(theme.outline, lineWidth: 2.5) } }
                    .mask { if bar == .segments { SegmentShape() } else { Rectangle().padding(-20) } }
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
        case .tube, .candy: 14
        case .energy: 8
        case .segments: 12
        }
    }

    private var barShape: AnyShape { bar == .segments ? AnyShape(Rectangle()) : AnyShape(Capsule()) }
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
            case .candy:
                Circle().fill(accent).overlay { Circle().stroke(.white, lineWidth: 4) }
            case .segments:
                Rectangle().fill(accent).frame(width: 8, height: 24).overlay { Rectangle().stroke(.white, lineWidth: 1.5).frame(width: 8, height: 24) }
            }
        }
        .frame(width: knobSize, height: knobSize)
    }
}

private struct CandyStripes: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: rect.minX - rect.height, through: rect.maxX, by: 18) {
            path.addPath(Path(closed: [
                CGPoint(x: x, y: rect.maxY), CGPoint(x: x + rect.height, y: rect.minY),
                CGPoint(x: x + rect.height + 8, y: rect.minY), CGPoint(x: x + 8, y: rect.maxY),
            ]))
        }
        return path
    }
}

private struct SegmentShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: rect.minX, to: rect.maxX, by: 9) {
            path.addRect(CGRect(x: x, y: rect.minY, width: min(6.5, rect.maxX - x), height: rect.height))
        }
        return path
    }
}

/// Statt der Zeitleiste bei Sendern: was läuft und ob man gerade zeitversetzt schaut.
struct LiveBar: View {
    let item: JellyfinItem?
    @ObservedObject var clock: PlaybackClock
    let backToLive: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        let isBehind = clock.behindLiveSeconds > 15
        HStack(spacing: 14) {
            Button(action: backToLive) {
                HStack(spacing: 7) {
                    Circle().fill(Color.white.opacity(isBehind ? 0.6 : 1)).frame(width: 8, height: 8)
                    Text(isBehind ? "Zurück zu Live" : "LIVE").font(.system(.footnote, weight: .black))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(isBehind ? Color.white.opacity(0.25) : Color.red, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(SquishButtonStyle())
            .disabled(!isBehind)
            if let program = item?.currentProgram {
                TimelineView(.everyMinute) { timeline in
                    HStack(spacing: 12) {
                        Text(program.start?.formatted(date: .omitted, time: .shortened) ?? "")
                        SeekTrack(fraction: program.progress(at: timeline.date) ?? 0, bar: .line).frame(height: 30)
                        Text(program.end?.formatted(date: .omitted, time: .shortened) ?? "")
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .font(.footnote.bold().monospacedDigit())
    }
}
