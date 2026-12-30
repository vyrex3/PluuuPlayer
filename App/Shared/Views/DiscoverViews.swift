import JellyfinKit
import SwiftUI
import TrackerKit

/// Alle Titel einer Reihe oder, ohne Reihe, die Treffer einer Suche.
struct DiscoverList: Hashable {
    let service: TrackerService
    var row: DiscoverRow?
    var term = ""

    var title: String { row?.title ?? "„\(term)“ bei \(service.title)" }
}

/// Kataloge der Tracker: Merkliste, Empfehlungen und was gerade angesagt ist. Oben wechselt man zwischen den Diensten.
struct DiscoverView: View {
    private enum Target: Hashable {
        case list(DiscoverList), item(DiscoverItem)
    }

    private struct ShownRow: Identifiable {
        let row: DiscoverRow
        let page: DiscoverPage
        let items: [DiscoverItem]
        var id: String { row.id }
    }

    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var term = ""
    @State private var target: Target?

    private var center: DiscoverCenter { app.discover }
    private var model: DiscoverModel { center.model }

    var body: some View {
        let rows = shownRows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                serviceBar
                if model.isSearchable { searchField }
                filterBar
                if !model.isConnected { signIn }
                ForEach(rows) { DiscoverRowView(service: model.service, row: $0.row, page: $0.page, items: $0.items) }
                state(isEmpty: rows.isEmpty).frame(maxWidth: .infinity)
                DiscoverCredit(service: model.service)
            }
            .padding(.vertical)
        }
        .themedPage()
        .task { await center.prepare(client) }
        .task(id: "\(model.service.rawValue)-\(model.session)") { model.open() }
        .navigationDestination(item: $target) { target in
            switch target {
            case .list(let list): DiscoverListView(client: client, list: list)
            case .item(let item): DiscoverDetailView(client: client, item: item)
            }
        }
        #if os(iOS)
        .refreshable { model.open(isForced: true) }
        #endif
    }

    private var shownRows: [ShownRow] {
        let filter = center.choice.filter
        return model.rows.compactMap { row in
            if let isMovies = row.isMovies, filter != .all, isMovies != (filter == .movies) { return nil }
            guard let page = model.page(row) else { return nil }
            let items = page.items.filter(isWanted)
            return items.isEmpty ? nil : ShownRow(row: row, page: page, items: items)
        }
    }

    private func isWanted(_ item: DiscoverItem) -> Bool {
        let choice = center.choice
        return (choice.filter == .all || item.isMovie == (choice.filter == .movies)) && (!choice.onlyServer || center.onServer(item) != nil)
    }

    // MARK: Kopf

    private var serviceBar: some View {
        chips {
            ForEach(DiscoverCenter.services) { service in
                chip(service.title, isOn: service == model.service) { center.choice.service = service }
            }
            if app.trackers.isConnected(.trakt) { NavigationLink(value: AppRoute.traktLibrary) { Label("Trakt-Bibliothek", systemImage: "bookmark.fill") }.buttonStyle(.themed) }
            NavigationLink(value: AppRoute.wishes) { Label("Wünsche", systemImage: "plus") }.buttonStyle(.themed)
        }
    }

    private var filterBar: some View {
        chips {
            ForEach(DiscoverFilter.allCases) { filter in
                chip(filter.title, isOn: filter == center.choice.filter) { center.choice.filter = filter }
            }
            Button { center.choice.onlyServer.toggle() } label: { Label("Auf meinem Server", systemImage: "server.rack") }
                .buttonStyle(ThemedButtonStyle(isProminent: center.choice.onlyServer))
                .accessibilityAddTraits(center.choice.onlyServer ? .isSelected : [])
            Button { target = model.surprise(isWanted).map(Target.item) } label: { Label("Überrasch mich!", systemImage: "dice.fill") }
                .buttonStyle(.themed)
            Button { model.open(isForced: true) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.themed)
                .accessibilityLabel("Neu laden")
        }
    }

    private func chips(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10 * Metrics.gapScale, content: content)
                .padding(.horizontal)
                .padding(.vertical, 4 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(ThemedButtonStyle(isProminent: isOn)).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            AppTextField("\(model.service.title) durchsuchen", text: $term) {
                let wanted = term.trimmingCharacters(in: .whitespaces)
                if !wanted.isEmpty { target = .list(DiscoverList(service: model.service, term: wanted)) }
            }
            .submitLabel(.search)
            .autocorrectionDisabled()
        }
        .themedPanel()
        .frame(maxWidth: 720 * Metrics.controlScale)
        .padding(.horizontal)
    }

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Melde dich bei \(model.service.title) an, dann siehst du hier auch deine Merkliste und persönliche Vorschläge.")
                .font(.callout.weight(.semibold))
            NavigationLink { TrackerView(service: model.service) } label: {
                Label("Bei \(model.service.title) anmelden", systemImage: "person.crop.circle.badge.checkmark")
            }
            .buttonStyle(.themedProminent)
        }
        .themedPanel()
        .frame(maxWidth: 720 * Metrics.controlScale)
        .padding(.horizontal)
    }

    @ViewBuilder
    private func state(isEmpty: Bool) -> some View {
        if !isEmpty {
            if model.isLoading { ProgressView() }
        } else if model.isLoading {
            BusyMascot()
        } else if let failure = model.failure {
            FailureView(message: failure) { model.open(isForced: true) }
        } else {
            MascotMessage(
                title: theme.style.spec.words.empty,
                message: center.choice.onlyServer ? "Von diesen Titeln liegt gerade keiner auf deinem Server." : "\(model.service.title) hat gerade nichts für diese Auswahl."
            )
        }
    }
}

