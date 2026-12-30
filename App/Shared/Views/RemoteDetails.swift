import JellyfinKit
import SwiftUI
import TrackerKit

/// Was die Fernbedienung über den Titel nachschlägt, der auf dem anderen Gerät läuft.
@MainActor
@Observable
final class RemoteTitle {
    private(set) var id: String?
    private(set) var details: JellyfinItem?
    /// Rollen, Bewertung und Favorit gehören zur Serie, nicht zur einzelnen Folge.
    private(set) var whole: JellyfinItem?
    private(set) var figures: [AnimeCharacter] = []
    private(set) var similar: [JellyfinItem] = []

    func load(_ item: JellyfinItem?, app: AppModel, client: JellyfinClient) async {
        if item?.id != id { (id, details, whole, figures, similar) = (item?.id, nil, nil, [], []) }
        guard let item, item.kind != .channel, details == nil else { return }
        let found = (try? await client.item(item.id)) ?? item
        guard !Task.isCancelled, id == item.id else { return }
        details = found
        var main = found
        if let series = found.seriesId, let title = try? await client.item(series) { main = title }
        guard !Task.isCancelled, id == item.id else { return }
        whole = main
        let similar = (try? await client.similar(to: main.id)) ?? []
        guard id == item.id else { return }
        self.similar = similar
        guard main.isAnime || found.isAnime else { return }
        let figures = (try? await app.characters.load(main)) ?? []
        if id == item.id { self.figures = figures }
    }
}

/// Bild und Ton auf dem anderen Gerät: was gerade läuft und was sich umstellen lässt. Jede Zeile steht immer da, notfalls mit dem Grund, warum es nicht geht.
struct RemoteSettings: View {
    let target: RemoteDevice
    let state: RemoteState
    /// nil: bei Sendern.
    var changeSource: (() -> Void)?
    var fetch: (() -> Void)?

    private enum Kind: String, Identifiable {
        case audio = "Sprache", subtitles = "Untertitel", layout = "Tonausgabe", quality = "Umwandeln"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var open: Kind?
    /// Was eben gewählt wurde, steht sofort da. Das Gerät braucht ein paar Sekunden, bis es das bestätigt.
    @State private var chosen: [Kind: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * Metrics.gapScale) {
            Text("Bild und Ton").font(.system(.headline, weight: .black))
            fact("Bild", state.picture)
            fact("Ton", state.sound)
            fact("Datei", state.file)
            fact("Weg", state.way)
            row("speaker.wave.2.fill", .audio, state.audio.first { $0.isOn }?.name ?? "Auswählen", state.audioNote)
            row("captions.bubble.fill", .subtitles, state.subtitles.first { $0.isOn }?.name ?? "Auswählen", state.subtitleNote)
            row("hifispeaker.2.fill", .layout, state.layout?.title ?? "Stereo, 5.1, 7.1 oder Dolby Atmos", state.layoutNote)
            row("slider.horizontal.3", .quality, state.quality?.title ?? "Original oder kleiner", state.qualityNote)
            if let changeSource { line("list.bullet", "Andere Quelle", state.source.map { VersionInfo($0).title } ?? "Zum Beispiel 4K oder 1080p", nil, action: changeSource) }
            if let fetch { line("arrow.down.left.square.fill", "Hier weiterschauen", "Holt den Film an derselben Stelle auf dieses Gerät", nil, action: fetch) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedPanel()
        .panel(item: $open) { kind in
            ChoiceList(title: title(kind), names: names(kind), selected: selected(kind)) { place in
                open = nil
                choose(kind, place)
            }
        }
        .task(id: chosen) {
            guard !chosen.isEmpty, (try? await Task.sleep(for: .seconds(12))) != nil else { return }
            chosen = [:]
        }
    }

    @ViewBuilder
    private func fact(_ name: String, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(name).font(.system(.subheadline, weight: .black)).foregroundStyle(theme.palette.highlight.color).frame(width: 52 * Metrics.controlScale, alignment: .leading)
                Text(value).font(.system(.subheadline, weight: .semibold))
            }
        }
    }

    private func title(_ kind: Kind) -> String { kind == .layout || kind == .quality ? "\(kind.rawValue) auf „\(target.name)“" : kind.rawValue }

