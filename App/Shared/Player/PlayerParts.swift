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

/// Überspringt Intro, Rückblick oder Abspann.
struct SkipLabel: View {
    let text: String

    @Environment(\.theme) private var theme

    var body: some View {
        Label(text, systemImage: "forward.end.fill")
            .font(.system(.callout, weight: .heavy)).lineLimit(1)
            .padding(.horizontal, 18 * Metrics.controlScale).padding(.vertical, 10 * Metrics.controlScale)
            .foregroundStyle(theme.palette.accent.text)
            .background(theme.palette.accent.color, in: Capsule())
            .contentShape(Capsule())
    }
}

/// Kleine Anzeige über dem Film: was läuft, in welchem Format und wie schnell es ankommt.
struct StatsOverlay: View {
    let playback: PlaybackController
    let mode: StatsMode
    /// Neben den großen Knöpfen in der Mitte ist auf dem quer gehaltenen iPhone nur wenig Platz.
    var isNarrow = false

    @Environment(\.theme) private var theme

    var body: some View {
        // Die Zahlen ändern sich dauernd. Einmal in der Sekunde reicht zum Lesen.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let facts = playback.facts
            if mode != .off, !facts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if mode == .small {
                        Text(playback.formatLabels.joined(separator: " · ")).font(.system(.caption, weight: .bold))
                        if let net = facts.first(where: { $0.name == "Netz" }) { Text(net.value).font(.system(.caption2, weight: .semibold)).opacity(0.85) }
                    } else if isNarrow {
                        ForEach(facts) { fact in
                            (Text(fact.name + "  ").fontWeight(.black).foregroundStyle(theme.palette.highlight.color) + Text(fact.value).fontWeight(.semibold))
                                .font(.caption2).lineLimit(2)
                        }
                    } else {
                        ForEach(facts) { fact in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(fact.name).font(.system(.caption2, weight: .black)).foregroundStyle(theme.palette.highlight.color).frame(width: 46 * Metrics.controlScale, alignment: .leading)
                                Text(fact.value).font(.system(.caption2, weight: .semibold))
                            }
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Anzeige")
            }
        }
        .frame(maxWidth: isNarrow ? 205 : 460 * Metrics.controlScale, alignment: .leading)
        .allowsHitTesting(false)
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
    /// Bei Sendern stehen neben der Pause statt der Sprünge der vorige und der nächste Sender.
    var zap: ((Int) -> Void)?

    @Environment(\.theme) private var theme

    var body: some View {
        let scale = look.buttonSize.scale
        HStack(spacing: 44 * scale) {
            if let zap { zapButton(-1, zap) } else { skipButton(-1) }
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
            if let zap { zapButton(1, zap) } else { skipButton(1) }
        }
        .buttonStyle(SquishButtonStyle())
    }

    private func zapButton(_ step: Int, _ zap: @escaping (Int) -> Void) -> some View {
        Button { zap(step) } label: {
            Image(systemName: step < 0 ? "chevron.up" : "chevron.down")
                .font(.system(size: 30 * look.buttonSize.scale, weight: .black))
                .foregroundStyle(look.controlColor)
                .frame(width: 60 * look.buttonSize.scale, height: 60 * look.buttonSize.scale)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(step < 0 ? "Voriger Sender" : "Nächster Sender")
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
    /// So weit ist der Film schon geladen.
    var buffered = 0.0
    /// Anfänge der Kapitel, von 0 bis 1. Kleine Lücken zeigen sie.
    var marks: [Double] = []

    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geometry in
            let position = geometry.size.width * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(bar == .tube || bar == .candy ? 1 : 0.3))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(theme.palette.accent.color.opacity(0.4)).frame(width: geometry.size.width * min(max(buffered, 0), 1))
                    }
                    .overlay(alignment: .leading) {
                        Rectangle().fill(fill)
                            .overlay { if bar == .candy { CandyStripes().fill(.white.opacity(0.6)) } }
                            .frame(width: position)
                            .clipped()
                    }
                    .overlay(alignment: .leading) {
                        ForEach(marks.filter { $0 > 0.002 && $0 < 0.998 }, id: \.self) { mark in
                            Rectangle().fill(.black.opacity(0.6)).frame(width: 2.5).offset(x: geometry.size.width * mark - 1.25)
                        }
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

/// Statt der Zeitleiste bei Sendern: was läuft, was danach kommt und ob man gerade zeitversetzt schaut.
struct LiveBar: View {
    let item: JellyfinItem?
    @ObservedObject var clock: PlaybackClock
    let backToLive: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        let isBehind = clock.behindLiveSeconds > 15
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            let program = item.flatMap { app.program(on: $0, at: now) }
            VStack(alignment: .leading, spacing: 4) {
                if let next = item.flatMap({ app.nextProgram(on: $0, after: now) }), let start = next.start {
                    Text("Danach um \(start.formatted(date: .omitted, time: .shortened)): \(next.title)").lineLimit(1).opacity(0.9)
                }
                HStack(spacing: 14) {
                    liveButton(isBehind)
                    if let program {
                        Text(program.start?.formatted(date: .omitted, time: .shortened) ?? "")
                        SeekTrack(fraction: program.progress(at: now) ?? 0, bar: .line).frame(height: 30)
                        Text(program.end?.formatted(date: .omitted, time: .shortened) ?? "")
                    } else {
                        Spacer(minLength: 0)
                    }
                }
            }
            .task(id: now) { if let item { app.needProgram(on: item) } }
        }
        .font(.footnote.bold().monospacedDigit())
    }

