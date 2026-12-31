import JellyfinKit
import SwiftUI
import UIKit

/// Führt zu einem Titel aus dem Katalog. `place`: Folge, nach der gesucht wurde.
struct CatalogLink: Hashable {
    let item: CatalogItem
    var place: CatalogPlace?
}

/// Eine ganze Reihe oder alle Treffer einer Suche.
struct CatalogList: Hashable {
    let title: String
    var row: String?
    var term = ""
}

/// Plakat eines Titels aus dem Katalog.
struct CatalogCard: View {
    let item: CatalogItem
    var width: CGFloat?
    var order = 0
    var place: CatalogPlace?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: CatalogLink(item: item, place: place)) {
                RemoteImage(url: item.poster.flatMap(URL.init(string:)))
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        if item.library == "checked" {
                            Text("In deiner Bibliothek").font(.system(.caption2, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                                .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 7)).padding(8)
                        }
                    }
                    .themedFrame()
                    .contentShape(Rectangle())
            }
            .cardButtonStyle()
            .accessibilityLabel([item.title, item.year.map(String.init), "entdecken"].compactMap { $0 }.joined(separator: ", "))
            CardCaption(title: item.title, subtitle: facts)
        }
        .frame(width: width)
        .entering(order)
    }

    private var facts: String {
        [item.stars, item.year.map(String.init), item.kindTitle].compactMap { $0 }.joined(separator: " · ")
    }
}

private extension CatalogItem {
    var stars: String? { rating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) } }
    var kindTitle: String { isMovie ? "Film" : isAnime == true ? "Anime" : "Serie" }
    /// Nur, was wirklich bekannt ist. Steht der Titel noch nicht in Jellyfin, ist über seine Quelle nichts bekannt.
    var stateTitle: String { library == "checked" ? "In deiner Bibliothek" : "Quelle noch ungeprüft" }
}

/// Überschrift und darunter eine Reihe aus dem Katalog.
struct CatalogRowView: View {
    let title: String
    let items: [CatalogItem]
    var list: CatalogList?
    var place: CatalogPlace?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SectionTitle(title)
                if let list {
                    NavigationLink(value: list) {
                        HStack(spacing: 3) {
                            Text("Alle")
                            Image(systemName: "chevron.right")
                        }
                        .font(.subheadline.weight(.heavy))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishButtonStyle())
                    .accessibilityLabel("Alle anzeigen: \(title)")
                }
            }
            .padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in CatalogCard(item: item, width: Metrics.posterWidth, order: index, place: place) }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

/// Raster mit allen Titeln einer Reihe oder Suche. Lädt beim Scrollen nach.
struct CatalogListView: View {
    let list: CatalogList

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var items: [CatalogItem] = []
    @State private var page = 0
    @State private var isFinished = false
    @State private var isLoading = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)], spacing: Metrics.spacing) {
                ForEach(items) { item in
                    CatalogCard(item: item).onAppear { if items.suffix(12).contains(where: { $0.id == item.id }) { Task { await loadMore() } } }
                }
            }
            .padding()
            if !items.isEmpty, isLoading { ProgressView().padding() }
            if !items.isEmpty, let failure { FailureView(message: failure) { Task { await loadMore() } } }
        }
        .themedPage()
        .navigationTitle(list.title)
        .overlay {
            if items.isEmpty {
                if let failure {
                    FailureView(message: failure) { Task { await loadMore() } }
                } else if !isFinished {
                    BusyMascot()
                } else {
                    MascotMessage(title: theme.style.spec.words.empty, message: "Hier gibt es gerade nichts.")
                }
            }
        }
        .task { if items.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard !isLoading, !isFinished else { return }
        isLoading = true
        failure = nil
        defer { isLoading = false }
        do {
            let found = if let row = list.row { try await app.catalog.row(row, page: page + 1) } else { try await app.catalog.search(list.term, page: page + 1) }
            page += 1
            let known = Set(items.map(\.id))
            items += found.items.filter { !known.contains($0.id) }
            isFinished = !found.hasMore
        } catch {
            if !error.isCancellation { failure = error.localizedDescription } else if !app.catalog.isOn { failure = "Die erweiterte Suche ist ausgeschaltet." }
        }
    }
}

