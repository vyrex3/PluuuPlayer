import SwiftUI

/// Kurze Bewegungen, mit denen die Figur auf etwas antwortet.
enum MascotReaction: CaseIterable { case nod, hop, spin, love, party, wiggle, wave }

/// Eine Reaktion samt laufender Nummer, damit auch zweimal dieselbe hintereinander zählt.
struct MascotCue: Equatable {
    var reaction = MascotReaction.nod
    var number = 0

    mutating func play(_ reaction: MascotReaction) {
        self.reaction = reaction
        number += 1
    }
}

/// Die lebendige Figur. Sie blinzelt, atmet, schaut sich um und schläft ein, wenn lange nichts passiert.
struct MascotView: View {
    /// Fest vorgegebenes Aussehen, etwa für Kacheln. Sonst gilt die gestaltete Figur der App.
    var look: MascotLook?
    /// false: ein Standbild.
    var isAlive = true
    /// Bewegt sich so, egal was eingestellt ist.
    var temper: MascotLook.Temper?
    var cue = MascotCue()

    @Environment(\.theme) private var theme
    @Environment(\.mascot) private var mascot
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.scenePhase) private var phase
    @State private var motion = MascotMotion()
    @State private var isBusy = false

    /// Platz ringsum für Sprünge und wegfliegende Herzen, als Anteil der Größe.
    private static let pad: CGFloat = 0.6

    var body: some View {
        let look = look ?? mascot
        let outfit = look.dress(theme.style)
        let isStill = !isAlive || reducesMotion || PowerMonitor.shared.isSaving || phase == .background
        let mood = temper ?? look.temper
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let whole = side * (1 + 2 * Self.pad)
            Group {
                if isStill {
                    Canvas { context, _ in draw(in: context, side: side, outfit: outfit, pose: MascotPose()) }
                } else {
                    // Schnelle Bewegungen brauchen alle Bilder, das ruhige Atmen nur jedes zweite.
                    TimelineView(.animation(minimumInterval: isBusy ? nil : 1 / 30)) { timeline in
                        Canvas { context, _ in
                            let now = timeline.date.timeIntervalSinceReferenceDate
                            let pose = motion.pose(at: now, temper: mood, speed: look.speed.factor, palette: theme.palette)
                            draw(in: context, side: side, outfit: outfit, pose: pose)
                            drawFlying(in: context, side: side, now: now)
                        }
                    }
                }
            }
            .frame(width: whole, height: whole)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: cue) { _, cue in motion.play(cue.reaction, palette: theme.palette) }
        .task(id: cue) {
            guard cue.number > 0 else { return }
            isBusy = true
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { isBusy = false }
        }
    }

    private func draw(in context: GraphicsContext, side: CGFloat, outfit: Outfit, pose: MascotPose) {
        MascotArt(outfit: outfit, pose: pose).draw(in: scaled(context, side: side))
    }

    private func scaled(_ context: GraphicsContext, side: CGFloat) -> GraphicsContext {
        var context = context
        context.translateBy(x: side * Self.pad, y: side * Self.pad)
        context.scaleBy(x: side / MascotArt.side, y: side / MascotArt.side)
        return context
    }

    private func drawFlying(in context: GraphicsContext, side: CGFloat, now: Double) {
        let context = scaled(context, side: side)
        for bit in motion.flying {
            let age = now - bit.start
            guard age >= 0, age < bit.life else { continue }
            let part = age / bit.life
            // Herzen und Sterne fallen wieder, Noten und Schlafzeichen steigen einfach auf.
            let gravity: Double = bit.kind == .note || bit.kind == .sleep ? 0 : 640
            MascotArt.draw(
                bit.kind, in: context, x: bit.x + bit.speedX * age, y: bit.y + bit.speedY * age + gravity * age * age / 2,
                angle: bit.spin * age, scale: bit.scale * min(part * 6, 1), color: bit.color, opacity: 1 - part * part * part
            )
        }
    }
}

/// Berechnet die Haltung für jeden Augenblick. Dieselben Bewegungen wie in `Mascot.cs` der Windows-App.
@MainActor
final class MascotMotion {
    struct Flying {
        let kind: MascotArt.Bit
        let start, life: Double
        let x, y, speedX, speedY, spin, scale: Double
        let color: Color
    }

    private(set) var flying: [Flying] = []
    private var start: Double?
    private var last = 0.0
    private var lastActive = 0.0
    private var nextBit = 0.0
    private var reaction: (kind: MascotReaction, start: Double)?
    private var lookX = 0.0
    private var lookY = 0.0
    private var wasAsleep = false