/// Alles, was man bei Trakt gesammelt, gesehen, bewertet und in Listen geordnet hat.
struct TraktLibraryView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var filter = DiscoverFilter.all

    var body: some View {
        let library = app.discover.ownLibrary
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 10 * Metrics.gapScale) {
                    ForEach(DiscoverFilter.allCases) { choice in
                        Button(choice.title) { filter = choice }.buttonStyle(ThemedButtonStyle(isProminent: choice == filter)).accessibilityAddTraits(choice == filter ? .isSelected : [])
                    }
                    Button { Task { await library.load(isForced: true) } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.themed).accessibilityLabel("Neu laden")
                }
                .padding(.horizontal).padding(.vertical, Metrics.ringInset)
                ForEach(library.rows) { entry in
                    let items = entry.page.items.filter { filter == .all || $0.isMovie == (filter == .movies) }
                    if !items.isEmpty { DiscoverRowView(service: .trakt, row: entry.row, page: DiscoverPage(items, total: items.count), items: items) }
                }
                Group {
                    if library.isLoading {
                        if library.rows.isEmpty { BusyMascot() } else { ProgressView() }
                    } else if let failure = library.failure {
                        FailureView(message: failure) { Task { await library.load(isForced: true) } }
                    } else if library.rows.isEmpty {
                        MascotMessage(title: theme.style.spec.words.empty, message: "In deiner Trakt-Bibliothek ist noch nichts.")
                    }
                }
                .frame(maxWidth: .infinity)
                DiscoverCredit(service: .trakt)
            }
            .padding(.vertical)
        }
        .themedPage()
        .navigationTitle("Trakt-Bibliothek")
        .task { await app.discover.prepare(client) }
        .task { await library.load() }
    }
}

/// Jeder Dienst schreibt vor, wie die App ihn nennen muss.
private struct DiscoverCredit: View {
    let service: TrackerService

    var body: some View {
        Text(text).font(.caption.weight(.semibold)).opacity(0.7).padding(.horizontal)
    }

    private var text: String {
        switch service {
        case .trakt: "Listen und Bilder von Trakt. Pluuu Player nutzt Trakt, wird von Trakt aber weder unterstützt noch geprüft."
        case .weTrakr: "Listen von WeTrakr, Bilder von TMDB. Pluuu Player nutzt TMDB, wird von TMDB aber weder unterstützt noch geprüft."
        default: "Listen und Bilder von \(service.title)."
        }
    }
}

