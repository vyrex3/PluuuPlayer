import AetherEngine
import JellyfinKit
import SwiftUI
import TrackerKit

enum PlayerTab: String, CaseIterable, Identifiable {
    case channels, guide, episodes, chapters, info, characters, source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .channels: "Sender"
        case .guide: "Programm"
        case .episodes: "Folgen"
        case .chapters: "Kapitel"
        case .info: "Info"
        case .characters: "Charaktere"
        case .source: "Quelle"
        }
    }
}

/// Fenster im Player: Folgen, Kapitel, Info, Charaktere und Quelle, beim Fernsehen Sender und Programm.
struct PlayerPanel: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var engine: AetherEngine
    let client: JellyfinClient
    let book: EpisodeBook

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var chosen: PlayerTab?

    private var tabs: [PlayerTab] {
        let isChannel = playback.item?.kind == .channel
        return PlayerTab.allCases.filter { tab in
            switch tab {
            case .channels, .guide: isChannel
            case _ where isChannel: false
            case .episodes: playback.item?.kind == .episode && playback.item?.seriesId != nil
            case .chapters: !playback.chapters.isEmpty
            case .source: playback.active?.method != .local
            case .info, .characters: true
            }
        }
    }

    var body: some View {
        let tabs = tabs
        let tab = chosen.flatMap { tabs.contains($0) ? $0 : nil } ?? tabs[0]
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 10 * Metrics.gapScale) {
                        ForEach(tabs) { entry in
                            Button(entry.title) { chosen = entry }
                                .buttonStyle(ThemedButtonStyle(isProminent: entry == tab))
                                .accessibilityAddTraits(entry == tab ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8 + Metrics.ringInset)
                }
                .scrollIndicators(.hidden)
                #if os(iOS)
                Button { dismiss() } label: { Image(systemName: "xmark").font(.headline.weight(.black)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(SquishButtonStyle()).accessibilityLabel("Fertig").padding(.trailing, 8)
                #endif
            }
            .padding(.top, 8)
            #if os(tvOS)
            .focusSection()
            #endif
            content(tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if os(tvOS)
                .focusSection()
                #endif
        }
        .frame(maxWidth: 1100 * Metrics.controlScale)
        .frame(maxWidth: .infinity)
        .themedPage()
    }

    @ViewBuilder
    private func content(_ tab: PlayerTab) -> some View {
        switch tab {
        case .channels: PanelChannels(playback: playback, client: client, model: app.live(for: client))
        case .guide: PanelGuide(playback: playback, model: app.live(for: client))
        case .episodes: PanelEpisodes(playback: playback, client: client, book: book)
        case .chapters: PanelChapters(playback: playback, clock: engine.clock)
        case .info: PanelInfo(playback: playback)
        case .characters: PanelCharacters(playback: playback, client: client)
        case .source: PanelSources(playback: playback, engine: engine)
        }
    }
}

/// Staffeln und Folgen einer Serie. Geladenes bleibt da, solange der Player offen ist.
@MainActor
@Observable
final class EpisodeBook {
    struct Season: Identifiable, Hashable {
        let id: String
        let number: Int?
        let name: String

        var title: String { number == 0 ? "Extras" : number.map { "Staffel \($0)" } ?? name }
        /// Der Server kennt keine Staffeln, die Folgen sind nach ihrer Nummer geordnet.
        var isGrouped: Bool { id.hasPrefix("nummer-") }
    }

    private(set) var seasons: [Season] = []
    private(set) var episodes: [String: [JellyfinItem]] = [:]
    private(set) var failure: String?
    var selection: String?
    @ObservationIgnored private var seriesId: String?

