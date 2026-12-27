import SwiftUI

// MARK: - Hintergrund

struct ThemedBackground: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let palette = theme.palette
        ZStack {
            palette.background.color
            switch theme.pattern {
            case .none:
                EmptyView()
            case .glow:
                RadialGradient(
                    colors: [palette.accent.color.opacity(0.28), .clear], center: .top, startRadius: 0, endRadius: 620
                )
            case .blobs:
                RadialGradient(colors: [palette.accent.color.opacity(0.5), .clear], center: .topLeading, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [palette.highlight.color.opacity(0.45), .clear], center: .trailing, startRadius: 0, endRadius: 380)
                RadialGradient(colors: [palette.surface.color, .clear], center: .bottomLeading, startRadius: 0, endRadius: 460)
            case .dots, .stripes, .speedLines, .petals, .grid, .stars, .webs, .sprinkles, .paper, .circuit:
                Canvas { context, size in draw(in: &context, size: size) }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let palette = theme.palette
        let faint = GraphicsContext.Shading.color(palette.background.text.opacity(0.09))
        switch theme.pattern {
        case .dots: context.fill(dots(in: size), with: faint)
        case .stripes: context.fill(stripes(in: size), with: faint)
        case .speedLines: context.fill(speedLines(in: size), with: faint)
        case .petals: context.fill(petals(in: size), with: .color(palette.highlight.color.opacity(0.16)))
        case .grid: context.stroke(grid(in: size), with: .color(palette.accent.color.opacity(0.35)), lineWidth: 1)
        case .webs: context.stroke(webs(in: size), with: .color(palette.background.text.opacity(0.13)), lineWidth: 1.2)
        case .paper:
            context.stroke(ruledLines(in: size), with: .color(palette.accent.color.opacity(0.16)), lineWidth: 1)
            context.fill(Path(CGRect(x: 30, y: 0, width: 1.5, height: size.height)), with: .color(.red.opacity(0.3)))
        case .circuit:
            context.stroke(circuit(in: size), with: .color(palette.highlight.color.opacity(0.22)), lineWidth: 1.5)
        case .stars:
            for layer in 0 ..< 3 {
                context.fill(stars(in: size, layer: layer), with: .color(.white.opacity(0.25 + 0.3 * Double(layer))))
            }
        case .sprinkles:
            let colors = [palette.accent, palette.highlight, RGB(0xFFD23F)]
            for (layer, color) in colors.enumerated() {
                context.stroke(
                    sprinkles(in: size, layer: layer), with: .color(color.color.opacity(0.35)),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
            }
        case .glow, .blobs, .none: break
        }
    }

    private func stars(in size: CGSize, layer: Int) -> Path {
        var path = Path()
        for index in 0 ..< 70 / (layer + 1) {
            let seed = index * 3 + layer * 500
            let radius = 0.8 + CGFloat(layer) * 0.8 * (0.5 + noise(seed + 2))
            let center = CGPoint(x: size.width * noise(seed), y: size.height * noise(seed + 1))
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }

    private func sprinkles(in size: CGSize, layer: Int) -> Path {
        var path = Path()
        for index in 0 ..< 24 {
            let seed = index * 3 + layer * 300
            let start = CGPoint(x: size.width * noise(seed), y: size.height * noise(seed + 1))
            let angle = .pi * 2 * noise(seed + 2)
            path.move(to: start)
            path.addLine(to: CGPoint(x: start.x + cos(angle) * 14, y: start.y + sin(angle) * 14))
        }
        return path
    }

    private func ruledLines(in size: CGSize) -> Path {
        var path = Path()
        for y in stride(from: 60, through: size.height, by: 30) {
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
        return path
    }

    /// Spinnennetze in zwei gegenüberliegenden Ecken.
    private func webs(in size: CGSize) -> Path {
        var path = Path()
        for (corner, start) in [(CGPoint(x: size.width, y: 0), CGFloat.pi / 2), (CGPoint(x: 0, y: size.height), -CGFloat.pi / 2)] {
            let reach = min(size.width, size.height) * 0.75
            func point(_ spoke: Int, _ distance: CGFloat) -> CGPoint {
                let angle = start + CGFloat(spoke) / 5 * .pi / 2
                return CGPoint(x: corner.x + cos(angle) * distance, y: corner.y + sin(angle) * distance)
            }
            for spoke in 0 ... 5 {
                path.move(to: corner)
                path.addLine(to: point(spoke, reach))
            }
            for ring in 1 ... 6 {
                let distance = reach * CGFloat(ring) / 6.5
                path.move(to: point(0, distance))
                for spoke in 1 ... 5 {
                    let angle = start + (CGFloat(spoke) - 0.5) / 5 * .pi / 2
                    let control = CGPoint(x: corner.x + cos(angle) * distance * 0.88, y: corner.y + sin(angle) * distance * 0.88)
                    path.addQuadCurve(to: point(spoke, distance), control: control)
                }
            }
        }
        return path
    }

    private func circuit(in size: CGSize) -> Path {
        var path = Path()
        for index in 0 ..< 26 {
            let seed = index * 4
            var position = CGPoint(x: size.width * noise(seed), y: size.height * noise(seed + 1))
            path.addEllipse(in: CGRect(x: position.x - 3, y: position.y - 3, width: 6, height: 6))
            path.move(to: position)
            let direction: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            position.x += direction * (30 + 50 * noise(seed + 2))
            path.addLine(to: position)
            position = CGPoint(x: position.x + direction * 18, y: position.y + 18)
            path.addLine(to: position)
            position.x += direction * (30 + 60 * noise(seed + 3))
            path.addLine(to: position)
        }
        return path
    }

    private func petals(in size: CGSize) -> Path {
        var path = Path()
        for index in 0 ..< 46 {
            let length = 10 + 16 * noise(index * 4)
            var petal = Path()
            petal.move(to: CGPoint(x: 0, y: -length))
            petal.addQuadCurve(to: CGPoint(x: 0, y: length), control: CGPoint(x: length, y: 0))
            petal.addQuadCurve(to: CGPoint(x: 0, y: -length), control: CGPoint(x: -length * 0.7, y: 0))
            let position = CGAffineTransform(
                translationX: size.width * noise(index * 4 + 1), y: size.height * noise(index * 4 + 2)
            )
            path.addPath(petal, transform: position.rotated(by: .pi * 2 * noise(index * 4 + 3)))
        }
        return path
    }

    /// Bewegungslinien, die auf einen Punkt zulaufen.
    private func speedLines(in size: CGSize) -> Path {
        let center = CGPoint(x: size.width * 0.72, y: size.height * 0.2)
        let reach = size.width + size.height
        var path = Path()
        for index in 0 ..< 70 {
            let angle = CGFloat(index) / 70 * .pi * 2 + 0.05 * noise(index)
            let width = 0.006 + 0.022 * noise(index + 100)
            let start = 90 + 150 * noise(index + 200)
            path.addPath(Path(closed: [
                CGPoint(x: center.x + cos(angle) * start, y: center.y + sin(angle) * start),
                CGPoint(x: center.x + cos(angle - width) * reach, y: center.y + sin(angle - width) * reach),
                CGPoint(x: center.x + cos(angle + width) * reach, y: center.y + sin(angle + width) * reach),
            ]))
        }
        return path
    }

    /// Gitter in Fluchtperspektive wie in alten Videospielen.
    private func grid(in size: CGSize) -> Path {
        let horizon = size.height * 0.55
        let depth = size.height - horizon
        var path = Path()
        for index in 0 ... 14 {
            let y = horizon + depth * pow(CGFloat(index) / 14, 2)
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
        for index in -14 ... 14 {
            path.move(to: CGPoint(x: size.width / 2 + CGFloat(index) * size.width * 0.05, y: horizon))
            path.addLine(to: CGPoint(x: size.width / 2 + CGFloat(index) * size.width * 0.3, y: size.height))
        }
        return path
    }

    /// Rasterpunkte wie im gedruckten Comic, nach unten hin größer.
    private func dots(in size: CGSize) -> Path {
        let step: CGFloat = 28
        var path = Path()
        for row in 0 ... Int(size.height / (step / 2)) {
            let y = CGFloat(row) * step / 2
            let radius = 1.5 + 5 * y / max(size.height, 1)
            let shift = row.isMultiple(of: 2) ? 0 : step / 2
            for column in 0 ... Int(size.width / step) + 1 {
                let x = CGFloat(column) * step + shift
                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
        }
        return path
    }

    private func stripes(in size: CGSize) -> Path {
        let width: CGFloat = 26
        var path = Path()
        for x in stride(from: -size.height, through: size.width, by: width * 2) {
            path.addPath(Path(closed: [
                CGPoint(x: x, y: size.height),
                CGPoint(x: x + size.height, y: 0),
                CGPoint(x: x + size.height + width, y: 0),
                CGPoint(x: x + width, y: size.height),
            ]))
        }
        return path
    }
}

// MARK: - Rahmen und Kästen

private struct ThemedFrame: ViewModifier {
    @Environment(\.theme) private var theme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .clipShape(shape)
            .overlay { shape.stroke(line.color, lineWidth: line.width) }
            .background { shadow }
    }

    private var frame: StyleSpec.Frame { theme.style.spec.frame }

    private var shape: AnyShape {
        switch frame {
        case .comic: AnyShape(RoundedRectangle(cornerRadius: cornerRadius))
        case .cut, .circuit: AnyShape(CutCornerShape(cut: cornerRadius))
        case .soft: AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .glass, .orbit: AnyShape(RoundedRectangle(cornerRadius: cornerRadius + 8, style: .continuous))
        case .bubble: AnyShape(RoundedRectangle(cornerRadius: cornerRadius + 12, style: .continuous))
        case .pixel, .manga: AnyShape(Rectangle())
        case .gold: AnyShape(RoundedRectangle(cornerRadius: 4))
        case .drip: AnyShape(DripShape())
        case .sketch: AnyShape(WobblyShape())
        }
    }

    private var line: (color: Color, width: CGFloat) {
        let palette = theme.palette
        let isThick = theme.hasThickOutlines
        return switch frame {
        case .comic: (theme.outline, theme.outlineWidth)
        case .cut: (palette.highlight.color, isThick ? 3 : 1.5)
        case .soft: (palette.background.text.opacity(0.12), isThick ? 2 : 1)
        case .pixel: (palette.highlight.color, isThick ? 2.5 : 1)
        case .gold: (palette.accent.color.opacity(0.7), isThick ? 2 : 1)
        case .manga: (theme.outline, isThick ? 5 : 2)
        case .orbit: (palette.highlight.color.opacity(0.8), isThick ? 3 : 1.5)
        case .drip: (palette.accent.color, isThick ? 3 : 1.5)
        case .bubble: (.white, isThick ? 6 : 4)
        case .glass: (.white.opacity(0.5), isThick ? 2.5 : 1)
        case .sketch: (theme.outline, isThick ? 3 : 1.8)
        case .circuit: (palette.accent.color, isThick ? 3 : 1.5)
        }
    }

    @ViewBuilder
    private var shadow: some View {
        let palette = theme.palette
        switch frame {
        case .comic: shape.fill(theme.outline).offset(x: theme.depth, y: theme.depth)
        case .cut: shape.fill(palette.accent.color).offset(x: -3, y: 4)
        case .pixel: shape.fill(palette.accent.color).offset(x: 4, y: 4)
        case .soft, .gold: shape.fill(.black.opacity(0.35)).blur(radius: 9).offset(y: 5)
        case .glass: shape.fill(.black.opacity(0.22)).blur(radius: 14).offset(y: 8)
        case .orbit: shape.fill(palette.highlight.color.opacity(0.55)).blur(radius: 12)
        case .drip: shape.fill(palette.accent.color.opacity(0.4)).blur(radius: 10)
        case .bubble: shape.fill(palette.accent.color.opacity(0.35)).blur(radius: 5).offset(y: 6)
        case .circuit: shape.fill(palette.highlight.color).offset(x: 3, y: 3)
        case .manga: Rectangle().fill(.white).padding(-7)
        case .sketch: shape.stroke(theme.outline.opacity(0.35), lineWidth: 1.5).offset(x: 2.5, y: 2)
        }
    }
}

private struct ThemedPanel: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let frame = theme.style.spec.frame
        content
            .foregroundStyle(theme.palette.surface.text)
            .padding(16)
            // Unten braucht der tropfende Rand etwas mehr Platz.
            .padding(.bottom, frame == .drip ? 12 : 0)
            .background {
                if frame == .glass {
                    Rectangle().fill(.ultraThinMaterial).overlay { theme.palette.surface.color.opacity(0.35) }
                } else {
                    theme.palette.surface.color
                }
            }
            .themedFrame(cornerRadius: 18)
    }
}

/// Weiße Schrift, die auf jedem Bild lesbar bleibt.
private struct ThemedLettering: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let ink = Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18)
        let text = content.foregroundStyle(.white)
        switch theme.style.spec.lettering {
        case .outlined:
            text
                .shadow(color: ink, radius: 0, x: 2, y: 2)
                .shadow(color: ink, radius: 0, x: -2, y: -2)
                .shadow(color: ink, radius: 0, x: 2, y: -2)
                .shadow(color: ink, radius: 0, x: -2, y: 2)
        case .accent:
            text.shadow(color: theme.palette.accent.color, radius: 0, x: 3, y: 3).shadow(color: .black, radius: 5)
        case .glow:
            text.shadow(color: .black, radius: 2).shadow(color: theme.palette.accent.color, radius: 9)
                .shadow(color: .black.opacity(0.7), radius: 12)
        case .soft:
            text.shadow(color: .black.opacity(0.9), radius: 3).shadow(color: .black.opacity(0.6), radius: 14)
        }
    }
}