    private static let sleepAfter = 100.0
    private static let reactionTime = 0.95

    func play(_ kind: MascotReaction, palette: AppTheme.Palette) {
        let now = Date.timeIntervalSinceReferenceDate
        lastActive = now
        // Ein Nicken unterbricht nichts Größeres.
        if kind == .nod, reaction != nil { return }
        reaction = (kind, now)
        burst(kind, now: now, palette: palette)
    }

    private func sine(_ turns: Double) -> Double { sin(turns * .pi * 2) }

    func pose(at now: Double, temper: MascotLook.Temper, speed: Double, palette: AppTheme.Palette) -> MascotPose {
        if start == nil { (start, lastActive, last) = (now, now, now) }
        let passed = min(max(now - last, 0), 0.1)
        last = now
        flying.removeAll { now > $0.start + $0.life }
        let time = (now - (start ?? now)) * speed
        var pose = MascotPose()
        pose.boil = Int(now * 5) % 1000

        let isAsleep = now - lastActive > Self.sleepAfter && temper != .dancing
        if wasAsleep, !isAsleep, reaction == nil { reaction = (.hop, now) }
        wasAsleep = isAsleep

        // Ohne Maus schaut sie sich selbst um: alle paar Sekunden in eine andere Richtung.
        let round = Int(time / 2.9)
        let targets: [(Double, Double)] = [(0, 0), (0.8, 0.1), (0, 0), (-0.8, 0.2), (0.3, -0.7), (0, 0), (0.7, 0.6), (-0.5, -0.4)]
        let target = targets[(round &* 5 &+ 3) % targets.count]
        let pull = min(passed * 7, 1)
        lookX += (target.0 - lookX) * pull
        lookY += (target.1 - lookY) * pull
        pose.lookX = lookX
        pose.lookY = lookY
        pose.angle = lookX * 3
        pose.leaf = sine(time / 3.1) * 4
        pose.sway = sine(time / 2.3)

        if isAsleep {
            pose.isAsleep = true
            pose.angle = 5 + sine(time / 6) * 1.5
            pose.scaleY = 1 + sine(time / 4.4) * 0.028
            pose.scaleX = 1 - sine(time / 4.4) * 0.012
            if now > nextBit {
                nextBit = now + 1.7
                flying.append(Flying(kind: .sleep, start: now, life: 2.6, x: 760, y: 250, speedX: 60, speedY: -95, spin: 10, scale: 1.5, color: .white))
            }
            return pose
        }

        blink(&pose, time)
        switch temper {
        case .cheerful:
            breathe(&pose, time, 0.02)
            fidget(&pose, time)
        case .calm:
            breathe(&pose, time, 0.014)
            pose.angle += sine(time / 7) * 1.5
        case .dancing:
            let beat = time / 0.62
            let up = abs(sine(beat / 2))
            pose.x = sine(beat / 4) * 44
            pose.y = -up * 58
            pose.angle += sine(beat / 4) * 13
            pose.scaleY = 1 - (1 - up) * 0.1
            pose.scaleX = 1 + (1 - up) * 0.07
            pose.leaf = sine(beat / 2) * 16
            pose.sway = sine(beat / 2)
            if now > nextBit {
                nextBit = now + 0.95
                let side: Double = Bool.random() ? -1 : 1
                flying.append(Flying(
                    kind: .note, start: now, life: 1.7, x: 512 + side * 380, y: 330, speedX: side * 70, speedY: -190, spin: side * 18, scale: 1.5,
                    color: Bool.random() ? palette.accent.color : palette.highlight.color
                ))
            }
        case .floating:
            pose.y = -56 + sine(time / 3.6) * 34
            pose.angle += sine(time / 5.3) * 5
            pose.leaf = sine(time / 1.9) * 7
        case .still:
            break
        }
        react(&pose, now)
        return pose
    }

    private func breathe(_ pose: inout MascotPose, _ time: Double, _ depth: Double) {
        pose.scaleY = 1 + sine(time / 3.2) * depth
        pose.scaleX = 1 - sine(time / 3.2) * depth * 0.6
    }

    private func blink(_ pose: inout MascotPose, _ time: Double) {
        let every = 3.7, length = 0.17
        let round = Int(time / every), phase = time.truncatingRemainder(dividingBy: every)
        if phase < length { pose.blink = sine(phase / length / 2) }
        // Ab und zu zweimal kurz hintereinander.
        if round % 3 == 1, phase > 0.28, phase < 0.28 + length { pose.blink = sine((phase - 0.28) / length / 2) }
    }

