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

struct CharacterCard: View {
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

/// Die Figuren in der Fernbedienung: erst die wichtigsten, auf Wunsch alle.
struct RemoteFigures: View {
    let figures: [AnimeCharacter]

    @Environment(AppModel.self) private var app
    @State private var showsAll = false

    private static let first = 6

    var body: some View {
        let isLong = figures.count > Self.first + 1 && !showsAll
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Charaktere · \(figures.count)")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.showsFocusRing ? 460 : 260), spacing: 10 * Metrics.gapScale)], spacing: 10 * Metrics.gapScale) {
                ForEach(isLong ? Array(figures.prefix(Self.first)) : figures) { CharacterCard(character: $0) }
            }
            if isLong {
                Button { showsAll = true } label: { Label("Alle \(figures.count) Charaktere zeigen", systemImage: "chevron.down") }.buttonStyle(.themed)
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
        .task(id: figures.first?.id) {
            for character in figures.filter(\.isMain).prefix(Self.first) { await app.characters.translate(character.powers ?? character.about, isAutomatic: true) }
        }
    }
}

/// Alles über eine Figur, aufgebaut wie bei AniList: Bild, Namen, Beliebtheit, Text und Stimmen. Was etwas verrät, bleibt verdeckt, bis man es antippt.
struct CharacterProfile: View {
    let character: AnimeCharacter

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var revealed: Set<Int> = []

    /// So viel Text übersetzt die App beim Öffnen. Der Rest bleibt Englisch, das Kontingent am Tag ist klein.
    private static let mostLetters = 1200

    var body: some View {
        VStack(alignment: .leading, spacing: 18 * Metrics.gapScale) {
            HStack(alignment: .top, spacing: 18) {
                RemoteImage(url: character.image)
                    .frame(width: 126 * Metrics.controlScale, height: 180 * Metrics.controlScale)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 8) {
                    Text(character.name).font(.system(.title2, weight: .black)).minimumScaleFactor(0.7)
                    if let native = character.nativeName { Text(native).font(.callout.bold()).opacity(0.75) }
                    Sticker(character.isMain ? "Hauptfigur" : "Nebenfigur")
                    if let fans = character.favourites, fans > 0 {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Lieblingsfigur von").font(.caption.bold()).opacity(0.7)
                            Text("\(fans.formatted(.number.locale(Locale(identifier: "de_DE")))) Mitgliedern").font(.headline.weight(.black))
                        }
                    }
                    ForEach(character.facts, id: \.self) { Text("\($0.label): \($0.value)").font(.footnote.weight(.semibold)).opacity(0.85) }
                }
            }
            if let powers = character.powers { part("Kräfte", powers) }
            if character.story.isEmpty {
                if let about = character.about { part("Über die Figur", about) }
            } else {
                ForEach(Array(character.story.enumerated()), id: \.offset) { place, entry in
                    let title = place == 0 ? "Über die Figur" : nil
                    if entry.isSpoiler { spoiler(title, entry.text, place) } else { part(title, entry.text) }
                }
            }
            if character.powers == nil {
                Text(character.about == nil && character.story.isEmpty ? "AniList hat zu dieser Figur noch keinen Text." : "Zu Kräften steht bei AniList nichts.").font(.footnote.weight(.semibold)).opacity(0.75)
            }
            if !character.voices.isEmpty { voices }
            Text("Quelle: AniList. Übersetzt von MyMemory.").font(.caption.weight(.semibold)).opacity(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: character.id) {
            await app.characters.translate(character.powers, isAutomatic: false)
            if character.story.isEmpty { await app.characters.translate(character.about, isAutomatic: false) }
            var letters = 0
            for entry in character.story where !entry.isSpoiler {
                letters += entry.text.count
                if letters <= Self.mostLetters { await app.characters.translate(entry.text, isAutomatic: false) }
            }
        }
    }

    private func part(_ title: String?, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title { Text(title).font(.headline.weight(.black)) }
            Text(app.characters.text(text)).font(.body)
        }
        .reachable()
    }

    private func spoiler(_ title: String?, _ text: String, _ place: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.headline.weight(.black)) }
            Button {
                revealed.insert(place)
                Task { await app.characters.translate(text, isAutomatic: false) }
            } label: {
                Group {
                    if revealed.contains(place) { Text(app.characters.text(text)).font(.body) } else { Text("Spoiler · zum Lesen antippen").font(.footnote.weight(.heavy)) }
                }
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(theme.palette.surface.text)
                .background(theme.palette.surface.color, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(SquishButtonStyle())
        }
    }

    private var voices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stimmen").font(.headline.weight(.black))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12 * Metrics.gapScale) {
                    ForEach(character.voices, id: \.self) { voice in
                        VStack(spacing: 4) {
                            RemoteImage(url: voice.image).frame(width: 72 * Metrics.controlScale, height: 102 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 9))
                            Text(voice.name).font(.system(.caption, weight: .heavy)).lineLimit(2).multilineTextAlignment(.center)
                            Text(voice.language).font(.caption2.weight(.semibold)).opacity(0.75)
                        }
                        .frame(width: 92 * Metrics.controlScale)
                        #if os(tvOS)
                        .focusable()
                        #endif
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// Eine Figur groß im eigenen Fenster.
struct CharacterSheet: View {
    let character: AnimeCharacter

    var body: some View { SheetPage { CharacterProfile(character: character) } }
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
