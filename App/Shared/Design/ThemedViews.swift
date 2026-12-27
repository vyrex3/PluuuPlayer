import SwiftUI

// MARK: - Formen

/// Parallelogramm, wie bei Einblendungen in Anime.
struct SlantedShape: Shape {
    func path(in rect: CGRect) -> Path {
        let slant = min(rect.height * 0.32, rect.width / 4)
        var path = Path()
        path.addLines([
            CGPoint(x: rect.minX + slant, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX - slant, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
        ])
        path.closeSubpath()
        return path
    }
}

/// Rechteck mit zwei abgeschnittenen Ecken.
struct CutCornerShape: Shape {
    let cut: CGFloat

    func path(in rect: CGRect) -> Path {
        let cut = min(cut, rect.width / 3, rect.height / 3)
        var path = Path()
        path.addLines([
            CGPoint(x: rect.minX + cut, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY - cut), CGPoint(x: rect.maxX - cut, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY + cut),
        ])
        path.closeSubpath()
        return path
    }
}

// MARK: - Hintergrund

struct ThemedBackground: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let palette = theme.palette
        ZStack {
            palette.background.color
            switch theme.pattern {
            case .glow:
                RadialGradient(
                    colors: [palette.accent.color.opacity(0.28), .clear], center: .top, startRadius: 0, endRadius: 620
                )
            case .none:
                EmptyView()
            case .grid:
                Canvas { context, size in
                    context.stroke(grid(in: size), with: .color(palette.accent.color.opacity(0.35)), lineWidth: 1)
                }
            case .petals:
                Canvas { context, size in
                    context.fill(petals(in: size), with: .color(palette.highlight.color.opacity(0.16)))
                }
            case .dots, .stripes, .speedLines:
                Canvas { context, size in
                    context.fill(pattern(in: size), with: .color(palette.background.text.opacity(0.09)))
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func pattern(in size: CGSize) -> Path {
        switch theme.pattern {
        case .stripes: stripes(in: size)
        case .speedLines: speedLines(in: size)
        default: dots(in: size)
        }
    }

    /// Immer dieselben „zufälligen" Zahlen zwischen 0 und 1, damit das Muster nicht flackert.
    private func noise(_ index: Int) -> CGFloat {
        let value = sin(Double(index) * 12.9898) * 43758.5453
        return CGFloat(value - value.rounded(.down))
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
            path.addLines([
                CGPoint(x: center.x + cos(angle) * start, y: center.y + sin(angle) * start),
                CGPoint(x: center.x + cos(angle - width) * reach, y: center.y + sin(angle - width) * reach),
                CGPoint(x: center.x + cos(angle + width) * reach, y: center.y + sin(angle + width) * reach),
            ])
            path.closeSubpath()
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
            path.addLines([
                CGPoint(x: x, y: size.height),
                CGPoint(x: x + size.height, y: 0),
                CGPoint(x: x + size.height + width, y: 0),
                CGPoint(x: x + width, y: size.height),
            ])
            path.closeSubpath()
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
            .overlay { shape.stroke(lineColor, lineWidth: lineWidth) }
            .background { shadow }
    }

    private var shape: AnyShape {
        switch theme.style {
        case .cartoon: AnyShape(RoundedRectangle(cornerRadius: cornerRadius))
        case .anime: AnyShape(CutCornerShape(cut: cornerRadius))
        case .modern: AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .retro: AnyShape(Rectangle())
        case .cinema: AnyShape(RoundedRectangle(cornerRadius: 4))
        }
    }

    private var lineColor: Color {
        let palette = theme.palette
        return switch theme.style {
        case .cartoon: theme.outline
        case .anime: palette.highlight.color
        case .modern: palette.background.text.opacity(0.12)
        case .retro: palette.highlight.color
        case .cinema: palette.accent.color.opacity(0.7)
        }
    }

    private var lineWidth: CGFloat {
        switch theme.style {
        case .cartoon: theme.outlineWidth
        case .retro: theme.hasThickOutlines ? 2.5 : 1
        case .anime: theme.hasThickOutlines ? 3 : 1.5
        case .modern, .cinema: theme.hasThickOutlines ? 2 : 1
        }
    }

    @ViewBuilder
    private var shadow: some View {
        switch theme.style {
        case .cartoon:
            shape.fill(theme.outline).offset(x: theme.depth, y: theme.depth)
        case .anime:
            shape.fill(theme.palette.accent.color).offset(x: -3, y: 4)
        case .retro:
            shape.fill(theme.palette.accent.color).offset(x: 4, y: 4)
        case .modern, .cinema:
            shape.fill(.black.opacity(0.35)).blur(radius: 9).offset(y: 5)
        }
    }
}

private struct ThemedPanel: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(theme.palette.surface.text)
            .padding(16)
            .background(theme.palette.surface.color)
            .themedFrame(cornerRadius: 18)
    }
}

/// Weiße Schrift, die auf jedem Bild lesbar bleibt.
private struct ThemedLettering: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let ink = Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18)
        switch theme.style {
        case .cartoon:
            content
                .foregroundStyle(.white)
                .shadow(color: ink, radius: 0, x: 2, y: 2)
                .shadow(color: ink, radius: 0, x: -2, y: -2)
                .shadow(color: ink, radius: 0, x: 2, y: -2)
                .shadow(color: ink, radius: 0, x: -2, y: 2)
        case .anime, .retro:
            content
                .foregroundStyle(.white)
                .shadow(color: theme.palette.accent.color, radius: 0, x: 3, y: 3)
                .shadow(color: .black, radius: 5)
        case .modern, .cinema:
            content
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.9), radius: 3)
                .shadow(color: .black.opacity(0.6), radius: 14)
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
        content
            .foregroundStyle(theme.palette.surface.text)
            .listRowBackground(theme.palette.surface.color)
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
            .font(.system(.headline, weight: theme.style == .modern ? .semibold : .heavy))
            .italic(theme.style == .anime)
            .foregroundStyle(look == .outline ? theme.palette.background.text : color.text)
            .padding(.horizontal, theme.buttonShape == .slanted ? 26 : 18)
            .frame(minHeight: 46)
            .background { shape.fill(look == .outline ? color.color.opacity(0.18) : color.color) }
            .overlay {
                switch look {
                case .comic: shape.stroke(theme.outline, lineWidth: theme.outlineWidth)
                case .outline: shape.stroke(outlineColor, lineWidth: theme.hasThickOutlines ? 2.5 : 1.5)
                case .glow: shape.stroke(.white.opacity(0.7), lineWidth: 1.5)
                case .flat: EmptyView()
                }
            }
            .background {
                if depth > 0 { shape.fill(theme.outline).offset(y: depth - press) }
            }
            .shadow(color: look == .glow && isProminent ? color.color.opacity(0.8) : .clear, radius: 10)
            .offset(y: press)
            .contentShape(shape)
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
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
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
        styled.lineLimit(1).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var styled: some View {
        let palette = theme.palette
        switch theme.style {
        case .cartoon:
            Text(text)
                .font(.system(.title3, weight: .black))
                .foregroundStyle(palette.highlight.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(palette.highlight.color)
                .themedFrame(cornerRadius: 10)
                .rotationEffect(.degrees(-1.5))
        case .anime:
            Text(text)
                .font(.system(.title2, weight: .black)).fontWidth(.condensed).italic()
                .foregroundStyle(palette.accent.text)
                .padding(.leading, 18)
                .padding(.trailing, 28)
                .padding(.vertical, 5)
                .background {
                    SlantedShape().fill(palette.highlight.color).offset(x: 7, y: 4)
                    SlantedShape().fill(palette.accent.color)
                }
        case .modern:
            Text(text).font(.system(.title2, weight: .bold)).foregroundStyle(palette.background.text)
        case .retro:
            Text("▶ " + text.uppercased())
                .font(.system(.title3, weight: .bold))
                .foregroundStyle(palette.highlight.color)
                .shadow(color: palette.highlight.color.opacity(0.8), radius: 7)
        case .cinema:
            HStack(spacing: 12) {
                Rectangle().fill(palette.accent.color).frame(width: 3, height: 24)
                Text(text).font(.system(.title2, weight: .semibold)).foregroundStyle(palette.background.text)
            }
        }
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
        switch theme.style {
        case .cartoon:
            label.foregroundStyle(palette.highlight.text)
                .background(palette.highlight.color, in: Capsule())
                .overlay { Capsule().stroke(theme.outline, lineWidth: min(theme.outlineWidth, 2)) }
        case .anime:
            label.italic().foregroundStyle(palette.highlight.text)
                .padding(.horizontal, 4)
                .background(palette.highlight.color, in: SlantedShape())
        case .modern:
            label.foregroundStyle(palette.surface.text)
                .background(palette.surface.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .retro, .cinema:
            label.foregroundStyle(palette.accent.color)
                .overlay { Rectangle().stroke(palette.accent.color, lineWidth: 1.5) }
        }
    }
}

/// Maskottchen oder, in den schlichten Stilen, ein Symbol.
struct ThemedFigure: View {
    @Environment(\.theme) private var theme

    var body: some View {
        if theme.style.showsMascot {
            Image("Mascot").resizable().scaledToFit()
        } else {
            Image(systemName: "film").resizable().scaledToFit().scaleEffect(0.5)
                .foregroundStyle(theme.palette.accent.color)
        }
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
    var spacing: CGFloat = 10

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
