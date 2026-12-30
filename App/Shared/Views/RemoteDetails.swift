import JellyfinKit
import SwiftUI
import TrackerKit

/// Alles zum Titel, der auf dem anderen Gerät läuft: Format, Sprache, Kapitel, Figuren, Merken und Bewerten.
struct RemoteDetails: View {
    let client: JellyfinClient
    let target: RemoteDevice
    let item: JellyfinItem
    /// Vorschläge für die Auswahl darunter.
    @Binding var similar: [JellyfinItem]

    @Environment(AppModel.self) private var app
    @State private var details: JellyfinItem?
    /// Rollen, Bewertung und Favorit gehören zur Serie, nicht zur einzelnen Folge.
    @State private var whole: JellyfinItem?
    @State private var figures: [AnimeCharacter] = []
    @State private var isFavorite = false
    @State private var stars: Int?
    @State private var message: String?

    private var known: JellyfinItem { details ?? item }

    private var source: JellyfinMediaSource? {
        let all = known.mediaSources ?? []
        return all.first { $0.id == target.playState?.mediaSourceId } ?? all.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 14) {
                let labels = labels
                if !labels.isEmpty { FlowLayout(spacing: 8) { ForEach(labels, id: \.self) { Sticker($0) } } }
                buttons
                if let message { Text(message).font(.callout.bold()) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedPanel()
            .frame(maxWidth: 760 * Metrics.controlScale)
            .padding(.horizontal)
            chapters
            cast
            if let overview = known.overview, !overview.isEmpty {
                Text(overview).font(.callout).frame(maxWidth: .infinity, alignment: .leading).themedPanel().frame(maxWidth: 760 * Metrics.controlScale).padding(.horizontal)
            }
        }
        .task { await load() }
        .task(id: message) {
            guard message != nil, (try? await Task.sleep(for: .seconds(6))) != nil else { return }
            message = nil
        }
    }

    private func load() async {
        let found = (try? await client.item(item.id)) ?? item
        guard !Task.isCancelled else { return }
        details = found
        var main = found
        if let series = found.seriesId, let title = try? await client.item(series) { main = title }
        guard !Task.isCancelled else { return }
        (whole, isFavorite) = (main, main.userData?.isFavorite == true)
        similar = (try? await client.similar(to: main.id)) ?? []
        if main.isAnime || found.isAnime { figures = (try? await app.characters.load(main)) ?? [] }
    }

    private var labels: [String] {
        guard let source else { return [] }
        var labels = MediaBadges.line(for: source, audioIndex: target.playState?.audioStreamIndex)
        if target.playState?.playMethod == "Transcode", let change = target.transcodingInfo {
            let parts = [change.isVideoDirect == true ? nil : change.videoCodec?.uppercased(), change.isAudioDirect == true ? nil : change.audioCodec?.uppercased()].compactMap { $0 }
            labels.append(parts.isEmpty ? "Umgewandelt" : "Umgewandelt: \(parts.joined(separator: ", "))")
        }
        return labels
    }

    // MARK: Knöpfe