    /// Öffnet die Serie zu dieser Folge bei ihrer Staffel.
    func open(_ episode: JellyfinItem, client: JellyfinClient) async {
        guard let series = episode.seriesId else { return }
        if series != seriesId { (seriesId, seasons, episodes, selection, failure) = (series, [], [:], nil, nil) }
        do {
            if seasons.isEmpty {
                seasons = try await client.seasons(of: series).map { Season(id: $0.id, number: $0.indexNumber, name: $0.title) }
                if seasons.isEmpty { try await loadAll(client) }
            }
            selection = (seasons.first { $0.id == episode.seasonId } ?? seasons.first { $0.number == (episode.parentIndexNumber ?? 1) } ?? seasons.first)?.id
            failure = nil
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    /// Manche Plugins liefern keine Staffeln.
    private func loadAll(_ client: JellyfinClient) async throws {
        guard let seriesId else { return }
        let groups = Dictionary(grouping: try await client.allEpisodes(of: seriesId)) { $0.parentIndexNumber ?? 1 }
        for (number, items) in groups { episodes["nummer-\(number)"] = items }
        seasons = groups.keys.sorted().map { Season(id: "nummer-\($0)", number: $0, name: "Staffel \($0)") }
    }

    func load(client: JellyfinClient, isForced: Bool = false) async {
        guard let seriesId, let season = seasons.first(where: { $0.id == selection }), isForced || episodes[season.id] == nil else { return }
        do {
            if season.isGrouped { return try await loadAll(client) }
            var found = try await client.episodes(of: seriesId, seasonId: season.id)
            if found.isEmpty { found = try await client.allEpisodes(of: seriesId).filter { $0.parentIndexNumber == season.number } }
            episodes[season.id] = found
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

/// Zeile mit Bild, wie Folgen, Kapitel und Figuren sie brauchen.
private struct PanelRow<Picture: View, More: View>: View {
    let title: String
    var details: String?
    var isCurrent = false
    let action: () -> Void
    @ViewBuilder var picture: Picture
    @ViewBuilder var more: More

    @Environment(\.theme) private var theme

    var body: some View {
        let colors = isCurrent ? theme.palette.accent : theme.palette.surface
        Button(action: action) {
            HStack(spacing: 12) {
                picture
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(.subheadline, weight: .heavy)).lineLimit(2)
                    if let details, !details.isEmpty { Text(details).font(.caption.weight(.semibold)).opacity(0.8).lineLimit(2) }
                    more
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(10)
            .foregroundStyle(colors.text)
            .background(colors.color, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// Liste, die beim laufenden Eintrag beginnt.
private struct PanelList<Content: View>: View {
    var current: String?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10 * Metrics.gapScale) { content }
                    .padding(.horizontal).padding(.horizontal, Metrics.ringInset)
                    .padding(.vertical, 10)
                    .padding(.bottom, 30)
            }
            .onAppear { if let current { reader.scrollTo(current, anchor: .center) } }
            .onChange(of: current == nil) { if let current { reader.scrollTo(current, anchor: .center) } }
        }
    }
}

private struct PanelPicture: View {
    let url: URL?
    var progress: Double?

    var body: some View {
        RemoteImage(url: url)
            .frame(width: 118 * Metrics.controlScale, height: 66 * Metrics.controlScale)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottom) { if let progress { ThemedProgress(value: progress).padding(6) } }
    }
}

private struct PanelHint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.footnote.weight(.semibold)).opacity(0.8) }
}

// MARK: - Fernsehen

/// Alle Sender mit dem, was gerade läuft. Ein Tipp schaltet um.
private struct PanelChannels: View {
    @ObservedObject var playback: PlaybackController
    let client: JellyfinClient
    let model: LiveModel

    @Environment(AppModel.self) private var app