    /// Kleine Einfälle zwischendurch. Welcher drankommt, ergibt sich aus der Zeit.
    private func fidget(_ pose: inout MascotPose, _ time: Double) {
        let every = 4.6
        let round = UInt32(truncatingIfNeeded: Int(time / every)), phase = time.truncatingRemainder(dividingBy: every)
        switch ((round &* 2_654_435_761) >> 16) % 6 {
        case 0: hop(&pose, phase / 0.75, 90)
        case 1:
            hop(&pose, phase / 0.55, 60)
            hop(&pose, (phase - 0.55) / 0.6, 85)
        case 2 where phase < 1: pose.angle += sine(phase * 3) * 7 * (1 - phase)
        case 3 where phase < 1.2: pose.leaf += sine(phase * 4) * 22 * (1 - phase / 1.2)
        case 4 where phase < 2: pose.angle += sine(phase / 4) * 9
        default: break
        }
    }

    /// Ausholen, springen, federnd landen.
    private func hop(_ pose: inout MascotPose, _ part: Double, _ height: Double) {
        guard part >= 0, part <= 1 else { return }
        if part < 0.2 {
            squash(&pose, sine(part / 0.2 / 2) * 0.13)
        } else if part < 0.72 {
            let air = (part - 0.2) / 0.52
            pose.y -= height * 4 * air * (1 - air)
            squash(&pose, -0.09 * sine(air / 2))
            pose.leaf += (air - 0.5) * 34
        } else {
            let landing = (part - 0.72) / 0.28
            squash(&pose, sine(landing) * 0.09 * (1 - landing) + sine(landing / 2) * 0.06)
        }
    }

    private func squash(_ pose: inout MascotPose, _ amount: Double) {
        pose.scaleY *= 1 - amount
        pose.scaleX *= 1 + amount * 0.75
    }

    private func react(_ pose: inout MascotPose, _ now: Double) {
        guard let reaction else { return }
        let part = max(now - reaction.start, 0) / (reaction.kind == .nod ? 0.45 : Self.reactionTime)
        guard part < 1 else {
            self.reaction = nil
            return
        }
        let fade = 1 - part
        switch reaction.kind {
        case .nod: hop(&pose, part, 46)
        case .hop: hop(&pose, part, 190)
        case .love:
            hop(&pose, part, 130)
            pose.angle += sine(part * 2) * 9
        case .party:
            hop(&pose, part, 230)
            pose.angle += sine(part * 3) * 12 * fade
        case .wiggle: pose.angle += sine(part * 5) * 15 * fade
        case .wave:
            hop(&pose, part * 1.6, 80)
            pose.angle += sine(part * 3) * 14 * fade
            pose.talk = abs(sine(now * 2.6))
        case .spin:
            hop(&pose, part, 170)
            if part > 0.2, part < 0.72 {
                // Um die eigene Mitte drehen, nicht um die Füße.
                var turn = (part - 0.2) / 0.52
                turn = turn * turn * (3 - 2 * turn)
                pose.angle += turn * 360
                pose.x -= 340 * sine(turn)
                pose.y -= 340 - 340 * cos(turn * .pi * 2)
            }
        }
    }

    private func burst(_ kind: MascotReaction, now: Double, palette: AppTheme.Palette) {
        let bits: (kind: MascotArt.Bit, count: Int)
        switch kind {
        case .love: bits = (.heart, 9)
        case .party: bits = (.dot, 16)
        case .spin: bits = (.star, 9)
        default: return
        }
        let colors = bits.kind == .heart ? [RGB(0xFF4F8F).color, palette.highlight.color]
            : [palette.accent.color, palette.highlight.color, RGB(0x5CE1E6).color, RGB(0xFFD23F).color]
        for index in 0 ..< bits.count {
            // Nach oben und zu den Seiten, nicht in den Boden.
            let angle = Double.pi * (1.08 + 0.84 * (Double(index) + .random(in: 0 ... 1)) / Double(bits.count))
            let speed = Double.random(in: 420 ... 840)
            flying.append(Flying(
                kind: bits.kind, start: now + .random(in: 0.12 ... 0.22), life: .random(in: 0.9 ... 1.4), x: 512, y: 520,
                speedX: cos(angle) * speed, speedY: sin(angle) * speed, spin: .random(in: -200 ... 200), scale: .random(in: 1 ... 1.9),
                color: colors[index % colors.count]
            ))
        }
    }
}