private struct ThemedPage: ViewModifier {
    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .scrollContentBackground(.hidden)
            #endif
            .background { ThemedBackground() }
    }
}

private struct ThemedRows: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        #if os(tvOS)
        // tvOS hebt die gewählte Zeile selbst hell hervor. Eigene Farben würden das überdecken.
        content.tint(nil as Color?)
        #else
        content
            .foregroundStyle(theme.palette.surface.text)
            .listRowBackground(theme.palette.surface.color)
        #endif
    }
}

extension View {
    func themedFrame(cornerRadius: CGFloat = 14) -> some View { modifier(ThemedFrame(cornerRadius: cornerRadius)) }
    func themedPanel() -> some View { modifier(ThemedPanel()) }
    func themedLettering() -> some View { modifier(ThemedLettering()) }
    /// Hintergrund für ganze Seiten.
    func themedPage() -> some View { modifier(ThemedPage()) }
    /// Farben für die Zeilen einer Liste oder eines Formulars.
    func themedRows() -> some View { modifier(ThemedRows()) }
}

// MARK: - Knöpfe

struct ThemedButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        ThemedButtonBody(configuration: configuration, isProminent: isProminent)
    }
}

extension ButtonStyle where Self == ThemedButtonStyle {
    static var themed: ThemedButtonStyle { ThemedButtonStyle() }
    static var themedProminent: ThemedButtonStyle { ThemedButtonStyle(isProminent: true) }
}