    var body: some View {
        let playing = playback.item?.id
        TimelineView(.everyMinute) { timeline in
            PanelList(current: model.channels?.contains { $0.id == playing } == true ? playing : nil) {
                if let channels = model.channels {
                    ForEach(channels) { row($0, isPlaying: $0.id == playing, at: timeline.date) }
                    if channels.isEmpty { PanelHint("Dein Server kennt keine Sender.") }
                } else if let failure = model.failure {
                    PanelHint(failure)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .onAppear { model.open() }
    }

    private func row(_ channel: JellyfinItem, isPlaying: Bool, at now: Date) -> some View {
        let program = model.current(on: channel.id, at: now), next = model.next(on: channel.id, after: now)
        let line = program.map { [$0.title, $0.end.map { "bis \($0.clock)" }].compactMap { $0 }.joined(separator: " · ") }
        return PanelRow(title: [channel.channelNumber, channel.title].compactMap { $0 }.joined(separator: "  "), details: line ?? (model.programs(on: channel.id) == nil ? "Programm lädt …" : "Keine Programmdaten"), isCurrent: isPlaying) {
            app.tune(channel)
        } picture: {
            ChannelLogo(client: client, channel: channel).frame(width: 70 * Metrics.controlScale, height: 50 * Metrics.controlScale)
        } more: {
            if let progress = program?.progress(at: now) { ThemedProgress(value: progress, isOnAccent: isPlaying) }
            if let next, let start = next.start { Text("\(start.clock)  \(next.title)").font(.caption2.weight(.semibold)).opacity(0.8).lineLimit(1) }
        }
        .id(channel.id)
        .onAppear { model.need([channel.id], from: .now, to: .now.addingTimeInterval(10_800)) }
    }
}

/// Was auf dem laufenden Sender in den nächsten Stunden kommt.
private struct PanelGuide: View {
    @ObservedObject var playback: PlaybackController
    let model: LiveModel

    @State private var opened: String?

    var body: some View {
        let channel = playback.item?.id ?? "", now = Date.now
        let programs = model.programs(on: channel)?.filter { ($0.end ?? .distantPast) > now }.prefix(60)
        PanelList {
            if let programs {
                ForEach(Array(programs.enumerated()), id: \.offset) { index, program in
                    let isRunning = (program.start ?? now) <= now, id = "\(program.id)-\(index)"
                    PanelRow(title: [program.start?.clock, program.title].compactMap { $0 }.joined(separator: "  "), details: (isRunning ? "Läuft gerade, bis " : "bis ") + (program.end?.clock ?? ""), isCurrent: isRunning) {
                        opened = opened == id ? nil : id
                    } picture: {} more: {
                        if let text = program.overview, !text.isEmpty { Text(text).font(.caption).opacity(0.85).lineLimit(opened == id ? 20 : 2) }
                    }
                }
                if programs.isEmpty { PanelHint("Zu diesem Sender kennt dein Server kein Programm.") }
            } else if let failure = model.programFailure {
                PanelHint(failure)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        .task(id: channel) { model.need([channel], from: .now, to: .now.addingTimeInterval(43_200)) }
    }
}

// MARK: - Folgen

/// Ein Tipp wechselt sofort zur Folge.
private struct PanelEpisodes: View {
    @ObservedObject var playback: PlaybackController
    let client: JellyfinClient
    let book: EpisodeBook

    @Environment(AppModel.self) private var app

    var body: some View {
        let playing = playback.item?.id
        let shown = book.selection.flatMap { book.episodes[$0] }
        PanelList(current: shown?.contains { $0.id == playing } == true ? playing : nil) {
            if book.seasons.count > 1 { seasons }
            if let shown {
                ForEach(shown) { row($0, isPlaying: $0.id == playing) }
                if shown.isEmpty { PanelHint("Der Server kennt zu dieser Staffel keine Folgen.") }
            } else if let failure = book.failure {
                PanelHint(failure)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        .task(id: playing) { if let item = playback.item { await book.open(item, client: client) } }
        .task(id: book.selection) { await book.load(client: client) }
        // Nach einer Folge steht dort „Gesehen“.
        .onChange(of: app.libraryVersion) { Task { await book.load(client: client, isForced: true) } }
    }

    private var seasons: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8 * Metrics.gapScale) {
                ForEach(book.seasons) { season in
                    Button(season.title) { book.selection = season.id }
                        .buttonStyle(ThemedButtonStyle(isProminent: season.id == book.selection))
                        .accessibilityAddTraits(season.id == book.selection ? .isSelected : [])
                }
            }
            .padding(.vertical, 4 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func row(_ episode: JellyfinItem, isPlaying: Bool) -> some View {
        let progress = episode.userData?.playedPercentage ?? 0
        let state: String? = isPlaying ? "Läuft gerade" : episode.userData?.played == true ? "Gesehen" : progress > 1 ? "\(Int(progress)) % gesehen" : nil
        return PanelRow(
            title: episode.indexNumber.map { "\($0). \(episode.title)" } ?? episode.title, details: [state, episode.runtimeSeconds.map(\.shortDuration)].compactMap { $0 }.joined(separator: " · "), isCurrent: isPlaying
        ) {
            app.playEpisode(episode)
        } picture: {
            PanelPicture(url: client.imageURL(for: episode, shape: .landscape, width: 320), progress: progress > 1 && progress < 100 ? progress / 100 : nil)
        } more: {}
        .id(episode.id)
    }
}

// MARK: - Kapitel

/// Kapitel zum Anspringen. Fehlen sie, helfen feste Abschnitte.
private struct PanelChapters: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        let chapters = playback.chapters
        let current = Chapters.current(chapters, at: clock.currentTime)
        let hasPictures = chapters.contains { $0.image != nil }
        PanelList(current: chapters.indices.contains(current) ? "kapitel-\(current)" : nil) {
            if !playback.hasChapters { PanelHint("Dieser Titel hat keine Kapitel. Spring stattdessen in festen Schritten.") }
            ForEach(Array(chapters.enumerated()), id: \.offset) { number, chapter in
                PanelRow(title: chapter.title, details: chapter.start.playbackTime, isCurrent: number == current) {
                    playback.seek(to: chapter.start)
                } picture: {
                    if hasPictures { PanelPicture(url: chapter.image) }
                } more: {}
                .id("kapitel-\(number)")
            }
        }
    }
}

// MARK: - Info

/// Worum es geht, und was gerade läuft.
private struct PanelInfo: View {
    @ObservedObject var playback: PlaybackController

    var body: some View {
        if let item = playback.details ?? playback.item {
            PanelList {
                VStack(alignment: .leading, spacing: 4) {
                    if let series = item.seriesName { Text(series).font(.callout.bold()).opacity(0.8) }
                    Text(item.title).font(.system(.title2, weight: .black))
                }
                .reachable()
                FlowLayout(spacing: 8) { ForEach(facts(item), id: \.self) { Sticker($0) } }
                Text(item.overview.flatMap { $0.isEmpty ? nil : $0 } ?? "Zu diesem Titel hat dein Server keine Beschreibung.").reachable()
                ForEach(lines(item), id: \.0) { name, value in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.caption.weight(.black)).opacity(0.8)
                        Text(value).font(.callout.weight(.semibold))
                    }
                    .reachable()
                }
            }
        }
    }

    private func facts(_ item: JellyfinItem) -> [String] {
        let known = [
            item.episodeLabel, item.productionYear.map(String.init), playback.duration > 0 ? playback.duration.shortDuration : nil, item.officialRating,
            item.communityRating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) },
        ]
        return known.compactMap { $0 } + (item.genres ?? []).prefix(4)
    }

    private func lines(_ item: JellyfinItem) -> [(String, String)] {
        func names(_ type: String) -> String? {
            var seen = Set<String>()
            let found = (item.people ?? []).filter { $0.type == type }.compactMap(\.name).filter { seen.insert($0).inserted }.prefix(4)
            return found.isEmpty ? nil : found.joined(separator: ", ")
        }
        let info = playback.plan.map { VersionInfo($0.source) }
        let formats = playback.formatLabels
        let known: [(String, String?)] = [
            ("Regie", names("Director")), ("Drehbuch", names("Writer")), ("Läuft als", formats.isEmpty ? nil : formats.joined(separator: " · ")), ("Version", info?.title),
            ("Größe", info?.sizeInGigabytes.map { "\($0.formatted(.number.precision(.fractionLength(0 ... 1)))) GB" }),
        ] + playback.facts.filter { ["Bild", "Ton", "Datei"].contains($0.name) }.map { ($0.name, $0.value) }
        return known.compactMap { name, value in value.map { (name, $0) } }
    }
}

private extension View {
    /// Macht Text für die Fernbedienung erreichbar. Sonst ließe sich eine lange Beschreibung nicht zu Ende lesen.
    @ViewBuilder
    func reachable() -> some View {
        #if os(tvOS)
        frame(maxWidth: .infinity, alignment: .leading).focusable()
        #else
        frame(maxWidth: .infinity, alignment: .leading)
        #endif
    }
}

// MARK: - Charaktere

/// Wer mitspielt. Bei Anime die Figuren von AniList mit ihren Kräften, sonst die Rollen mit ihren Schauspielern.
private struct PanelCharacters: View {
    @ObservedObject var playback: PlaybackController
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @State private var figures: [AnimeCharacter] = []
    @State private var people: [JellyfinPerson] = []
    @State private var isLoading = true
    @State private var opened: Int?

