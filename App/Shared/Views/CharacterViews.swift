import JellyfinKit
import SwiftUI
import TrackerKit

/// Folgen und Charaktere einer Anime-Serie, oben wechselt man dazwischen.
struct AnimeSections: View {
    let client: JellyfinClient
    let series: JellyfinItem

    @State private var showsCharacters = false

    init(client: JellyfinClient, series: JellyfinItem) {
        self.client = client
        self.series = series
        #if DEBUG
        _showsCharacters = State(initialValue: Demo.screen == .characters)
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12 * Metrics.gapScale) {
                tab("Folgen", "play.tv.fill", isOn: !showsCharacters) { showsCharacters = false }
                tab("Charaktere", "sparkles", isOn: showsCharacters) { showsCharacters = true }
            }
            #if os(tvOS)
            .focusSection()
            #endif
            if showsCharacters { CharacterSection(item: series) } else { SeriesSection(client: client, series: series) }
        }
    }

    private func tab(_ title: String, _ symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(ThemedButtonStyle(isProminent: isOn))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Die Figuren eines Anime mit Bild, Namen und dem, was sie können.
struct CharacterSection: View {
    let item: JellyfinItem

    @Environment(AppModel.self) private var app
    @State private var characters: [AnimeCharacter]?
    @State private var failure: String?

    var body: some View {
        Group {
            if let failure {
                FailureView(message: failure) { Task { await load() } }.frame(maxWidth: .infinity)
            } else if let characters, characters.isEmpty {
                MascotMessage(title: "Keine Charaktere gefunden", message: "AniList kennt diesen Anime nicht unter diesem Namen.").frame(maxWidth: .infinity)
            } else if let characters {
                VStack(alignment: .leading, spacing: 16) {
                    SectionTitle("Charaktere · \(characters.count)")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.showsFocusRing ? 460 : 260), spacing: 10 * Metrics.gapScale)], spacing: 10 * Metrics.gapScale) {
                        ForEach(characters) { CharacterCard(character: $0) }
                    }
                    Text("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.").font(.caption.weight(.semibold)).opacity(0.7)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(30)
            }
        }
        .task { if characters == nil { await load() } }
    }

    private func load() async {
        failure = nil
        do {
            let found = try await app.characters.load(item)
            characters = found
            // Die Hauptfiguren gleich auf Deutsch, alle anderen erst, wenn man sie öffnet.
            for character in found.filter(\.isMain).prefix(8) { await app.characters.translate(character.powers ?? character.about, isAutomatic: true) }
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

private struct CharacterCard: View {
    let character: AnimeCharacter

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private var kind: String {
        if character.powers != nil { return "Kräfte" }
        return character.about == nil ? "noch keine Beschreibung" : "kurz vorgestellt"
    }

    var body: some View {
        let text = character.powers ?? character.about
        Button { app.character = character } label: {
            HStack(alignment: .top, spacing: 10) {
                RemoteImage(url: character.image)
                    .frame(width: 55 * Metrics.controlScale, height: 78 * Metrics.controlScale)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(character.name).font(.system(.subheadline, weight: .black)).lineLimit(1)
                    Text("\(character.isMain ? "Hauptfigur" : "Nebenfigur") · \(kind)").font(.caption2.bold()).opacity(0.7).lineLimit(1)
                    if let text { Text(app.characters.text(text)).font(.caption).opacity(0.9).lineLimit(2) }
                    Spacer(minLength: 0)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(8)
            .foregroundStyle(theme.palette.surface.text)
            .background(theme.palette.surface.color)
            .themedFrame(cornerRadius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityElement(children: .combine)
    }
}

/// Eine Figur groß, mit allem, was über sie bekannt ist.
struct CharacterSheet: View {
    let character: AnimeCharacter

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        SheetPage {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                    RemoteImage(url: character.image)
                        .frame(width: 92 * Metrics.controlScale, height: 132 * Metrics.controlScale)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(character.name).font(.system(.title2, weight: .black)).minimumScaleFactor(0.7)
                        if let native = character.nativeName { Text(native).font(.callout.bold()).opacity(0.75) }
                        Sticker(character.isMain ? "Hauptfigur" : "Nebenfigur")
                    }
                }
                part("Kräfte", character.powers)
                part("Über die Figur", character.about)
                if character.powers == nil {
                    Text(character.about == nil ? "AniList hat zu dieser Figur noch keinen Text." : "Zu Kräften steht bei AniList nichts.").font(.footnote.weight(.semibold)).opacity(0.75)
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(character.facts, id: \.self) { Text("\($0.label): \($0.value)") }
                    if let voice = character.voice { Text("Stimme: \(voice)") }
                }
                .font(.footnote.weight(.semibold)).opacity(0.85)
            }
        }
        .task {
            await app.characters.translate(character.powers, isAutomatic: false)
            await app.characters.translate(character.about, isAutomatic: false)
        }
    }

    @ViewBuilder
    private func part(_ title: String, _ text: String?) -> some View {
        if let text {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline.weight(.black))
                Text(app.characters.text(text)).font(.body)
            }
        }
    }
}

/// Rahmen für ein Fenster mit einer Sache darin: Hintergrund, Rand und ein Knopf zum Schließen.
struct SheetPage<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                #if os(iOS)
                HStack {
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.headline.weight(.black)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(SquishButtonStyle()).accessibilityLabel("Schließen")
                }
                .padding(.bottom, -28)
                #endif
                content
                #if os(tvOS)
                // Ohne etwas zum Auswählen ließe sich ein langer Text nicht verschieben.
                Button("Schließen") { dismiss() }.buttonStyle(.themed)
                #endif
            }
            .frame(maxWidth: 760 * Metrics.controlScale, alignment: .leading)
            .padding(22 * Metrics.controlScale)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(theme.palette.background.text)
        .background { theme.palette.background.color.ignoresSafeArea() }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}
