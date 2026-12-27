import SwiftUI

// MARK: - Hintergrund

struct ComicBackground: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            theme.palette.background.color
            Canvas { context, size in
                context.fill(pattern(in: size), with: .color(theme.palette.background.text.opacity(0.09)))
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func pattern(in size: CGSize) -> Path {
        switch theme.pattern {
        case .dots: dots(in: size)
        case .stripes: stripes(in: size)
        case .none: Path()
        }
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

private struct ComicFrame: ViewModifier {
    @Environment(\.theme) private var theme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        content
            .clipShape(shape)
            .overlay { shape.stroke(theme.outline, lineWidth: theme.outlineWidth) }
            .background { shape.fill(theme.outline).offset(x: theme.depth, y: theme.depth) }
    }
}

private struct ComicPanel: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(theme.palette.surface.text)
            .padding(16)
            .background(theme.palette.surface.color)
            .comicFrame(cornerRadius: 18)
    }
}

/// Weiße Schrift mit dunklem Rand. Bleibt auf jedem Bild lesbar.
private struct ComicLettering: ViewModifier {
    func body(content: Content) -> some View {
        let ink = Color(.sRGB, red: 0.1, green: 0.04, blue: 0.18)
        content
            .foregroundStyle(.white)
            .shadow(color: ink, radius: 0, x: 2, y: 2)
            .shadow(color: ink, radius: 0, x: -2, y: -2)
            .shadow(color: ink, radius: 0, x: 2, y: -2)
            .shadow(color: ink, radius: 0, x: -2, y: 2)
    }
}

private struct ComicPage: ViewModifier {
    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .scrollContentBackground(.hidden)
            #endif
            .background { ComicBackground() }
    }
}

private struct ComicRows: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(theme.palette.surface.text)
            .listRowBackground(theme.palette.surface.color)
    }
}

extension View {
    func comicFrame(cornerRadius: CGFloat = 14) -> some View { modifier(ComicFrame(cornerRadius: cornerRadius)) }
    func comicPanel() -> some View { modifier(ComicPanel()) }
    func comicLettering() -> some View { modifier(ComicLettering()) }
    /// Hintergrund für ganze Seiten.
    func comicPage() -> some View { modifier(ComicPage()) }
    /// Farben für die Zeilen einer Liste oder eines Formulars.
    func comicRows() -> some View { modifier(ComicRows()) }
}

// MARK: - Knöpfe

struct ComicButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        ComicButtonBody(configuration: configuration, isProminent: isProminent)
    }
}

extension ButtonStyle where Self == ComicButtonStyle {
    static var comic: ComicButtonStyle { ComicButtonStyle() }
    static var comicProminent: ComicButtonStyle { ComicButtonStyle(isProminent: true) }
}

private struct ComicButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isProminent: Bool

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        let shape = theme.buttonShape.shape
        let color = isProminent ? theme.palette.accent : theme.palette.surface
        let isOutline = theme.buttonLook == .outline
        let depth = theme.buttonLook == .comic ? theme.depth : 0
        let press = configuration.isPressed ? depth : 0

        configuration.label
            .font(.system(.headline, design: .rounded, weight: .heavy))
            .foregroundStyle(isOutline ? theme.palette.background.text : color.text)
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .background { shape.fill(isOutline ? Color.clear : color.color) }
            .overlay {
                if theme.buttonLook != .flat {
                    shape.stroke(isOutline ? color.color : theme.outline, lineWidth: theme.outlineWidth)
                }
            }
            .background {
                if depth > 0 { shape.fill(theme.outline).offset(y: depth - press) }
            }
            .offset(y: press)
            .contentShape(shape)
            .scaleEffect(isFocused ? 1.08 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.spring(duration: 0.15), value: configuration.isPressed)
            .animation(.spring(duration: 0.2), value: isFocused)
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

/// Überschrift als schräg geklebter Aufkleber.
struct SectionTitle: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(.title3, design: .rounded, weight: .black))
            .lineLimit(1)
            .foregroundStyle(theme.palette.highlight.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(theme.palette.highlight.color)
            .comicFrame(cornerRadius: 10)
            .rotationEffect(.degrees(-1.5))
            .accessibilityAddTraits(.isHeader)
    }
}

struct Sticker: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .rounded, weight: .heavy))
            .lineLimit(1)
            .foregroundStyle(theme.palette.highlight.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(theme.palette.highlight.color, in: Capsule())
            .overlay { Capsule().stroke(theme.outline, lineWidth: min(theme.outlineWidth, 2)) }
    }
}

/// Das Maskottchen mit einem Hinweis, für leere Seiten und Fehler.
struct MascotMessage<Actions: View>: View {
    let title: String
    var message: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            Image("Mascot").resizable().scaledToFit().frame(width: 130, height: 130).accessibilityHidden(true)
            Text(title).font(.system(.title2, design: .rounded, weight: .black))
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