private struct ThemedButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isProminent: Bool

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        let shape = theme.buttonShape.shape
        let color = isProminent ? theme.palette.accent : theme.palette.surface
        let look = theme.buttonLook
        let depth = look == .comic ? theme.depth : 0
        let press = configuration.isPressed ? depth : 0

        configuration.label
            .font(.system(.headline, weight: theme.style.spec.lettering == .soft ? .semibold : .heavy))
            .italic(theme.style.spec.isItalic)
            .foregroundStyle(look == .outline ? theme.palette.background.text : color.text)
            .padding(.horizontal, (theme.buttonShape == .slanted ? 26 : 18) * Metrics.controlScale)
            .frame(minHeight: 46 * Metrics.controlScale)
            .background {
                if look == .glass {
                    shape.fill(.ultraThinMaterial).overlay { shape.fill(color.color.opacity(isProminent ? 0.75 : 0.25)) }
                } else {
                    shape.fill(look == .outline ? color.color.opacity(0.18) : color.color)
                }
            }
            .overlay {
                switch look {
                case .comic: shape.stroke(theme.outline, lineWidth: theme.outlineWidth)
                case .outline: shape.stroke(outlineColor, lineWidth: theme.hasThickOutlines ? 2.5 : 1.5)
                case .glow, .glass: shape.stroke(.white.opacity(0.7), lineWidth: 1.5)
                case .flat: EmptyView()
                }
            }
            .background {
                if depth > 0 { shape.fill(theme.outline).offset(y: depth - press) }
            }
            .shadow(color: look == .glow && isProminent ? color.color.opacity(0.8) : .clear, radius: 10)
            .offset(y: press)
            .contentShape(shape)
            .overlay { if isFocused { FocusRing(shape: shape) } }
            .scaleEffect(isFocused ? 1.08 : configuration.isPressed && depth == 0 ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.spring(duration: 0.15), value: configuration.isPressed)
            .animation(.spring(duration: 0.2), value: isFocused)
    }

    private var outlineColor: Color {
        isProminent ? theme.palette.accent.color : theme.palette.background.text.opacity(0.6)
    }
}