    private func names(_ kind: Kind) -> [String] {
        switch kind {
        case .audio: state.audio.map(\.name)
        case .subtitles: state.subtitles.map(\.name)
        case .layout: AudioLayout.allCases.map(\.title)
        case .quality: StreamQuality.allCases.map(\.description)
        }
    }

    private func selected(_ kind: Kind) -> Int? {
        switch kind {
        case .audio: state.audio.firstIndex { $0.isOn }
        case .subtitles: state.subtitles.firstIndex { $0.isOn }
        case .layout: state.layout.flatMap { AudioLayout.allCases.firstIndex(of: $0) }
        case .quality: state.quality.flatMap { StreamQuality.allCases.firstIndex(of: $0) }
        }
    }

    private func choose(_ kind: Kind, _ place: Int) {
        let connect = app.connect
        switch kind {
        case .audio, .subtitles:
            let choice = kind == .audio ? state.audio[place] : state.subtitles[place]
            chosen[kind] = choice.name
            if state.report != nil { connect.order(kind == .audio ? .audio(choice.id) : .subtitles(choice.id)) }
            else { connect.press(kind == .audio ? "SetAudioStreamIndex" : "SetSubtitleStreamIndex", ["Index": choice.id]) }
        case .layout:
            chosen[kind] = AudioLayout.allCases[place].title
            connect.order(.layout(AudioLayout.allCases[place]))
        case .quality:
            chosen[kind] = StreamQuality.allCases[place].title
            connect.order(.quality(StreamQuality.allCases[place]))
        }
    }

    private func row(_ symbol: String, _ kind: Kind, _ value: String, _ note: String?) -> some View {
        line(symbol, kind.rawValue, chosen[kind] ?? value, note) { open = kind }
    }

    @ViewBuilder
    private func line(_ symbol: String, _ title: String, _ value: String, _ note: String?, action: @escaping () -> Void) -> some View {
        let colors = theme.palette.background
        let content = HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(.headline, weight: .bold)).frame(width: 30 * Metrics.controlScale)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(.subheadline, weight: .heavy))
                Text(note ?? value).font(.caption.weight(.semibold)).opacity(0.8).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if note == nil { Image(systemName: "chevron.right").font(.footnote.weight(.black)).opacity(0.8) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .foregroundStyle(colors.text)
        .background(colors.color, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        if note == nil {
            Button(action: action) { content }.buttonStyle(SquishButtonStyle()).accessibilityLabel(title).accessibilityValue(value)
        } else {
            content.opacity(0.55)
        }
    }
}

/// Fenster mit einer Liste zum Auswählen.
private struct ChoiceList: View {
    let title: String
    let names: [String]
    let selected: Int?
    let choose: (Int) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10 * Metrics.gapScale) {
                Text(title).font(.system(.title3, weight: .black)).padding(.bottom, 6)
                ForEach(Array(names.enumerated()), id: \.offset) { place, name in
                    let colors = place == selected ? theme.palette.accent : theme.palette.surface
                    Button { choose(place) } label: {
                        HStack {
                            Text(name).font(.system(.callout, weight: place == selected ? .heavy : .semibold)).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            if place == selected { Image(systemName: "checkmark").font(.headline.weight(.black)) }
                        }
                        .padding(14)
                        .foregroundStyle(colors.text)
                        .background(colors.color, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishButtonStyle())
                }
            }
            .padding(Metrics.ringInset + 16)
            .frame(maxWidth: 700 * Metrics.controlScale)
            .frame(maxWidth: .infinity)
        }
        .themedPage()
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}

/// Alles zum Titel, der auf dem anderen Gerät läuft: Kapitel, Figuren, Merken und Bewerten.
struct RemoteDetails: View {
    let client: JellyfinClient
    let item: JellyfinItem
    let title: RemoteTitle
    let parts: [Chapter]

    @Environment(AppModel.self) private var app
    @State private var favorite: Bool?
    @State private var stars: Int?
    @State private var message: String?

