import SwiftUI

/// Hier zieht man die Figur an, färbt sie um und legt fest, wie sie sich verhält. Alles wirkt sofort.
struct MascotDesignView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var cue = MascotCue()

    var body: some View {
        @Bindable var design = app.design
        Form {
            Section { stage }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            Section(title: "Name") {
                TextField("Name der Figur", text: $design.mascot.name).autocorrectionDisabled()
            }
            .themedRows()

            Section {
                tiles("Passend zum Stil", \.costume)
            } header: {
                ListNote("Kostüm")
            } footer: {
                ListNote("„Passend zum Stil“ zieht die Figur um, sobald du der App einen anderen Stil gibst.")
            }
            .themedRows()

            Section(title: "Kopf") { tiles("Vom Kostüm", \.head) }.themedRows()
            Section(title: "Brille") { tiles("Vom Kostüm", \.glasses) }.themedRows()
            Section(title: "Dazu") { tiles("Vom Kostüm", \.extra) }.themedRows()
            Section(title: "Augen") { tiles("Vom Kostüm", \.eyes) }.themedRows()
            Section(title: "Muster") { tiles("Vom Kostüm", \.skin) }.themedRows()

            #if os(iOS)
            Section(title: "Farben") {
                Toggle("Eigene Farben", isOn: $design.mascot.usesOwnColors.animation())
                if design.mascot.usesOwnColors {
                    colorPicker("Körper", \.body)
                    colorPicker("Blatt", \.leaf)
                    colorPicker("Schnabel", \.beak)
                }
            }
            .themedRows()
            #endif

            Section {
                Picker("Bewegung", selection: $design.mascot.temper) {
                    ForEach(MascotLook.Temper.allCases) { Text($0.title).tag($0) }
                }
                Picker("Tempo", selection: $design.mascot.speed) {
                    ForEach(AppTheme.Level.allCases) { Text($0.speedTitle).tag($0) }
                }
                Toggle("Sprechblasen", isOn: $design.mascot.talks)
            } header: {
                ListNote("Verhalten")
            } footer: {
                ListNote("Passiert lange nichts, schläft die Figur ein.")
            }
            .themedRows()

            Section {
                Button("Alles zurücksetzen", role: .destructive) {
                    design.mascot = MascotLook()
                    cue.play(.spin)
                }
            }
            .themedRows()
        }
        .themedPage()
        .navigationTitle("Deine Figur")
    }

    private var stage: some View {
        VStack(spacing: 18 * Metrics.gapScale) {
            MascotView(cue: cue).frame(width: 170 * Metrics.controlScale, height: 170 * Metrics.controlScale)
                .padding(.top, 34 * Metrics.controlScale)
            FlowLayout {
                Button {
                    app.design.mascot = app.design.mascot.shuffled()
                    cue.play(.party)
                } label: {
                    Label("Überrasch mich!", systemImage: "wand.and.stars")
                }
                .buttonStyle(.themedProminent)
                Button("Hüpfen") { cue.play(.hop) }.buttonStyle(.themed)
                Button("Drehen") { cue.play(.spin) }.buttonStyle(.themed)
                Button("Herzen") { cue.play(.love) }.buttonStyle(.themed)
                Button("Party") { cue.play(.party) }.buttonStyle(.themed)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(8)
    }

    /// Auswahl als Reihe kleiner Figuren. Jede zeigt, wie die eigene damit aussähe.
    private func tiles<Part: MascotPart>(_ automatic: String, _ key: WritableKeyPath<MascotLook, Part?>) -> some View {
        let choices: [Part?] = [nil] + Array(Part.allCases).map(Optional.some)
        let scale = Metrics.controlScale
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 14 * Metrics.gapScale) {
                ForEach(choices, id: \.self) { choice in
                    let isSelected = app.design.mascot[keyPath: key] == choice
                    Button {
                        app.design.mascot[keyPath: key] = choice
                        cue.play(.nod)
                    } label: {
                        VStack(spacing: 8) {
                            MascotView(look: changed(key, to: choice), isAlive: false)
                                .frame(width: 66 * scale, height: 66 * scale)
                                .frame(width: 98 * scale, height: 88 * scale)
                                .background(theme.palette.background.color)
                                .themedFrame(cornerRadius: 12)
                            Label(choice?.title ?? automatic, systemImage: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(.caption, weight: .bold)).lineLimit(1)
                        }
                    }
                    .buttonStyle(SquishButtonStyle())
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 8 + Metrics.ringInset)
            .padding(.horizontal, 4 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
    }

    private func changed<Part>(_ key: WritableKeyPath<MascotLook, Part?>, to choice: Part?) -> MascotLook {
        var look = app.design.mascot
        look[keyPath: key] = choice
        return look
    }

    #if os(iOS)
    private func colorPicker(_ title: String, _ part: WritableKeyPath<MascotLook, RGB>) -> some View {
        ColorPicker(title, selection: Binding {
            app.design.mascot[keyPath: part].color
        } set: {
            app.design.mascot[keyPath: part] = RGB($0)
        }, supportsOpacity: false)
    }
    #endif
}