/// Ein Titel aus dem Katalog mit allem, was darüber bekannt ist. „Abspielen“ sucht erst dann eine Quelle.
struct CatalogDetailView: View {
    let link: CatalogLink

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var details: CatalogItem?
    @State private var season: Int?
    @State private var episodes: [Int: [CatalogEpisode]] = [:]
    @State private var missed: [Int: String] = [:]
    @State private var failure: String?
    @State private var attempt = 0

    private var shown: CatalogItem { details ?? link.item }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                VStack(alignment: .leading, spacing: 20) {
                    FlowLayout(spacing: 8) { ForEach(Array(facts.enumerated()), id: \.element) { index, fact in Sticker(fact).entering(index) } }
                    buttons.entering(3)
                    if let overview = shown.overview { Text(overview).frame(maxWidth: .infinity, alignment: .leading).themedPanel().entering(5) }
                    if let failure { FailureView(message: failure) { attempt += 1 }.frame(maxWidth: .infinity) }
                    if let seasons = shown.seasons, !seasons.isEmpty { self.seasons(seasons) } else if details == nil, failure == nil { ProgressView().frame(maxWidth: .infinity) }
                }
                .padding(.horizontal)
                .padding(.horizontal, Metrics.safeEdge)
                if let cast = shown.cast, !cast.isEmpty { self.cast(cast) }
                if let similar = shown.similar, !similar.isEmpty { CatalogRowView(title: theme.style.spec.words.similar, items: similar).padding(.horizontal, Metrics.safeEdge) }
            }
            .padding(.bottom, 40)
        }
        .themedPage()
        .ignoresSafeArea(edges: Metrics.bleedEdges)
        .task(id: "\(app.libraryVersion)-\(attempt)") { await load() }
        .task(id: season) { await loadEpisodes() }
    }

    private func load() async {
        failure = nil
        do {
            let found = try await app.catalog.details(link.item)
            details = found
            guard let seasons = found.seasons, !seasons.isEmpty, season == nil else { return }
            season = seasons.first { $0.number == link.place?.season }?.number ?? (seasons.first { $0.number > 0 } ?? seasons[0]).number
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    private func loadEpisodes() async {
        guard let season, episodes[season] == nil else { return }
        missed[season] = nil
        do { episodes[season] = try await app.catalog.episodes(of: link.item, season: season) } catch {
            if !error.isCancellation { missed[season] = error.localizedDescription }
        }
    }

    private var facts: [String] {
        let known = [
            shown.kindTitle, shown.year.map(String.init), shown.runtime.map { (Double($0) * 60).shortDuration }, shown.age.map { "FSK \($0)" }, shown.stars, shown.stateTitle,
        ].compactMap { $0 } + (shown.genres ?? []).prefix(4)
        var seen: Set<String> = []
        return known.filter { seen.insert($0).inserted }
    }

    /// Zu welcher Folge der Knopf oben führt, wenn jemand gleich nach ihr gesucht hat.
    private var wanted: CatalogEpisode? {
        guard let place = link.place else { return nil }
        // Er steht sofort da, sonst landet die Auswahl am Apple TV auf der ersten Staffel. Kennt der Katalog die Folge nicht, verschwindet er.
        guard let known = episodes[place.season] else { return CatalogEpisode(season: place.season, episode: place.episode) }
        return known.first { $0.episode == place.episode }
    }

    private var buttons: some View {
        FlowLayout(spacing: 12 * Metrics.gapScale) {
            if shown.isMovie {
                Button { app.playFromCatalog(shown) } label: { Label("Abspielen", systemImage: "play.fill") }.buttonStyle(.themedProminent)
            } else if let wanted {
                Button { app.playFromCatalog(shown, wanted) } label: { Label("S\(wanted.season) E\(wanted.episode) abspielen", systemImage: "play.fill") }.buttonStyle(.themedProminent)
            }
            if let trailer = shown.trailer.flatMap(URL.init(string:)), trailer.scheme == "https" {
                Button {
                    openURL(trailer) { isOpen in if !isOpen { app.say("Auf diesem Gerät gibt es nichts, das den Trailer öffnen kann.") } }
                } label: { Label("Trailer", systemImage: "film") }
                .buttonStyle(.themed)
            }
        }
    }

    private func seasons(_ all: [CatalogSeason]) -> some View {
        let number = season ?? all[0].number, shownEpisodes = episodes[number]
        return VStack(alignment: .leading, spacing: 18) {
            SectionTitle((number == 0 ? "Extras" : "Staffel \(number)") + (shownEpisodes.map { " · \($0.count) \($0.count == 1 ? "Folge" : "Folgen")" } ?? ""))
            if all.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 12 * Metrics.gapScale) {
                        ForEach(all) { season in
                            Button(season.title) { self.season = season.number }
                                .buttonStyle(ThemedButtonStyle(isProminent: season.number == number))
                                .accessibilityAddTraits(season.number == number ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
            if let shownEpisodes {
                LazyVStack(spacing: 14) { ForEach(shownEpisodes) { episode in CatalogEpisodeRow(episode: episode, isWanted: episode.season == link.place?.season && episode.episode == link.place?.episode) { app.playFromCatalog(shown, episode) } } }
            } else if let problem = missed[number] {
                FailureView(message: problem) { Task { await loadEpisodes() } }.frame(maxWidth: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    /// Anders als in der Bibliothek führen die Schauspieler hier nirgends hin.
    private func cast(_ people: [CatalogPerson]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(theme.style.spec.words.cast)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                        VStack(spacing: 6) {
                            RemoteImage(url: person.picture.flatMap(URL.init(string:))).frame(width: Metrics.personWidth, height: Metrics.personWidth).clipShape(Circle())
                                .overlay { Circle().stroke(theme.outline, lineWidth: 2) }
                            Text(person.name ?? "").font(.system(.caption, weight: .heavy))
                            if let role = person.role, !role.isEmpty { Text(role).font(.system(.caption2, weight: .semibold)).opacity(0.75) }
                        }
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(theme.palette.background.text)
                        .frame(width: Metrics.personWidth + 14)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .padding(.horizontal)
        .padding(.horizontal, Metrics.safeEdge)
    }

    private var header: some View {
        RemoteImage(url: (shown.backdrop ?? shown.poster).flatMap(URL.init(string:)))
            .frame(height: headerHeight)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(shown.title).font(.system(.largeTitle, weight: .black)).lineLimit(3).minimumScaleFactor(0.6)
                    if let other = shown.originalTitle, other != shown.title { Text(other).font(.system(.headline, weight: .heavy)).lineLimit(1) }
                }
                .themedLettering()
                .entering(2, x: -50, y: 0)
                .padding()
                .padding(.horizontal, Metrics.safeEdge)
            }
            .overlay(alignment: .bottom) { Rectangle().fill(theme.outline).frame(height: theme.outlineWidth) }
    }

    private var headerHeight: CGFloat {
        #if os(tvOS)
        return 600
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? 440 : 320
        #endif
    }
}

private struct CatalogEpisodeRow: View {
    let episode: CatalogEpisode
    let isWanted: Bool
    let play: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        let isUpcoming = episode.isUpcoming(today: CatalogEpisode.today())
        Button(action: play) {
            HStack(spacing: 14) {
                RemoteImage(url: episode.picture.flatMap(URL.init(string:)))
                    .frame(width: Metrics.episodeWidth, height: Metrics.episodeWidth * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        if !isUpcoming {
                            Image(systemName: "play.fill").font(.callout.weight(.black)).foregroundStyle(theme.palette.accent.text).padding(9).background(theme.palette.accent.color, in: Circle())
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(.subheadline, weight: .heavy)).lineLimit(2)
                    if !details(isUpcoming).isEmpty { Text(details(isUpcoming)).font(.caption.weight(.semibold)).opacity(0.75) }
                    if let overview = episode.overview { Text(overview).font(.caption).opacity(0.85).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .disabled(isUpcoming)
        .opacity(isUpcoming ? 0.6 : 1)
        .accessibilityLabel("\(title) abspielen")
        .foregroundStyle(theme.palette.surface.text)
        .padding(10)
        .background(theme.palette.surface.color)
        .themedFrame(cornerRadius: 14)
    }

    private var title: String { "\(episode.episode). \(episode.title ?? "Folge \(episode.episode)")" }

    private func details(_ isUpcoming: Bool) -> String {
        let date = episode.date.flatMap { try? Date(String($0.prefix(10)), strategy: .iso8601.year().month().day()) }?.formatted(date: .long, time: .omitted)
        return [date.map { isUpcoming ? "Ab \($0)" : $0 }, episode.rating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) }, isWanted ? "Gesucht" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Zeigt, was der Server gerade tut, bis der Film von selbst startet.
struct CatalogSearchView: View {
    let search: CatalogSearch

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20 * Metrics.controlScale) {
            Text(title).font(.system(.title2, weight: .black)).multilineTextAlignment(.center)
            if let failure = search.failure {
                Text(failure).font(.headline).multilineTextAlignment(.center)
                FlowLayout(spacing: 12 * Metrics.gapScale) {
                    Button("Schließen") { dismiss() }.buttonStyle(.themedProminent)
                    Button("Noch einmal versuchen") { app.playFromCatalog(search.item, season: search.target.season, episode: search.target.episode) }.buttonStyle(.themed)
                }
            } else {
                ProgressView().controlSize(.large)
                Text(search.text).font(.headline)
                Text("Das kann ein paar Minuten dauern. Der Film startet von selbst.").font(.callout).opacity(0.75).multilineTextAlignment(.center)
                Button("Abbrechen") { dismiss() }.buttonStyle(.themed)
            }
        }
        .padding(30)
        .frame(maxWidth: 700 * Metrics.controlScale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ThemedBackground() }
        .onChange(of: search.isOver) { _, isOver in if isOver, search.failure == nil { dismiss() } }
        #if os(iOS)
        .presentationDetents([.medium])
        #endif
    }

    private var title: String {
        guard let episode = search.target.episode, let season = search.target.season else { return search.item.title }
        return "\(search.item.title) · S\(season) E\(episode)"
    }
}

/// Adresse der Servererweiterung. Meistens findet die App sie von selbst.
struct CatalogConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var address = ""
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                if app.catalog.isReachable == true {
                    Label("Verbunden", systemImage: "checkmark.circle.fill")
                } else if let failure = app.catalog.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                } else {
                    Label("Wird geprüft …", systemImage: "hourglass")
                }
                AppTextField("Leer: neben Jellyfin, Anschluss 8790", text: $address) { apply() }.autocorrectionDisabled()
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill") }
                Button("Übernehmen und prüfen") { apply() }
            } footer: {
                ListNote("Die Erweiterung „Pluuu Entdecken“ läuft auf demselben Rechner wie Jellyfin. Die App meldet sich dort mit deinem Jellyfin-Konto an, deshalb nimmt sie keine anderen Rechner an.")
            }
            .themedRows()
        }
        .themedPage()
        .navigationTitle("Servererweiterung")
        .onAppear { address = app.catalog.address ?? "" }
    }

    private func apply() {
        guard let client = app.client else { return }
        problem = CatalogClient.locate(server: client.baseURL, address: address) == nil ? "Diese Adresse gehört nicht zu deinem Jellyfin-Server, oder sie ist nicht verschlüsselt." : nil
        guard problem == nil else { return }
        app.catalog.setAddress(address)
        Task { await app.catalog.load(isForced: true) }
    }
}