private extension DiscoverRow {
    var symbol: String {
        switch String(id.prefix { $0 != "-" }) {
        case Self.watchlist, "sammlung", "eigene": "bookmark.fill"
        case "gesehen": "checkmark.circle.fill"
        case Self.upcoming, "naechste", "erwartet", "vorgemerkt": "calendar"
        case "empfohlen", "passend": "hand.thumbsup.fill"
        case "angesagt", "heute": "chart.line.uptrend.xyaxis"
        case "kino", "heimkino": "film"
        default: "star.fill"
        }
    }
}

extension DiscoverItem {
    fileprivate var stars: String? { rating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) } }
    fileprivate var length: String? { episodes.map { $0 == 1 ? "1 Folge" : "\($0) Folgen" } }

    /// „Heute, 20:15 · S2 E3“
    fileprivate var schedule: String? { date.map { [Self.upcoming($0), episode].compactMap { $0 }.joined(separator: " · ") } }

    /// „Heute, 20:15“, „Morgen, 20:15“, „Mi., 20:15“ oder „3. Jan.“.
    static func upcoming(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let clock = date.formatted(date: .omitted, time: .shortened)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "Heute, \(clock)"
        case 1: return "Morgen, \(clock)"
        case 2 ... 6: return "\(date.formatted(.dateTime.weekday(.abbreviated))), \(clock)"
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}

// MARK: - Reihen und Kacheln

/// Überschrift mit Anzahl, darunter die Plakate.
private struct DiscoverRowView: View {
    let service: TrackerService
    let row: DiscoverRow
    let page: DiscoverPage
    let items: [DiscoverItem]

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: row.symbol).font(.headline).foregroundStyle(theme.palette.accent.color).accessibilityHidden(true)
                SectionTitle(row.title)
                let count = page.total.flatMap { $0 > 0 ? $0.formatted() : nil }
                if page.hasMore {
                    NavigationLink(value: DiscoverList(service: service, row: row)) {
                        HStack(spacing: 3) {
                            Text(count ?? "Alle")
                            Image(systemName: "chevron.right")
                        }
                        .font(.subheadline.weight(.heavy))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishButtonStyle())
                    .accessibilityLabel("Alle anzeigen: \(row.title)")
                } else if let count {
                    Text(count).font(.subheadline.weight(.bold)).opacity(0.75)
                }
            }
            .padding(.horizontal)
            .entering(x: -40, y: 0)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        DiscoverCard(item: item, width: Metrics.posterWidth, order: index)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            // Sonst schneidet tvOS die vergrößerte Kachel im Fokus ab.
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