    var body: some View {
        PanelList {
            if !figures.isEmpty {
                ForEach(figures) { figure($0) }
                PanelHint("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.")
            } else {
                ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                    let role = person.role.flatMap { $0.isEmpty ? nil : $0 }
                    PanelRow(title: role ?? person.name ?? "", details: role == nil ? nil : "gespielt von \(person.name ?? "")", action: {}) {
                        RemoteImage(url: client.imageURL(for: person, width: 200)).frame(width: 54 * Metrics.controlScale, height: 54 * Metrics.controlScale).clipShape(Circle())
                    } more: {}
                }
                if isLoading { ProgressView().frame(maxWidth: .infinity).padding() } else if people.isEmpty { PanelHint("Zu diesem Titel kennt dein Server keine Rollen.") }
            }
        }
        .task(id: playback.details?.id ?? playback.item?.id) { await load() }
    }

    private func load() async {
        guard let item = playback.details ?? playback.item else { return }
        // Eine Folge nennt oft nur ihre Gäste. Die Hauptrollen stehen bei der Serie.
        var whole = item
        if let series = item.seriesId, let found = try? await client.item(series) { whole = found }
        var seen = Set<String>()
        people = Array(((whole.people ?? []) + (item.people ?? [])).filter { $0.isActor && seen.insert("\($0.id)-\($0.role ?? "")").inserted }.prefix(40))
        if whole.isAnime || item.isAnime { figures = (try? await app.characters.load(whole)) ?? [] }
        guard !Task.isCancelled else { return }
        isLoading = false
        for character in figures.filter(\.isMain).prefix(8) { await app.characters.translate(character.powers ?? character.about, isAutomatic: true) }
    }