/// Drückt sich beim Antippen leicht ein. Für Kacheln, die ihren Rahmen selbst mitbringen.
struct SquishButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SquishButtonBody(configuration: configuration)
    }
}

private struct SquishButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .overlay { if isFocused { FocusRing(shape: RoundedRectangle(cornerRadius: 16)) } }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
            .animation(.spring(duration: 0.2), value: isFocused)
    }
}

/// Rahmen um das, was mit der Fernbedienung gerade ausgewählt ist. Auf iPhone und iPad unsichtbar.
private struct FocusRing<Outline: Shape>: View {
    let shape: Outline
    @Environment(\.theme) private var theme

    var body: some View {
        if Metrics.showsFocusRing {
            shape.stroke(theme.palette.highlight.color, lineWidth: 6)
                .shadow(color: .black.opacity(0.6), radius: 4)
                .padding(-9)
        }
    }
}

// MARK: - Beschriftung

/// Überschrift eines Abschnitts, je Stil anders gestaltet.
struct SectionTitle: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        styled.lineLimit(1).minimumScaleFactor(0.7).accessibilityElement(children: .ignore).accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var styled: some View {
        let palette = theme.palette
        let onPage = palette.background.text
        switch theme.style.spec.heading {
        case .sticker:
            Text(text).font(.system(.title3, weight: .black)).foregroundStyle(palette.highlight.text)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(palette.highlight.color)
                .themedFrame(cornerRadius: 10)
                .rotationEffect(.degrees(-1.5))
        case .ribbon:
            Text(text).font(.system(.title2, weight: .black)).fontWidth(.condensed).italic()
                .foregroundStyle(palette.accent.text)
                .padding(.leading, 18).padding(.trailing, 28).padding(.vertical, 5)
                .background {
                    SlantedShape().fill(palette.highlight.color).offset(x: 7, y: 4)
                    SlantedShape().fill(palette.accent.color)
                }
        case .caption:
            Text(text.uppercased()).font(.system(.title3, weight: .black)).fontWidth(.compressed)
                .foregroundStyle(palette.surface.color)
                .padding(.leading, 14).padding(.trailing, 24).padding(.vertical, 7)
                .background(palette.accent.color)
                .overlay(alignment: .bottomTrailing) { Rectangle().fill(palette.highlight.color).frame(width: 12, height: 12) }
        case .plain:
            Text(text).font(.system(.title2, weight: .bold)).foregroundStyle(onPage)
        case .terminal:
            Text("▶ " + text.uppercased()).font(.system(.title3, weight: .bold))
                .foregroundStyle(palette.highlight.color)
                .shadow(color: palette.highlight.color.opacity(0.8), radius: 7)
        case .rule:
            HStack(spacing: 12) {
                Rectangle().fill(palette.accent.color).frame(width: 3, height: 24)
                Text(text).font(.system(.title2, weight: .semibold)).foregroundStyle(onPage)
                Rectangle().fill(palette.accent.color.opacity(0.5)).frame(height: 1)
            }
        case .orbit:
            HStack(spacing: 10) {
                Circle().fill(palette.accent.color).frame(width: 16)
                    .overlay { Ellipse().stroke(palette.highlight.color, lineWidth: 2).frame(width: 30, height: 9).rotationEffect(.degrees(-20)) }
                    .frame(width: 30)
                Text(text).font(.system(.title3, weight: .bold)).kerning(1.5).foregroundStyle(onPage)
            }
        case .glow:
            Text(text).font(.system(.title2, weight: .black)).italic()
                .foregroundStyle(palette.accent.color)
                .shadow(color: palette.accent.color.opacity(0.9), radius: 8)
                .rotationEffect(.degrees(-1))
        case .candy:
            Text(text).font(.system(.title3, weight: .black)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .background { Capsule().fill(palette.accent.color).overlay { Capsule().stroke(.white, lineWidth: 4) } }
                .shadow(color: palette.accent.color.opacity(0.4), radius: 4, y: 4)
        case .glass:
            Text(text).font(.system(.title3, weight: .semibold)).foregroundStyle(onPage)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background { Capsule().fill(.ultraThinMaterial).overlay { Capsule().stroke(.white.opacity(0.45)) } }
        case .marker:
            Text(text).font(.system(.title2, weight: .bold)).foregroundStyle(onPage)
                .padding(.horizontal, 6)
                .background(alignment: .bottom) { WobblyShape().fill(palette.highlight.color).frame(height: 14) }
        case .hazard:
            HStack(spacing: 0) {
                Text("//").padding(.horizontal, 8).padding(.vertical, 5)
                    .foregroundStyle(palette.accent.color).background(palette.surface.color)
                Text(text.uppercased()).padding(.horizontal, 10).padding(.vertical, 5)
                    .foregroundStyle(palette.accent.text).background(palette.accent.color)
            }
            .font(.system(.headline, weight: .black))
            .clipShape(CutCornerShape(cut: 9))
        }
    }
}

