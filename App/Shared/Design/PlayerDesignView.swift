import SwiftUI

/// Gestaltet den Player: Stil, Farben, Knöpfe, Leiste und Untertitel, mit Vorschau.
struct PlayerDesignView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var design = app.design
        Form {
            Section { PlayerPreview(look: design.player, theme: design.player.theme(for: design.theme)) }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            Section(title: "Stil") {
                StylePicker(selection: design.player.style, includesAppStyle: true) { style in
                    withAnimation { design.player.apply(style, app: design.theme.style) }
                }
            }
            .themedRows()

            Section(title: "Bedienung") {
                Picker("Knopfgröße", selection: $design.player.buttonSize) {
                    ForEach(PlayerLook.ButtonSize.allCases) { Text($0.title).tag($0) }
                }
                Picker("Zeitleiste", selection: $design.player.bar) {
                    ForEach(PlayerLook.BarStyle.allCases) { Text($0.title).tag($0) }
                }
                Picker("Sprungweite", selection: $design.player.skipSeconds) {
                    ForEach(PlayerLook.skipChoices, id: \.self) { Text("\($0) Sekunden").tag($0) }
                }
                Toggle("Bild- und Tonformat anzeigen", isOn: $design.player.showsFormats)
            }
            .themedRows()

            #if os(iOS)
            Section(title: "Farben") {
                Toggle("Eigene Farben", isOn: $design.player.usesOwnColors.animation())
                if design.player.usesOwnColors {
                    ColorPicker("Play-Knopf und Leiste", selection: color(\.accent), supportsOpacity: false)
                    ColorPicker("Symbole und Schrift", selection: color(\.controls), supportsOpacity: false)
                }
                LabeledContent("Abdunkeln") { Slider(value: $design.player.dimming, in: 0 ... 0.8) }
            }
            .themedRows()

            Section(title: "Untertitel") {
                LabeledContent("Größe") { Slider(value: $design.player.subtitleSize, in: 0.6 ... 1.8) }
                ColorPicker("Farbe", selection: color(\.subtitleColor), supportsOpacity: false)
                Toggle("Dunkler Kasten", isOn: $design.player.hasSubtitleBox)
            }
            .themedRows()
            #endif

            Section {
                Button("Alles zurücksetzen", role: .destructive) { withAnimation { design.player = PlayerLook() } }
            }
            .themedRows()
        }
        .themedPage()
        .navigationTitle("Player gestalten")
    }

    private func color(_ part: WritableKeyPath<PlayerLook, RGB>) -> Binding<Color> {
        Binding { app.design.player[keyPath: part].color } set: { app.design.player[keyPath: part] = RGB($0) }
    }
}

/// Verkleinerter Player mit denselben Bausteinen wie der echte.
private struct PlayerPreview: View {
    let look: PlayerLook
    let theme: AppTheme

    var body: some View {
        ZStack {
            LinearGradient(colors: [.teal, .indigo, .black], startPoint: .top, endPoint: .bottom)
            Color.black.opacity(look.dimming)
            VStack(alignment: .leading, spacing: 8) {
                Text("Nordlicht").font(.headline.weight(.heavy))
                if look.showsFormats { FormatLabels(labels: ["Dolby Vision", "Dolby Atmos"]) }
                Spacer()
                SubtitleText(text: AttributedString("So sehen Untertitel aus."), look: look, size: 17)
                    .frame(maxWidth: .infinity)
                HStack(spacing: 10) {
                    Text("42:16")
                    SeekTrack(fraction: 0.36, bar: look.bar).frame(height: 30)
                    Text("-1:14:44")
                }
                .font(.caption.bold().monospacedDigit())
            }
            .padding(14)
            TransportButtons(look: look, isPlaying: true, isBusy: false, skip: { _ in }, toggle: {})
                .scaleEffect(0.72)
                .offset(y: -8)
        }
        .foregroundStyle(look.controlColor)
        .frame(height: 250)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .environment(\.theme, theme)
        .fontDesign(theme.style.spec.fontDesign)
        .allowsHitTesting(false)
        .padding(.vertical, 6)
    }
}

/// Auswahl der Stile als Kacheln, jede in ihrem eigenen Aussehen.
struct StylePicker: View {
    let selection: AppStyle?
    var includesAppStyle = false
    let select: (AppStyle?) -> Void

    @Environment(\.theme) private var appTheme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14 * Metrics.gapScale) {
                if includesAppStyle { tile(nil, title: "Wie die App", theme: appTheme) }
                ForEach(AppStyle.allCases) { style in
                    tile(style, title: style.title, theme: .standard(for: style))
                }
            }
            .padding(.vertical, 10 + Metrics.ringInset)
            .padding(.horizontal, 6 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
    }

    private func tile(_ style: AppStyle?, title: String, theme: AppTheme) -> some View {
        let isSelected = style == selection
        return Button { select(style) } label: {
            VStack(spacing: 8) {
                VStack(spacing: 2) {
                    ThemedFigure().frame(height: 48 * Metrics.controlScale)
                    Text(title).font(.system(.caption, weight: .heavy)).foregroundStyle(theme.palette.surface.text)
                }
                .frame(width: 104 * Metrics.controlScale, height: 82 * Metrics.controlScale)
                .background(theme.palette.surface.color)
                .themedFrame(cornerRadius: 12)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.callout.bold())
            }
            .environment(\.theme, theme)
            .fontDesign(theme.style.spec.fontDesign)
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