/// Die Figur oben auf der Startseite. Antippen bringt sie zum Lachen, langes Drücken führt zum Gestalten.
struct MascotCorner: View {
    let size: CGFloat
    /// Öffnet die Seite zum Gestalten.
    var design: () -> Void = {}

    @Environment(AppModel.self) private var app
    @State private var cue = MascotCue()
    @State private var words: String?
    @State private var hasGreeted = false
    @State private var answer = Int.random(in: 0 ..< 6)

    private static let answers: [MascotReaction] = [.hop, .spin, .love, .party, .wiggle, .wave]
    private static let sayings = [
        "Was schauen wir heute?", "Popcorn bereit?", "Hihi, das kitzelt!", "Noch eine Folge?", "Drück mich noch mal!", "Heute mal ein Klassiker?",
        "Ich halte dir den Platz frei.", "Film ab!", "Licht aus, Ton an!", "Psst, gleich geht's los.", "Ich mag dich!", "Bereit, wenn du es bist.",
    ]

    var body: some View {
        HStack(spacing: 6) {
            figure
            if let words {
                SpeechBubble(text: words).transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: words)
        .task(id: words) {
            guard words != nil else { return }
            try? await Task.sleep(for: .seconds(3.4))
            if !Task.isCancelled { words = nil }
        }
        .task {
            guard !hasGreeted else { return }
            hasGreeted = true
            try? await Task.sleep(for: .seconds(1.2))
            cue.play(.wave)
            say(greeting)
        }
        .onChange(of: app.design.mascot) { cue.play(.party) }
    }

    @ViewBuilder
    private var figure: some View {
        let view = MascotView(cue: cue).frame(width: size, height: size)
        #if os(tvOS)
        // Mit der Fernbedienung käme man sonst nur auf Umwegen zu den Filmen.
        view
        #else
        Button {
            answer = (answer + 1) % Self.answers.count
            cue.play(Self.answers[answer])
            say((Self.sayings + ["Ich bin \(app.design.mascot.shownName)!"]).filter { $0 != words }.randomElement() ?? "")
        } label: {
            view.contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityLabel(app.design.mascot.shownName)
        .contextMenu {
            Button("Figur gestalten", systemImage: "paintbrush.fill", action: design)
            Button("Überrasch mich!", systemImage: "wand.and.stars") { app.design.mascot = app.design.mascot.shuffled() }
        }
        #endif
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case ..<5: "So spät noch wach?"
        case ..<11: "Guten Morgen!"
        case ..<17: "Hallo, ich bin \(app.design.mascot.shownName)!"
        case ..<22: "Guten Abend!"
        default: "Noch ein Film vor dem Schlafen?"
        }
    }

    private func say(_ text: String) {
        if app.design.mascot.talks { words = text }
    }
}

/// Weiße Sprechblase, deren Spitze nach links zur Figur zeigt.
struct SpeechBubble: View {
    let text: String

    private struct Shape: SwiftUI.Shape {
        func path(in rect: CGRect) -> Path {
            let tip: CGFloat = 11
            var path = Path(roundedRect: CGRect(x: rect.minX + tip, y: rect.minY, width: rect.width - tip, height: rect.height), cornerRadius: 16)
            var arrow = Path()
            arrow.move(to: CGPoint(x: rect.minX + tip + 2, y: rect.midY - 6))
            arrow.addLine(to: CGPoint(x: rect.minX, y: rect.midY + 3))
            arrow.addLine(to: CGPoint(x: rect.minX + tip + 2, y: rect.midY + 7))
            arrow.closeSubpath()
            path = path.union(arrow)
            return path
        }
    }

    var body: some View {
        let ink = RGB(0x1A0B2E).color
        Text(text)
            .font(.system(.subheadline, weight: .heavy))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10)
            .padding(.leading, 26)
            .padding(.trailing, 16)
            .background { Shape().fill(.white).overlay { Shape().stroke(ink, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round)) } }
    }
}

/// Die Figur tanzt, solange eine Seite lädt.
struct BusyMascot: View {
    var body: some View {
        VStack(spacing: 14) {
            MascotView(temper: .dancing).frame(width: 96 * Metrics.controlScale, height: 96 * Metrics.controlScale)
            ProgressView()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lädt")
    }
}