    private var known: JellyfinItem { title.details ?? item }
    private var isFavorite: Bool { favorite ?? (title.whole?.userData?.isFavorite == true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            chapters
            cast
            if let whole = title.whole {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Merken und bewerten").font(.system(.headline, weight: .black))
                    buttons(whole)
                    if let message { Text(message).font(.callout.bold()) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .themedPanel()
                .frame(maxWidth: 760 * Metrics.controlScale)
                .padding(.horizontal)
            }
            if let overview = known.overview, !overview.isEmpty {
                Text(overview).font(.callout).frame(maxWidth: .infinity, alignment: .leading).themedPanel().frame(maxWidth: 760 * Metrics.controlScale).padding(.horizontal)
            }
        }
        .task(id: message) {
            guard message != nil, (try? await Task.sleep(for: .seconds(6))) != nil else { return }
            message = nil
        }
    }

    // MARK: Merken und bewerten

    private func buttons(_ whole: JellyfinItem) -> some View {
        FlowLayout(spacing: 12 * Metrics.gapScale) {
            Button { Task { await toggleFavorite(whole) } } label: { Label(isFavorite ? "Favorit" : "Zu den Favoriten", systemImage: isFavorite ? "star.fill" : "star") }
                .buttonStyle(ThemedButtonStyle(isProminent: isFavorite))
            Button {
                if app.trackers.isConnected(.trakt) { work(whole, "In deiner Sammlung", only: .trakt) { try await $0.setCollection($1, true, token: $2) } }
                else { message = "Melde dich dafür in den Einstellungen unter „Tracker“ bei Trakt an." }
            } label: { Label("Zur Trakt-Bibliothek", systemImage: "plus") }.buttonStyle(.themed)
            Button { work(whole, "Auf der Merkliste") { try await $0.setWatchlist($1, true, token: $2) } } label: { Label("Merkliste", systemImage: "bookmark") }.buttonStyle(.themed)
            Menu {
                ForEach((1 ... 10).reversed(), id: \.self) { value in
                    Button {
                        stars = value
                        work(whole, "Mit \(value) von 10 bewertet") { try await $0.rate($1, stars: value, token: $2) }
                    } label: { if stars == value { Label("\(value) von 10", systemImage: "checkmark") } else { Text("\(value) von 10") } }
                }
            } label: { Label(stars.map { "Bewertet: \($0)" } ?? "Bewerten", systemImage: "star.leadinghalf.filled") }.menuStyle(.button).buttonStyle(.themed)
        }
    }

    private func toggleFavorite(_ whole: JellyfinItem) async {
        let wanted = !isFavorite
        favorite = wanted
        do {
            try await client.setFavorite(wanted, itemId: whole.id)
            message = wanted ? "„\(whole.title)“ ist jetzt ein Favorit." : "Kein Favorit mehr."
        } catch {
            favorite = !wanted
            message = error.localizedDescription
        }
    }

    private func work(_ whole: JellyfinItem, _ done: String, only: TrackerService? = nil, _ action: @escaping (TrackerClient, DiscoverItem, TrackerToken) async throws -> Void) {
        Task {
            let (services, problem) = await app.trackers.everywhere(whole, only: only, action)
            message = services.isEmpty ? problem ?? "Melde dich dafür in den Einstellungen bei einem Tracker an." : "\(done) bei \(services.map(\.title).joined(separator: " und "))."
        }
    }

    // MARK: Kapitel und Figuren

    @ViewBuilder
    private var chapters: some View {
        if !parts.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let current = Chapters.current(parts, at: app.connect.position(at: timeline.date))
                RemoteRow(title: "Kapitel") {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, chapter in
                        ChapterTile(chapter: chapter, isCurrent: index == current) { app.connect.seek(to: chapter.start) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var cast: some View {
        if !title.figures.isEmpty {
            RemoteRow(title: "Charaktere") {
                ForEach(title.figures) { figure in
                    Button { app.character = figure } label: {
                        VStack(spacing: 5) {
                            RemoteImage(url: figure.image).frame(width: Metrics.personWidth, height: Metrics.personWidth).clipShape(Circle())
                            Text(figure.name).font(.system(.caption, weight: .heavy)).lineLimit(2).multilineTextAlignment(.center)
                            Text(figure.isMain ? "Hauptfigur" : "Nebenfigur").font(.caption2.weight(.semibold)).opacity(0.75)
                        }
                        .frame(width: Metrics.personWidth + 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishButtonStyle())
                }
            }
        } else if !people.isEmpty {
            CastRow(client: client, people: people, title: "Charaktere").padding(.horizontal)
        }
    }

    private var people: [JellyfinPerson] {
        var seen = Set<String>()
        return Array(((title.whole?.people ?? []) + (known.people ?? [])).filter { $0.isActor && seen.insert("\($0.id)-\($0.role ?? "")").inserted }.prefix(30))
    }
}

private struct RemoteRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14 * Metrics.gapScale) { content }.padding(.horizontal).padding(.vertical, 4 + Metrics.ringInset)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

/// Ein Kapitel mit Bild und Zeit.
private struct ChapterTile: View {
    let chapter: Chapter
    let isCurrent: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        let colors = isCurrent ? theme.palette.accent : theme.palette.surface
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                if let image = chapter.image { RemoteImage(url: image).frame(width: 158 * Metrics.controlScale, height: 89 * Metrics.controlScale).clipped() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(chapter.title).font(.system(.footnote, weight: .heavy))
                    Text(chapter.start.playbackTime).font(.caption.weight(.semibold)).opacity(0.8)
                }
                .lineLimit(1)
                .padding(10)
            }
            .frame(width: 158 * Metrics.controlScale, alignment: .leading)
            .foregroundStyle(colors.text)
            .background(colors.color)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityLabel("Kapitel: \(chapter.title)")
    }
}

/// Läuft auf dem anderen Gerät ein Sender, stehen hier alle anderen mit ihrem Programm. Ein Tipp schaltet dort um.
struct RemoteChannels: View {
    let client: JellyfinClient
    let playing: JellyfinItem

    @Environment(AppModel.self) private var app

    var body: some View {
        let model = app.live(for: client)
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Sender und Programm")
            TimelineView(.everyMinute) { timeline in
                if let channels = model.channels {
                    LazyVStack(spacing: 10 * Metrics.gapScale) {
                        ForEach(channels) { RemoteChannelRow(client: client, model: model, channel: $0, isPlaying: $0.id == playing.id, now: timeline.date) }
                    }
                } else if let failure = model.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .frame(maxWidth: 760 * Metrics.controlScale)
        .padding(.horizontal)
        .onAppear { model.open() }
    }
}

private struct RemoteChannelRow: View {
    let client: JellyfinClient
    let model: LiveModel
    let channel: JellyfinItem
    let isPlaying: Bool
    let now: Date

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var isOpen = false

    var body: some View {
        let colors = isPlaying ? theme.palette.accent : theme.palette.surface
        let program = model.current(on: channel.id, at: now)
        HStack(alignment: .top, spacing: 8) {
            Button { if isPlaying { isOpen.toggle() } else { app.connect.play(channel, from: 0) } } label: {
                HStack(alignment: .top, spacing: 12) {
                    ChannelLogo(client: client, channel: channel).frame(width: 58 * Metrics.controlScale, height: 42 * Metrics.controlScale)
                    VStack(alignment: .leading, spacing: 3) {
                        Text([channel.channelNumber, channel.title].compactMap { $0 }.joined(separator: "  ")).font(.system(.subheadline, weight: .heavy)).lineLimit(1)
                        if let program { Text([program.title, program.end.map { "bis \($0.clock)" }].compactMap { $0 }.joined(separator: " · ")).font(.caption.weight(.semibold)).opacity(0.85).lineLimit(1) }
                        if let progress = program?.progress(at: now) { ThemedProgress(value: progress, isOnAccent: isPlaying) }
                        if isOpen {
                            ForEach(Array(coming.enumerated()), id: \.offset) { _, entry in
                                Text("\(entry.start?.clock ?? "")  \(entry.title)").font(.caption.weight(.semibold)).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SquishButtonStyle())
            .accessibilityLabel("\(channel.title) einschalten")
            Button { isOpen.toggle() } label: { Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.headline.weight(.black)).frame(width: 40, height: 40).contentShape(Rectangle()) }
                .buttonStyle(SquishButtonStyle())
                .accessibilityLabel("Programm von \(channel.title)")
        }
        .padding(10)
        .foregroundStyle(colors.text)
        .background(colors.color, in: RoundedRectangle(cornerRadius: 14))
        .onAppear { model.need([channel.id], from: .now, to: .now.addingTimeInterval(21_600)) }
    }

    private var coming: [LiveProgram] { Array((model.programs(on: channel.id) ?? []).filter { ($0.end ?? .distantPast) > now }.prefix(12)) }
}