    private func figure(_ character: AnimeCharacter) -> some View {
        let kind = character.isMain ? "Hauptfigur" : "Nebenfigur"
        return PanelRow(title: character.name, details: character.powers == nil ? kind : "\(kind) · Kräfte") {
            opened = opened == character.id ? nil : character.id
            Task {
                await app.characters.translate(character.powers, isAutomatic: false)
                await app.characters.translate(character.about, isAutomatic: false)
            }
        } picture: {
            RemoteImage(url: character.image).frame(width: 58 * Metrics.controlScale, height: 82 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 8))
        } more: {
            if opened == character.id {
                part("Kräfte", character.powers)
                part("Über die Figur", character.about)
                if let voice = character.voice { Text("Stimme: \(voice)").font(.caption.weight(.semibold)).opacity(0.8) }
                if character.powers == nil, character.about == nil { Text("AniList hat zu dieser Figur noch keinen Text.").font(.caption) }
            } else if let text = character.powers ?? character.about {
                Text(app.characters.text(text)).font(.caption).opacity(0.9).lineLimit(3)
            }
        }
    }

    @ViewBuilder
    private func part(_ title: String, _ text: String?) -> some View {
        if let text {
            Text(title).font(.caption.weight(.black)).padding(.top, 4)
            Text(app.characters.text(text)).font(.caption)
        }
    }
}

// MARK: - Quelle

/// Andere Fassung desselben Titels. Der Player bleibt dabei an derselben Stelle.
private struct PanelSources: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var engine: AetherEngine

    @Environment(\.theme) private var theme

    var body: some View {
        let versions = playback.versions
        PanelList {
            PanelHint(versions.count < 2 ? "Dieser Titel hat auf deinem Server nur eine Quelle. Kleiner rechnen kann der Server ihn unter „Sprache, Untertitel und Bild“." : "Es geht an derselben Stelle weiter.")
            ForEach(versions, id: \.self) { version in
                let isPlaying = version.id == playback.plan?.source.id
                let colors = isPlaying ? theme.palette.accent : theme.palette.surface
                Button { Task { await playback.selectVersion(version.id) } } label: {
                    HStack(spacing: 12) {
                        VersionRow(version: version)
                        if isPlaying { if engine.hasFirstFrameReadyForDisplay { Image(systemName: "checkmark").font(.headline.weight(.black)) } else { ProgressView() } }
                    }
                    .padding(14)
                    .foregroundStyle(colors.text)
                    .background(colors.color, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(SquishButtonStyle())
                .accessibilityAddTraits(isPlaying ? .isSelected : [])
            }
        }
    }
}