    private var buttons: some View {
        FlowLayout(spacing: 12 * Metrics.gapScale) {
            if let sounds = source?.audioStreams, !sounds.isEmpty, target.can("SetAudioStreamIndex") {
                let active = target.playState?.audioStreamIndex ?? (sounds.first { $0.isDefault == true } ?? sounds[0]).index
                choice("Sprache", "speaker.wave.2.fill") {
                    ForEach(sounds, id: \.self) { stream in option(soundName(stream), isOn: stream.index == active) { app.connect.press("SetAudioStreamIndex", ["Index": "\(stream.index ?? 0)"]) } }
                }
            }
            if let texts = source?.subtitleStreams, !texts.isEmpty, target.can("SetSubtitleStreamIndex") {
                let active = target.playState?.subtitleStreamIndex ?? -1
                choice("Untertitel", "captions.bubble.fill") {
                    option("Aus", isOn: active < 0) { app.connect.press("SetSubtitleStreamIndex", ["Index": "-1"]) }
                    ForEach(texts, id: \.self) { stream in
                        option(stream.displayName(fallback: "Untertitel"), isOn: stream.index == active) { app.connect.press("SetSubtitleStreamIndex", ["Index": "\(stream.index ?? 0)"]) }
                    }
                }
            }
            if target.isPluuu {
                choice("Tonausgabe", "hifispeaker.2.fill") {
                    ForEach(AudioLayout.allCases) { layout in
                        option(layout.title, isOn: false) {
                            app.connect.act { try await $0.setAudioLayout(layout, on: $1) }
                            message = "„\(target.name)“ gibt den Ton jetzt so aus: \(layout.title)"
                        }
                    }
                }
            }
            if let whole {
                Button { Task { await toggleFavorite(whole) } } label: { Label(isFavorite ? "Favorit" : "Zu den Favoriten", systemImage: isFavorite ? "star.fill" : "star") }
                    .buttonStyle(ThemedButtonStyle(isProminent: isFavorite))
                if app.trackers.isConnected(.trakt) {
                    Button { work("In deiner Sammlung", only: .trakt) { try await $0.setCollection($1, true, token: $2) } } label: { Label("Zur Trakt-Bibliothek", systemImage: "plus") }.buttonStyle(.themed)
                }
                Button { work("Auf der Merkliste") { try await $0.setWatchlist($1, true, token: $2) } } label: { Label("Merkliste", systemImage: "bookmark") }.buttonStyle(.themed)
                choice(stars.map { "Bewertet: \($0)" } ?? "Bewerten", "star.leadinghalf.filled") {
                    ForEach((1 ... 10).reversed(), id: \.self) { value in
                        option("\(value) von 10", isOn: stars == value) {
                            stars = value
                            work("Mit \(value) von 10 bewertet") { try await $0.rate($1, stars: value, token: $2) }
                        }
                    }
                }
            }
        }
    }

    private func choice(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> some View) -> some View {
        Menu(content: content) { Label(title, systemImage: symbol) }.menuStyle(.button).buttonStyle(.themed)
    }

    private func option(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { if isOn { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }

    private func soundName(_ stream: JellyfinStream) -> String {
        let language = stream.language.flatMap { Locale.current.localizedString(forLanguageCode: $0) } ?? stream.title ?? "Tonspur"
        return ([language] + [MediaBadges.sound(stream)].filter { !$0.isEmpty }).joined(separator: " · ")
    }

    private func toggleFavorite(_ whole: JellyfinItem) async {
        isFavorite.toggle()
        let wanted = isFavorite
        do {
            try await client.setFavorite(wanted, itemId: whole.id)
            message = wanted ? "„\(whole.title)“ ist jetzt ein Favorit." : "Kein Favorit mehr."
        } catch {
            isFavorite = !wanted
            message = error.localizedDescription
        }
    }

    private func work(_ done: String, only: TrackerService? = nil, _ action: @escaping (TrackerClient, DiscoverItem, TrackerToken) async throws -> Void) {
        guard let whole else { return }
        Task {
            let (services, problem) = await app.trackers.everywhere(whole, only: only, action)
            message = services.isEmpty ? problem ?? "Melde dich dafür in den Einstellungen bei einem Tracker an." : "\(done) bei \(services.map(\.title).joined(separator: " und "))."
        }
    }

    // MARK: Kapitel und Figuren

    @ViewBuilder
    private var chapters: some View {
        let parts = client.chapters(of: known, duration: known.runtimeSeconds ?? 0)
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
        if !figures.isEmpty {
            RemoteRow(title: "Charaktere") {
                ForEach(figures) { figure in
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
        return Array(((whole?.people ?? []) + (known.people ?? [])).filter { $0.isActor && seen.insert("\($0.id)-\($0.role ?? "")").inserted }.prefix(30))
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