/// Überschrift oder Hinweis in einer Liste.
struct ListNote: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        #if os(tvOS)
        // Das Grau des Systems geht auf farbigem Grund unter.
        Text(text).foregroundStyle(theme.palette.background.text.opacity(0.8))
        #else
        Text(text)
        #endif
    }
}

extension Section where Parent == ListNote, Content: View, Footer == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { ListNote(title) })
    }
}

struct Sticker: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        let palette = theme.palette
        let label = Text(text).font(.system(.caption, weight: .heavy)).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
        switch theme.style.spec.sticker {
        case .pill:
            label.foregroundStyle(palette.highlight.text)
                .background(palette.highlight.color, in: Capsule())
                .overlay { Capsule().stroke(theme.outline, lineWidth: theme.hasThickOutlines ? 2 : 0) }
        case .slanted:
            label.italic().foregroundStyle(palette.highlight.text).padding(.horizontal, 4)
                .background(palette.highlight.color, in: SlantedShape())
        case .soft:
            label.foregroundStyle(palette.surface.text)
                .background(palette.surface.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .boxed:
            label.foregroundStyle(palette.accent.color).background(palette.background.color.opacity(0.6))
                .overlay { Rectangle().stroke(palette.accent.color, lineWidth: 1.5) }
        case .inverted:
            label.foregroundStyle(palette.accent.text).background(palette.accent.color)
        case .glass:
            label.foregroundStyle(.white).background(.ultraThinMaterial, in: Capsule())
                .overlay { Capsule().stroke(.white.opacity(0.5)) }
        case .marker:
            label.foregroundStyle(palette.highlight.text).background(palette.highlight.color, in: WobblyShape())
        }
    }
}

