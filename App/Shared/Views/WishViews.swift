import JellyfinKit
import SwiftUI
import TrackerKit

/// Eine ganze Reihe oder, ohne Reihe, die Treffer einer Suche.
struct WishList: Hashable {
    var rowId: String?
    var title: String
    var term = ""

    static func search(_ term: String) -> WishList { WishList(title: "„\(term)“ wünschen", term: term) }
}

/// Filme und Serien wünschen, die auf dem Server noch fehlen, und sehen, was gerade lädt.
struct WishesView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var term = ""
    @State private var found: WishList?

    var body: some View {
        let wishes = app.wishes
        ScrollView {
            if wishes.isConnected {
                LazyVStack(alignment: .leading, spacing: 24) {
                    searchField
                    if !wishes.queue.isEmpty { WishRowView(title: "Lädt gerade", items: wishes.queue) }
                    if !wishes.requests.isEmpty { WishRowView(title: "Deine Wünsche", items: wishes.requests) }
                    ForEach(wishes.rows) { WishRowView(title: $0.title, items: $0.items, list: WishList(rowId: $0.id, title: $0.title)) }
                    state(isEmpty: wishes.queue.isEmpty && wishes.requests.isEmpty && wishes.rows.isEmpty).frame(maxWidth: .infinity)
                    if wishes.hasSeerr {
                        Text("Listen aus deinem Seerr, Bilder von TMDB. Pluuu Player nutzt TMDB, wird von TMDB aber weder unterstützt noch geprüft.")
                            .font(.caption.weight(.semibold)).opacity(0.7).padding(.horizontal)
                    }
                }
                .padding(.vertical)
            } else {
                MascotMessage(title: "Wünsch dir was!", message: "Verbinde Seerr oder Radarr. Dann suchst du hier Filme und Serien, die auf deinem Server noch fehlen, und ein Tipp holt sie.") {
                    NavigationLink { WishConnectView() } label: { Label("Seerr oder Radarr verbinden", systemImage: "plus") }.buttonStyle(.themedProminent)
                }
                .frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .themedPage()
        .navigationTitle("Wünsche")
        .navigationDestination(item: $found) { WishListView(client: client, list: $0) }
        .task(id: wishes.isConnected) {
            await wishes.load()
            while !Task.isCancelled, wishes.isConnected {
                try? await Task.sleep(for: .seconds(10))
                await wishes.refresh()
            }
        }
        #if os(iOS)
        .refreshable { await wishes.load(isForced: true) }
        #endif
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField("Film oder Serie suchen", text: $term)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit {
                        let wanted = term.trimmingCharacters(in: .whitespaces)
                        if !wanted.isEmpty { found = .search(wanted) }
                    }
            }
            .themedPanel()
            NavigationLink { WishConnectView() } label: { Image(systemName: "gearshape.fill") }.buttonStyle(.themed).accessibilityLabel("Verbindung einstellen")
        }
        .frame(maxWidth: 760 * Metrics.controlScale)
        .padding(.horizontal)
        #if os(tvOS)
        .focusSection()
        #endif
    }

    @ViewBuilder
    private func state(isEmpty: Bool) -> some View {
        let wishes = app.wishes
        if !isEmpty {
            if wishes.isLoading { ProgressView() }
        } else if wishes.isLoading {
            BusyMascot()
        } else if let failure = wishes.failure {
            FailureView(message: failure) { Task { await wishes.load(isForced: true) } }
        } else {
            MascotMessage(title: theme.style.spec.words.empty, message: wishes.hasSeerr ? "Seerr hat gerade keine Vorschläge." : "Such oben nach einem Film. Was Radarr lädt, siehst du dann hier.")
        }
    }
}

private struct WishRowView: View {
    let title: String
    let items: [WishItem]
    var list: WishList?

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
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in WishCard(item: item, width: Metrics.posterWidth, order: index) }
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

/// Plakat mit dem Stand des Wunsches und dem Fortschritt des Downloads.
private struct WishCard: View {
    let item: WishItem
    var width: CGFloat?
    var order = 0

    @Environment(AppModel.self) private var app