/// Plakat aus dem Katalog eines Dienstes. Ein Zeichen zeigt, was auf dem eigenen Server liegt.
private struct DiscoverCard: View {
    let item: DiscoverItem
    var width: CGFloat?
    var order = 0

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let isOnServer = app.discover.onServer(item) != nil
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: item) {
                RemoteImage(url: item.poster.flatMap(URL.init(string:)))
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay(alignment: .topLeading) { badges }
                    .overlay(alignment: .bottomTrailing) { if isOnServer { serverMark } }
                    .themedFrame()
                    .contentShape(Rectangle())
            }
            .cardButtonStyle()
            .accessibilityLabel([item.title, item.year.map(String.init), isOnServer ? "auf deinem Server" : nil].compactMap { $0 }.joined(separator: ", "))
            CardCaption(title: item.title, subtitle: facts)
        }
        .frame(width: width)
        .entering(order)
    }

    private var facts: String? {
        let facts = [item.stars, item.year.map(String.init), item.minutes.map { "\($0) Min." }].compactMap { $0 }
        return facts.isEmpty ? nil : facts.joined(separator: " · ")
    }

    private var badges: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach([item.schedule ?? item.note, item.length].compactMap { $0 }, id: \.self) { text in
                Text(text).font(.system(.caption2, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(7)
    }

    private var serverMark: some View {
        Image(systemName: "play.fill").font(.caption.weight(.black)).foregroundStyle(theme.palette.accent.text)
            .padding(7)
            .background(theme.palette.accent.color, in: Circle())
            .overlay { Circle().stroke(theme.outline, lineWidth: 2) }
            .padding(7)
    }
}

/// Alle Titel einer Reihe oder die Treffer einer Suche als Raster.
struct DiscoverListView: View {
    let client: JellyfinClient
    let list: DiscoverList

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var items: [DiscoverItem] = []
    @State private var page = 0
    @State private var isFinished = false
    @State private var isLoading = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)], spacing: Metrics.spacing) {
                ForEach(items) { item in
                    DiscoverCard(item: item)
                        .onAppear {
                            if items.suffix(12).contains(where: { $0.id == item.id }) { Task { await loadMore() } }
                        }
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
                    MascotMessage(
                        title: theme.style.spec.words.empty,
                        message: list.row == nil ? "\(list.service.title) kennt nichts zu „\(list.term)“." : "Hier gibt es gerade nichts."
                    )
                }
            }
        }
        .task {
            await app.discover.prepare(client)
            if items.isEmpty { await loadMore() }
        }
    }

    private func loadMore() async {
        guard !isLoading, !isFinished else { return }
        isLoading = true
        failure = nil
        defer { isLoading = false }
        let model = app.discover.model(for: list.service)
        do {
            let found = if let row = list.row {
                try await model.load(row, page: page + 1)
            } else {
                try await model.search(list.term, page: page + 1)
            }
            let known = Set(items.map(\.id))
            items += found.items.filter { !known.contains($0.id) }
            page += 1
            isFinished = !found.hasMore
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

// MARK: - Ein Titel

/// Alles zu einem Titel aus dem Katalog: Beschreibung, Trailer, Merkliste, Bewertung und der Weg zum eigenen Server.
struct DiscoverDetailView: View {
    let client: JellyfinClient
    let item: DiscoverItem

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var details: DiscoverDetails?
    @State private var found: JellyfinItem?
    @State private var isSearching = true
    @State private var isWorking = false
    @State private var isRating = false
    @State private var stars: Int?
    @State private var message: String?

    private var shown: DiscoverItem { details?.item ?? item }
    private var model: DiscoverModel { app.discover.model(for: item.service) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                VStack(alignment: .leading, spacing: 20) {
                    FlowLayout(spacing: 8) {
                        ForEach(Array(facts.enumerated()), id: \.element) { index, fact in Sticker(fact).entering(index) }
                    }
                    buttons.entering(3)
                    if isRating { ratingBar }
                    if let message { Text(message).font(.callout.weight(.bold)) }
                    if let overview = shown.overview {
                        Text(overview).frame(maxWidth: .infinity, alignment: .leading).themedPanel().entering(5)
                    }
                }
                .padding(.horizontal)
                .padding(.horizontal, Metrics.safeEdge)
                if let related = details?.related, !related.isEmpty {
                    DiscoverRowView(service: item.service, row: DiscoverRow("aehnlich", "Das könnte dir auch gefallen"), page: DiscoverPage(related), items: related)
                        .padding(.horizontal, Metrics.safeEdge)
                }
                DiscoverCredit(service: item.service).padding(.horizontal, Metrics.safeEdge)
            }
            .padding(.bottom, 40)
        }
        .themedPage()
        .ignoresSafeArea(edges: Metrics.bleedEdges)
        .task { if details == nil { details = await model.details(of: item) } }
        .task {
            found = await app.discover.findOnServer(item, client)
            isSearching = false
        }
    }

    private var header: some View {
        RemoteImage(url: (shown.backdrop ?? shown.poster).flatMap(URL.init(string:)))
            .frame(height: headerHeight)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(shown.title).font(.system(.largeTitle, weight: .black)).lineLimit(3).minimumScaleFactor(0.6)
                    if let other = shown.otherTitle { Text(other).font(.system(.headline, weight: .heavy)).lineLimit(1) }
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

    private var facts: [String] {
        let kind = switch shown.kind {
        case .movie: "Film"
        case .show: "Serie"
        case .anime: "Anime"
        }
        let known = [kind, shown.year.map(String.init), shown.minutes.map { (Double($0) * 60).shortDuration }, shown.length, shown.stars, shown.schedule ?? shown.note]
        return known.compactMap { $0 } + shown.genres.prefix(4)
    }

    private var buttons: some View {
        FlowLayout(spacing: 12 * Metrics.gapScale) {
            if let found {
                NavigationLink(value: found) { Label("Auf deinem Server öffnen", systemImage: "play.fill") }.buttonStyle(.themedProminent)
            } else if !isSearching, app.wishes.isConnected {
                wishLink
            } else {
                Label(isSearching ? "Suche auf deinem Server …" : "Nicht auf deinem Server", systemImage: isSearching ? "magnifyingglass" : "info.circle")
                    .font(.callout.weight(.bold)).padding(.vertical, 12)
            }
            if model.isConnected {
                let isSaved = model.isOnWatchlist(shown)
                Button {
                    work(isSaved ? "Von der Merkliste genommen." : "Steht jetzt auf deiner Merkliste.") { try await model.setWatchlist(shown, !isSaved) }
                } label: {
                    Label(isSaved ? "Von der Merkliste nehmen" : "Auf die Merkliste", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                }
                .buttonStyle(.themed)
                .disabled(isWorking)
                Button { isRating.toggle() } label: { Label(stars.map { "Bewertet: \($0)" } ?? "Bewerten", systemImage: "star.fill") }
                    .buttonStyle(ThemedButtonStyle(isProminent: isRating))
                if item.service == .trakt {
                    Button { work("Steht jetzt in deiner Trakt-Bibliothek.") { try await model.collect(shown) } } label: { Label("In die Bibliothek", systemImage: "plus") }.buttonStyle(.themed).disabled(isWorking)
                }
            } else {
                NavigationLink { TrackerView(service: item.service) } label: {
                    Label("Bei \(item.service.title) anmelden", systemImage: "person.crop.circle.badge.checkmark")
                }
                .buttonStyle(.themed)
            }
            #if os(iOS)
            if let trailer = shown.trailer.flatMap(URL.init(string:)) {
                Button { openURL(trailer) } label: { Label("Trailer", systemImage: "play.rectangle.fill") }.buttonStyle(.themed)
            }
            if let link = shown.link.flatMap(URL.init(string:)) {
                Button { openURL(link) } label: { Label("Bei \(item.service.title) ansehen", systemImage: "arrow.up.right.square") }.buttonStyle(.themed)
            }
            #endif
        }
    }

    /// Kennt der Dienst die Nummer bei TMDB, geht es direkt zum Titel. Sonst muss die Suche helfen, etwa bei Anime.
    @ViewBuilder
    private var wishLink: some View {
        let label = Label("Wünschen", systemImage: "plus")
        if let wish { NavigationLink(value: wish) { label }.buttonStyle(.themedProminent) } else { NavigationLink(value: WishList.search(shown.title)) { label }.buttonStyle(.themedProminent) }
    }

    private var wish: WishItem? {
        guard let id = shown.ids["tmdb"].flatMap(Int.init) else { return nil }
        var wish = WishItem(tmdbId: id, isMovie: shown.isMovie, title: shown.title)
        (wish.otherTitle, wish.year, wish.overview, wish.rating) = (shown.otherTitle, shown.year, shown.overview, shown.rating)
        if !shown.isMovie { wish.tvdbId = shown.ids["tvdb"].flatMap(Int.init) }
        (wish.poster, wish.backdrop) = (shown.poster.flatMap(URL.init(string:)), shown.backdrop.flatMap(URL.init(string:)))
        return wish
    }

    private var ratingBar: some View {
        FlowLayout(spacing: 8) {
            ForEach(1 ... 10, id: \.self) { value in
                Button("\(value)") {
                    work("Mit \(value) von 10 bewertet.") {
                        try await model.rate(shown, stars: value)
                        stars = value
                        isRating = false
                    }
                }
                .buttonStyle(ThemedButtonStyle(isProminent: stars == value))
                .accessibilityLabel("Mit \(value) bewerten")
            }
        }
    }

    private func work(_ done: String, _ action: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            do {
                try await action()
                message = done
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}
