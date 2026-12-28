import SwiftUI

/// Hier gestaltet man die App selbst: Farben, Knöpfe und Hintergrund. Alles wirkt sofort.
struct DesignView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var design = app.design
        Form {
            Section { preview }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            Section {
                StylePicker(selection: design.theme.style) { style in
                    guard let style else { return }
                    withAnimation {
                        design.theme = design.theme.switched(to: style)
                        // Folgt der Player der App, bekommt er auch ihre Zeitleiste.
                        if design.player.style == nil { design.player.apply(nil, app: style) }
                    }
                }
            } header: {
                ListNote("Stil")
            } footer: {
                ListNote("Ein neuer Stil bringt passende Farben und Knöpfe mit. Danach kannst du alles einzeln ändern.")
            }
            .themedRows()

            Section(title: "Farbthema") {
                ScrollView(.horizontal) {
                    HStack(spacing: 14 * Metrics.gapScale) {
                        ForEach(AppTheme.presets) { preset in
                            PresetButton(preset: preset, isSelected: preset.palette == design.theme.palette) {
                                withAnimation { design.theme.palette = preset.palette }
                            }
                        }
                    }
                    .padding(.vertical, 8 + Metrics.ringInset)
                    .padding(.horizontal, 4 + Metrics.ringInset)
                }
                .scrollIndicators(.hidden)
            }
            .themedRows()

            #if os(iOS)
            Section(title: "Eigene Farben") {
                colorPicker("Hintergrund", \.background)
                colorPicker("Kästen", \.surface)
                colorPicker("Knöpfe", \.accent)
                colorPicker("Aufkleber", \.highlight)
            }
            .themedRows()
            #endif

            Section(title: "Knöpfe") {
                Picker("Form", selection: $design.theme.buttonShape) {
                    ForEach(AppTheme.ButtonShape.allCases) { Text($0.title).tag($0) }
                }
                Picker("Stil", selection: $design.theme.buttonLook) {
                    ForEach(AppTheme.ButtonLook.allCases) { Text($0.title).tag($0) }
                }
            }
            .themedRows()

            Section {
                Picker("Animationen in der App", selection: $design.theme.liveliness) {
                    ForEach(AppTheme.Liveliness.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                ListNote("Wie Seiten, Kacheln und Knöpfe auftreten.")
            }
            .themedRows()

            Section {
                Picker("Bewegung", selection: $design.theme.motion) {
                    ForEach(AppTheme.Motion.allCases) { Text($0.title).tag($0) }
                }
                if design.theme.motion != .off {
                    Picker("Tempo", selection: $design.theme.motionSpeed) {
                        ForEach(AppTheme.Level.allCases) { Text($0.speedTitle).tag($0) }
                    }
                    Picker("Menge", selection: $design.theme.motionAmount) {
                        ForEach(AppTheme.Level.allCases) { Text($0.amountTitle).tag($0) }
                    }
                }
            } header: {
                ListNote("Animierter Hintergrund")
            } footer: {
                ListNote("Im Stromsparmodus und bei „Bewegung reduzieren“ steht der Hintergrund still.")
            }
            .themedRows()

            Section(title: "Zeichenstil") {
                Picker("Muster", selection: $design.theme.pattern) {
                    ForEach(AppTheme.Pattern.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Dicke Konturen", isOn: $design.theme.hasThickOutlines)
            }
            .themedRows()

            Section {
                Button("Alles zurücksetzen", role: .destructive) { withAnimation { design.theme = .standard(for: design.theme.style) } }
            }
            .themedRows()
        }
        .themedPage()
        .navigationTitle("Aussehen")
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                SectionTitle("So sieht es aus")
                Spacer()
                MascotView().frame(width: 72, height: 72)
            }
            FlowLayout {
                Button {} label: { Label("Abspielen", systemImage: "play.fill") }.buttonStyle(.themedProminent)
                Button("Von vorn") {}.buttonStyle(.themed)
            }
            FlowLayout(spacing: 8) { ForEach(["2025", "4K", "Dolby Vision"], id: \.self) { Sticker($0) } }
            Text("Texte stehen in Kästen wie diesem.").frame(maxWidth: .infinity, alignment: .leading).themedPanel()
        }
        .padding(8)
    }

    #if os(iOS)
    private func colorPicker(_ title: String, _ part: WritableKeyPath<AppTheme.Palette, RGB>) -> some View {
        ColorPicker(title, selection: Binding {
            app.design.theme.palette[keyPath: part].color
        } set: {
            app.design.theme.palette[keyPath: part] = RGB($0)
        }, supportsOpacity: false)
    }
    #endif
}

private struct PresetButton: View {
    let preset: AppTheme.Preset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    preset.palette.background.color
                    HStack(spacing: -8) {
                        ForEach([preset.palette.surface, preset.palette.accent, preset.palette.highlight], id: \.self) {
                            Circle().fill($0.color).overlay { Circle().stroke(.black, lineWidth: 2) }.frame(width: 26)
                        }
                    }
                }
                .frame(width: 92, height: 58)
                .themedFrame(cornerRadius: 12)
                Label(preset.name, systemImage: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(.caption, weight: .bold))
            }
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