/// Pluuu im Kostüm des gewählten Stils.
struct ThemedFigure: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Image("P-\(theme.style.rawValue)").resizable().scaledToFit()
    }
}

/// Das Maskottchen mit einem Hinweis, für leere Seiten und Fehler.
struct MascotMessage<Actions: View>: View {
    let title: String
    var message: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            ThemedFigure().frame(width: 130, height: 130).accessibilityHidden(true)
            Text(title).font(.system(.title2, weight: .black))
            if let message { Text(message).font(.callout) }
            actions
        }
        .multilineTextAlignment(.center)
        .padding(30)
    }
}

extension MascotMessage where Actions == EmptyView {
    init(title: String, message: String? = nil) {
        self.init(title: title, message: message) { EmptyView() }
    }
}

// MARK: - Anordnung

/// Setzt Elemente nebeneinander und bricht um, wenn die Zeile voll ist. So wird nie eine Seite breiter
/// als der Bildschirm.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10 * Metrics.gapScale

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let origins = arrange(subviews, width: bounds.width).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var position = CGPoint.zero
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if position.x > 0, position.x + size.width > width {
                position = CGPoint(x: 0, y: position.y + rowHeight + spacing)
                rowHeight = 0
            }
            origins.append(position)
            usedWidth = max(usedWidth, position.x + size.width)
            position.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (origins, CGSize(width: usedWidth, height: position.y + rowHeight))
    }
}