    var body: some View {
        let shown = app.wishes.latest(item)
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: item) {
                RemoteImage(url: shown.poster)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        if let state = shown.stateTitle {
                            Text(state).font(.system(.caption2, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 7))
                                .padding(7)
                        }
                    }
                    .overlay(alignment: .bottom) { if shown.state == .loading, let progress = shown.progress { ProgressView(value: progress).padding(9) } }
                    .themedFrame()
                    .contentShape(Rectangle())
            }
            .cardButtonStyle()
            .accessibilityLabel([shown.title, shown.year.map(String.init), shown.stateTitle].compactMap { $0 }.joined(separator: ", "))
            CardCaption(title: shown.title, subtitle: shown.timeLeft ?? [shown.stars, shown.year.map(String.init), shown.isMovie ? "Film" : "Serie"].compactMap { $0 }.joined(separator: " · "))
        }
        .frame(width: width)
        .entering(order)
    }
}

struct WishListView: View {
    let client: JellyfinClient
    let list: WishList

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var items: [WishItem] = []
    @State private var page = 0
    @State private var isFinished = false
    @State private var isLoading = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)], spacing: Metrics.spacing) {
                ForEach(items) { item in
                    WishCard(item: item).onAppear { if items.suffix(12).contains(where: { $0.id == item.id }) { Task { await loadMore() } } }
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
                    MascotMessage(title: theme.style.spec.words.empty, message: list.rowId == nil ? "Zu „\(list.term)“ ist nichts bekannt." : "Hier gibt es gerade nichts.")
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
            let found: WishPage
            if let id = list.rowId {
                guard let row = app.wishes.rows.first(where: { $0.id == id }) else {
                    isFinished = true
                    return
                }
                found = try await row.more(page + 1)
            } else {
                found = try await app.wishes.search(list.term, page: page + 1)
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

/// Ein Titel zum Wünschen, bei Serien mit Staffeln zum Auswählen.
struct WishDetailView: View {
    let client: JellyfinClient
    let item: WishItem

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var details: WishItem?
    @State private var found: JellyfinItem?
    @State private var chosen: Set<Int> = []
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        let shown = app.wishes.latest(details ?? item)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(shown)
                VStack(alignment: .leading, spacing: 20) {
                    FlowLayout(spacing: 8) { ForEach(Array(facts(shown).enumerated()), id: \.element) { index, fact in Sticker(fact).entering(index) } }
                    if shown.state == .loading, let progress = shown.progress { ProgressView(value: progress).frame(maxWidth: 520 * Metrics.controlScale) }
                    buttons(shown).entering(3)
                    if let message { Text(message).font(.callout.weight(.bold)) }
                    if !shown.isMovie, !shown.seasons.isEmpty { seasons(shown) }
                    if let overview = shown.overview { Text(overview).frame(maxWidth: .infinity, alignment: .leading).themedPanel().entering(5) }
                }
                .padding(.horizontal)
                .padding(.horizontal, Metrics.safeEdge)
            }
            .padding(.bottom, 40)
        }
        .themedPage()
        .ignoresSafeArea(edges: Metrics.bleedEdges)
        .task {
            do { details = try await app.wishes.details(item) } catch { if !error.isCancellation { message = error.localizedDescription } }
        }
        .task {
            await app.discover.prepare(client)
            found = await app.discover.findOnServer(DiscoverItem(tmdbId: item.tmdbId, isMovie: item.isMovie, title: item.title, otherTitle: item.otherTitle, year: item.year), client)
        }
    }

    private func header(_ shown: WishItem) -> some View {
        RemoteImage(url: shown.backdrop ?? shown.poster)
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

    private func facts(_ shown: WishItem) -> [String] {
        [shown.isMovie ? "Film" : "Serie", shown.year.map(String.init), shown.stars, shown.stateTitle, shown.timeLeft, shown.by.map { "Gewünscht von \($0)" }].compactMap { $0 }
    }

    private func buttons(_ shown: WishItem) -> some View {
        let wishes = app.wishes
        let seasons = chosen.sorted()
        return FlowLayout(spacing: 12 * Metrics.gapScale) {
            if let found { NavigationLink(value: found) { Label("Auf deinem Server öffnen", systemImage: "play.fill") }.buttonStyle(.themedProminent) }
            if isWorking {
                ProgressView().padding(.vertical, 12)
            } else {
                if shown.isOpen, wishes.hasSeerr || shown.isMovie {
                    Button { work("Ist gewünscht. Sobald es da ist, findest du es in deiner Mediathek.") { try await wishes.wish(shown, seasons: seasons.isEmpty ? nil : seasons) } } label: {
                        Label(wishTitle(shown, seasons), systemImage: "plus")
                    }
                    .buttonStyle(ThemedButtonStyle(isProminent: found == nil))
                } else if !shown.isMovie, !wishes.hasSeerr {
                    Label("Serien gehen nur über Seerr", systemImage: "info.circle").font(.callout.weight(.bold)).padding(.vertical, 12)
                }
                if wishes.hasSeerr, wishes.hasRadarr, shown.isMovie, shown.isOpen {
                    Button { work("Radarr sucht den Film jetzt.") { try await wishes.addToRadarr(shown) } } label: { Label("Direkt zu Radarr", systemImage: "arrow.down.circle.fill") }.buttonStyle(.themed)
                }
                if shown.state == .pending, shown.requestId != nil {
                    Button { work("Der Wunsch ist zurückgenommen.") { try await wishes.withdraw(shown) } } label: { Label("Wunsch zurücknehmen", systemImage: "xmark") }.buttonStyle(.themed)
                }
            }
        }
    }

    private func wishTitle(_ shown: WishItem, _ seasons: [Int]) -> String {
        if shown.isMovie { return app.wishes.hasSeerr ? "Wünschen" : "Zu Radarr hinzufügen" }
        switch seasons.count {
        case 0: return "Alle fehlenden Staffeln wünschen"
        case 1: return "Staffel \(seasons[0]) wünschen"
        default: return "\(seasons.count) Staffeln wünschen"
        }
    }

    private func seasons(_ shown: WishItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Staffeln")
            FlowLayout(spacing: 10 * Metrics.gapScale) {
                ForEach(shown.seasons, id: \.number) { season in
                    let isOpen = season.state == .none || season.state == .declined || season.state == .partly
                    Button("Staffel \(season.number) · \(season.state.title() ?? "\(season.episodes) Folgen")") {
                        if chosen.remove(season.number) == nil { chosen.insert(season.number) }
                    }
                    .buttonStyle(ThemedButtonStyle(isProminent: chosen.contains(season.number)))
                    .accessibilityAddTraits(chosen.contains(season.number) ? .isSelected : [])
                    .disabled(!isOpen || isWorking)
                }
            }
        }
    }

    private func work(_ done: String, _ action: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            do {
                try await action()
                chosen = []
                message = done
                // Seerr kennt danach auch den Stand jeder Staffel.
                if let fresh = try? await app.wishes.details(item) { details = fresh }
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// MARK: - Verbinden

/// Seerr und Radarr verbinden.
struct WishConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var seerrAddress = ""
    @State private var seerrKey = ""
    @State private var radarrAddress = ""
    @State private var radarrKey = ""
    @State private var usesKey = false
    @State private var isWorking = false
    @State private var seerrFailure: String?
    @State private var radarrFailure: String?
    @State private var profiles: [RadarrChoice] = []
    @State private var folders: [RadarrFolder] = []

    var body: some View {
        let wishes = app.wishes
        Form {
            if wishes.hasSeerr { seerr(wishes).themedRows() } else { connectSeerr(wishes).themedRows() }
            if wishes.hasRadarr { radarr(wishes).themedRows() } else { connectRadarr(wishes).themedRows() }
        }
        .themedPage()
        .navigationTitle("Radarr und Seerr")
        .task(id: wishes.saved.radarr) {
            do { (profiles, folders) = try await wishes.radarrChoices() } catch { if !error.isCancellation { radarrFailure = error.localizedDescription } }
        }
    }

    private func seerr(_ wishes: WishCenter) -> some View {
        Section {
            Label("Verbunden als \(wishes.saved.account ?? "Seerr")", systemImage: "checkmark.circle.fill")
            LabeledContent("Adresse", value: wishes.saved.seerr?.absoluteString ?? "")
            Button("Trennen", role: .destructive) { wishes.disconnectSeerr() }
        } header: { ListNote("Seerr") } footer: {
            ListNote("Neue Wünsche gehen an Seerr. Ob sie erst jemand freigeben muss, legt der Verwalter dort fest.")
        }
    }

    private func connectSeerr(_ wishes: WishCenter) -> some View {
        Section {
            address("Adresse von Seerr", $seerrAddress)
            if usesKey { SecureField("API-Schlüssel von Seerr", text: $seerrKey) }
            Button(usesKey ? "Verbinden" : "Mit Jellyfin verbinden") {
                work { seerrFailure = $0 } action: { try await wishes.connectSeerr(seerrAddress, key: usesKey ? seerrKey.trimmingCharacters(in: .whitespacesAndNewlines) : nil) }
            }
            .disabled(isWorking || seerrAddress.isEmpty)
            Button(usesKey ? "Lieber mit Jellyfin" : "Lieber mit Schlüssel") { usesKey.toggle() }
            if let seerrFailure { Label(seerrFailure, systemImage: "exclamationmark.triangle.fill") }
        } header: { ListNote("Seerr") } footer: {
            ListNote(usesKey ? "Den Schlüssel findest du in Seerr unter Einstellungen, Allgemein. Er bleibt im Schlüsselbund auf diesem Gerät."
                : "Für Filme und Serien, auch mit Jellyseerr. Die App meldet dich dort mit deinem Jellyfin-Konto an, ein Passwort brauchst du nicht.")
        }
    }

    private func radarr(_ wishes: WishCenter) -> some View {
        Section {
            Label("Verbunden", systemImage: "checkmark.circle.fill")
            LabeledContent("Adresse", value: wishes.saved.radarr?.absoluteString ?? "")
            if !profiles.isEmpty {
                Picker("Qualität", selection: Binding { wishes.saved.profile ?? profiles[0].id } set: { wishes.setRadarr(profile: $0) }) { ForEach(profiles) { Text($0.name).tag($0.id) } }
            }
            if !folders.isEmpty {
                Picker("Ordner", selection: Binding { wishes.saved.folder ?? folders[0].path } set: { wishes.setRadarr(folder: $0) }) {
                    ForEach(folders) { folder in
                        Text(folder.path + (folder.freeGigabytes.map { " · \($0.formatted(.number.precision(.fractionLength(0)))) GB frei" } ?? "")).tag(folder.path)
                    }
                }
            }
            if let radarrFailure { Label(radarrFailure, systemImage: "exclamationmark.triangle.fill") }
            Button("Trennen", role: .destructive) { wishes.disconnectRadarr() }
        } header: { ListNote("Radarr") } footer: {
            ListNote(wishes.hasSeerr ? "Zeigt, was gerade lädt. Mit „Direkt zu Radarr“ geht ein Film auch ohne Seerr dorthin." : "Neue Filme gehen direkt an Radarr und werden sofort gesucht.")
        }
    }

    private func connectRadarr(_ wishes: WishCenter) -> some View {
        Section {
            address("Adresse von Radarr", $radarrAddress)
            SecureField("API-Schlüssel von Radarr", text: $radarrKey)
            Button("Radarr verbinden") { work { radarrFailure = $0 } action: { try await wishes.connectRadarr(radarrAddress, key: radarrKey) } }
                .disabled(isWorking || radarrAddress.isEmpty)
            if let radarrFailure { Label(radarrFailure, systemImage: "exclamationmark.triangle.fill") }
        } header: { ListNote("Radarr") } footer: {
            ListNote("Nur für Filme. Den Schlüssel findest du in Radarr unter Settings, General, Security. Er bleibt im Schlüsselbund auf diesem Gerät.")
        }
    }

    private func address(_ title: String, _ text: Binding<String>) -> some View {
        TextField(title, text: text).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
    }

    private func work(_ fail: @escaping @MainActor (String?) -> Void, action: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        fail(nil)
        Task {
            do { try await action() } catch { if !error.isCancellation { fail(error.localizedDescription) } }
            isWorking = false
        }
    }
}