    private func liveButton(_ isBehind: Bool) -> some View {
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
    }
}

/// Nach dem Umschalten: Logo, Name und was dort läuft.
struct ChannelBanner: View {
    let client: JellyfinClient
    let channel: JellyfinItem

    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 14) {
            ChannelLogo(client: client, channel: channel).frame(width: 64 * Metrics.controlScale, height: 46 * Metrics.controlScale)
            VStack(alignment: .leading, spacing: 2) {
                Text([channel.channelNumber, channel.title].compactMap { $0 }.joined(separator: " · ")).font(.headline.weight(.black))
                if let program = app.program(on: channel) { Text(program.title).font(.subheadline.weight(.semibold)).opacity(0.85) }
            }
            .lineLimit(1)
        }
        .frame(maxWidth: 380 * Metrics.controlScale)
        .fixedSize(horizontal: true, vertical: true)
        .themedPanel()
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

/// Nimmt auf, was auf dem Sender gerade läuft. Noch einmal drücken beendet die Aufnahme.
struct RecordNowButton<Label: View>: View {
    let client: JellyfinClient
    let channel: JellyfinItem
    @ViewBuilder let label: (_ isRecording: Bool) -> Label

    @Environment(AppModel.self) private var app
    @State private var isWorking = false

    var body: some View {
        let center = app.recordings(for: client)
        let timer = center.running(on: channel.id)
        Button {
            guard !isWorking else { return }
            isWorking = true
            Task {
                var current = channel
                current.currentProgram = app.program(on: channel)
                let result = await center.toggle(current)
                isWorking = false
                if let result { app.say(result) }
            }
        } label: { label(timer != nil) }
        .accessibilityLabel(timer == nil ? "Aufnehmen" : "Aufnahme beenden")
        .task(id: channel.id) { await center.open() }
    }
}

/// Zeigt das erkannte Lied, oder dass die App gerade hinhört.
struct SongCard: View {
    let songs: SongCenter

    @Environment(\.theme) private var theme
    @State private var hasCopied = false

    var body: some View {
        if let state = songs.state {
            HStack(alignment: .top, spacing: 14) {
                content(state)
                Spacer(minLength: 0)
                #if os(iOS)
                Button { songs.close() } label: { Image(systemName: "xmark").font(.headline).frame(width: 36, height: 36).contentShape(Rectangle()) }
                    .buttonStyle(SquishButtonStyle()).accessibilityLabel("Lied schließen")
                #endif
            }
            .frame(maxWidth: 360 * Metrics.controlScale)
            .fixedSize(horizontal: false, vertical: true)
            .themedPanel()
            .transition(.move(edge: .leading).combined(with: .opacity))
            .task(id: state) {
                hasCopied = false
                guard state != .listening else { return }
                // Die Karte soll den Film nicht dauerhaft verdecken.
                try? await Task.sleep(for: .seconds(20))
                if !Task.isCancelled { songs.close() }
            }
        }
    }

    @ViewBuilder
    private func content(_ state: SongCenter.State) -> some View {
        switch state {
        case .listening:
            ProgressView()
            Text("Ich höre kurz hin …").font(.headline)
        case .failed(let message):
            Image(systemName: "music.note").font(.title2)
            Text(message).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        case .found(let song):
            if let artwork = song.artwork {
                RemoteImage(url: artwork).frame(width: 72 * Metrics.controlScale, height: 72 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                Image(systemName: "music.note").font(.largeTitle)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.headline.weight(.black)).lineLimit(2)
                Text(song.artist).font(.subheadline.bold()).lineLimit(1)
                let facts = [song.album, song.year.map(String.init)].compactMap { $0 }
                if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.caption).opacity(0.8).lineLimit(1) }
                #if os(iOS)
                HStack(spacing: 10) {
                    if let link = song.link { Link("Anhören", destination: link).buttonStyle(.themedProminent) }
                    Button(hasCopied ? "Kopiert" : "Kopieren") {
                        UIPasteboard.general.string = "\(song.artist) – \(song.title)"
                        hasCopied = true
                    }
                    .buttonStyle(.themed)
                }
                .padding(.top, 6)
                #endif
            }
            .accessibilityElement(children: .contain)
        }
    }
}
