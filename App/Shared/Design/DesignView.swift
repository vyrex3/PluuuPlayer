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

            Section("Theme") {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(AppTheme.presets) { preset in
                            PresetButton(preset: preset, isSelected: preset.palette == design.theme.palette) {
                                withAnimation { design.theme.palette = preset.palette }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                }
                .scrollIndicators(.hidden)
            }
            .comicRows()

            #if os(iOS)
            Section("Eigene Farben") {
                colorPicker("Hintergrund", \.background)
                colorPicker("Kästen", \.surface)
                colorPicker("Knöpfe", \.accent)
                colorPicker("Aufkleber", \.highlight)
            }
            .comicRows()
            #endif

            Section("Knöpfe") {
                Picker("Form", selection: $design.theme.buttonShape) {
                    ForEach(AppTheme.ButtonShape.allCases) { Text($0.title).tag($0) }
                }
                Picker("Stil", selection: $design.theme.buttonLook) {
                    ForEach(AppTheme.ButtonLook.allCases) { Text($0.title).tag($0) }
                }
            }
            .comicRows()

            Section("Zeichenstil") {
                Picker("Muster", selection: $design.theme.pattern) {
                    ForEach(AppTheme.Pattern.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Dicke Konturen", isOn: $design.theme.hasThickOutlines)
            }
            .comicRows()

            Section {
                Button("Alles zurücksetzen", role: .destructive) { withAnimation { design.theme = .pluuu } }
            }
            .comicRows()
        }
        .comicPage()
        .navigationTitle("Aussehen")
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                SectionTitle("So sieht es aus")
                Spacer()
                Image("Mascot").resizable().scaledToFit().frame(width: 72, height: 72)
            }
            FlowLayout {
                Button {} label: { Label("Abspielen", systemImage: "play.fill") }.buttonStyle(.comicProminent)
                Button("Von vorn") {}.buttonStyle(.comic)
            }
            Text("Texte stehen in Kästen wie diesem.").frame(maxWidth: .infinity, alignment: .leading).comicPanel()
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
                .comicFrame(cornerRadius: 12)
                Label(preset.name, systemImage: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(.caption, design: .rounded, weight: .bold))
            }
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
