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
                MascotMessage(title: "Wünsch dir was!", message: "Verbinde Seerr, Radarr oder Sonarr. Dann suchst du hier Filme und Serien, die auf deinem Server noch fehlen, und ein Tipp holt sie.") {
                    NavigationLink { WishConnectView() } label: { Label("Jetzt verbinden", systemImage: "plus") }.buttonStyle(.themedProminent)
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

    private var wanted: String {
        guard app.wishes.hasSonarr else { return "einem Film" }
        return app.wishes.hasRadarr ? "einem Film oder einer Serie" : "einer Serie"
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
            MascotMessage(title: theme.style.spec.words.empty, message: wishes.hasSeerr ? "Seerr hat gerade keine Vorschläge." : "Such oben nach \(wanted). Was gerade lädt, siehst du dann hier.")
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
            found = await app.discover.findOnServer(DiscoverItem(item), client)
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
        let seasons = chosen.isEmpty ? nil : chosen.sorted()
        let usesSeerr = wishes.usesSeerr(shown), goesDirect = wishes.goesDirect(shown)
        return FlowLayout(spacing: 12 * Metrics.gapScale) {
            if let found { NavigationLink(value: found) { Label("Auf deinem Server öffnen", systemImage: "play.fill") }.buttonStyle(.themedProminent) }
            if isWorking {
                ProgressView().padding(.vertical, 12)
            } else {
                if !usesSeerr, !goesDirect {
                    Label(shown.missingService, systemImage: "info.circle").font(.callout.weight(.bold)).padding(.vertical, 12)
                } else if shown.isOpen {
                    Button { work("Ist gewünscht. Sobald es da ist, findest du es in deiner Mediathek.") { try await wishes.wish(shown, seasons: seasons) } } label: {
                        Label(wishTitle(shown, seasons ?? []), systemImage: "plus")
                    }
                    .buttonStyle(ThemedButtonStyle(isProminent: found == nil))
                    if usesSeerr, goesDirect {
                        Button { work(shown.isMovie ? "Radarr sucht den Film jetzt." : "Sonarr sucht die Serie jetzt.") { try await wishes.addDirectly(shown, seasons: seasons) } } label: {
                            Label(shown.isMovie ? "Direkt zu Radarr" : "Direkt zu Sonarr", systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(.themed)
                    }
                }
                if shown.state == .pending, shown.requestId != nil {
                    Button { work("Der Wunsch ist zurückgenommen.") { try await wishes.withdraw(shown) } } label: { Label("Wunsch zurücknehmen", systemImage: "xmark") }.buttonStyle(.themed)
                }
            }
        }
    }

    private func wishTitle(_ shown: WishItem, _ seasons: [Int]) -> String {
        if shown.isMovie { return app.wishes.usesSeerr(shown) ? "Wünschen" : "Zu Radarr hinzufügen" }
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
                    Button(season.title) {
                        if chosen.remove(season.number) == nil { chosen.insert(season.number) }
                    }
                    .buttonStyle(ThemedButtonStyle(isProminent: chosen.contains(season.number)))
                    .accessibilityAddTraits(chosen.contains(season.number) ? .isSelected : [])
                    .disabled(!season.isOpen || isWorking)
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
                // Der Dienst kennt danach auch den Stand jeder Staffel.
                if let fresh = try? await app.wishes.details(item) { details = fresh }
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// MARK: - Verbinden

/// Radarr oder Sonarr, was man eintippt und was der Dienst anbietet.
private struct ServiceForm {
    var address = ""
    var key = ""
    var failure: String?
    var profiles: [WishChoice] = []
    var folders: [WishFolder] = []

    mutating func take(_ result: Result<(profiles: [WishChoice], folders: [WishFolder]), Error>) {
        switch result {
        case .success(let found): (profiles, folders) = (found.profiles, found.folders)
        case .failure(let error): if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

/// Seerr, Radarr und Sonarr verbinden.
struct WishConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var seerrAddress = ""
    @State private var seerrKey = ""
    @State private var radarr = ServiceForm()
    @State private var sonarr = ServiceForm()
    @State private var usesKey = false
    @State private var isWorking = false
    @State private var seerrFailure: String?

    var body: some View {
        let wishes = app.wishes, saved = wishes.saved
        Form {
            if wishes.hasSeerr { seerr(wishes).themedRows() } else { connectSeerr(wishes).themedRows() }
            if wishes.hasRadarr {
                connected(
                    "Radarr", wishes.hasSeerr ? "Zeigt, was gerade lädt. Mit „Direkt zu Radarr“ geht ein Film auch ohne Seerr dorthin." : "Neue Filme gehen direkt an Radarr und werden sofort gesucht.",
                    radarr, saved.radarr, saved.profile, { wishes.setRadarr(profile: $0) }, disconnect: wishes.disconnectRadarr
                ) { folder("Ordner", radarr.folders, saved.folder) { wishes.setRadarr(folder: $0) } }.themedRows()
            } else {
                connect("Radarr", "Filme", $radarr) { try await wishes.connectRadarr($0, key: $1) }.themedRows()
            }
            if wishes.hasSonarr {
                connected(
                    "Sonarr", wishes.hasSeerr ? "Zeigt, was gerade lädt. Mit „Direkt zu Sonarr“ geht eine Serie auch ohne Seerr dorthin." : "Neue Serien gehen direkt an Sonarr und werden sofort gesucht.",
                    sonarr, saved.sonarr, saved.sonarrProfile, { wishes.setSonarr(profile: $0) }, disconnect: wishes.disconnectSonarr
                ) {
                    folder("Ordner", sonarr.folders, saved.sonarrFolder) { wishes.setSonarr(folder: $0) }
                    if sonarr.folders.count > 1 { folder("Ordner für Anime", sonarr.folders, saved.animeFolder ?? saved.sonarrFolder) { wishes.setSonarr(anime: $0) } }
                }.themedRows()
            } else {
                connect("Sonarr", "Serien", $sonarr) { try await wishes.connectSonarr($0, key: $1) }.themedRows()
            }
        }
        .themedPage()
        .navigationTitle("Seerr, Radarr und Sonarr")
        .task(id: saved.radarr) {
            do { radarr.take(.success(try await wishes.radarrChoices())) } catch { radarr.take(.failure(error)) }
        }
        .task(id: saved.sonarr) {
            do { sonarr.take(.success(try await wishes.sonarrChoices())) } catch { sonarr.take(.failure(error)) }
        }
    }

    private func seerr(_ wishes: WishCenter) -> some View {
        Section {
            Label("Verbunden als \(wishes.saved.account ?? "Seerr")", systemImage: "checkmark.circle.fill")
            LabeledContent("Adresse", value: wishes.saved.seerr?.absoluteString ?? "")
            Button("Seerr trennen", role: .destructive) { wishes.disconnectSeerr() }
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

    private func connected(
        _ name: String, _ note: String, _ form: ServiceForm, _ address: URL?, _ profile: Int?, _ setProfile: @escaping (Int) -> Void, disconnect: @escaping () -> Void, @ViewBuilder folders: () -> some View
    ) -> some View {
        Section {
            Label("Verbunden", systemImage: "checkmark.circle.fill")
            LabeledContent("Adresse", value: address?.absoluteString ?? "")
            if let first = form.profiles.first {
                Picker("Qualität", selection: Binding { profile ?? first.id } set: { setProfile($0) }) { ForEach(form.profiles) { Text($0.name).tag($0.id) } }
            }
            folders()
            if let failure = form.failure { Label(failure, systemImage: "exclamationmark.triangle.fill") }
            Button("\(name) trennen", role: .destructive, action: disconnect)
        } header: { ListNote(name) } footer: { ListNote(note) }
    }

    @ViewBuilder
    private func folder(_ title: String, _ folders: [WishFolder], _ chosen: String?, _ choose: @escaping (String) -> Void) -> some View {
        if let first = folders.first {
            Picker(title, selection: Binding { chosen ?? first.path } set: { choose($0) }) {
                ForEach(folders) { folder in
                    Text(folder.path + (folder.freeGigabytes.map { " · \($0.formatted(.number.precision(.fractionLength(0)))) GB frei" } ?? "")).tag(folder.path)
                }
            }
        }
    }

    /// - Parameter kind: „Filme“ oder „Serien“.
    private func connect(_ name: String, _ kind: String, _ form: Binding<ServiceForm>, _ action: @escaping @MainActor (String, String) async throws -> Void) -> some View {
        let shown = form.wrappedValue
        return Section {
            address("Adresse von \(name)", form.address)
            SecureField("API-Schlüssel von \(name)", text: form.key)
            Button("\(name) verbinden") { work { form.wrappedValue.failure = $0 } action: { try await action(shown.address, shown.key) } }
                .disabled(isWorking || shown.address.isEmpty)
            if let failure = shown.failure { Label(failure, systemImage: "exclamationmark.triangle.fill") }
        } header: { ListNote(name) } footer: {
            ListNote("Nur für \(kind). Den Schlüssel findest du in \(name) unter Settings, General, Security. Er bleibt im Schlüsselbund auf diesem Gerät.")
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
