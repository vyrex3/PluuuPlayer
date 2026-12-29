import Foundation
import JellyfinKit
import Observation
import TrackerKit

/// Eine Reihe auf der Seite „Wünsche“.
struct WishRow: Identifiable {
    let id: String
    let title: String
    let items: [WishItem]
    let more: @Sendable (Int) async throws -> WishPage
}

/// Verbindet die App mit Seerr und Radarr. Ist Seerr da, laufen Wünsche darüber, sonst gehen Filme gleich an Radarr.
@MainActor
@Observable
final class WishCenter {
    /// Liegt im Schlüsselbund, wie alle Anmeldungen.
    struct Connection: Codable, Equatable {
        var seerr: URL?
        var seerrKey: String?
        var seerrCookie: String?
        var account: String?
        var radarr: URL?
        var radarrKey: String?
        var profile: Int?
        var folder: String?
    }

    private static let key = "wuensche"

    private(set) var saved: Connection
    private(set) var rows: [WishRow] = []
    private(set) var requests: [WishItem] = []
    private(set) var queue: [WishItem] = []
    private(set) var failure: String?
    private(set) var isLoading = false
    private var changed: [String: WishItem] = [:]
    private var seerr: SeerrClient?
    private var radarr: RadarrClient?
    @ObservationIgnored var client: () -> JellyfinClient? = { nil }
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var run = 0
    /// Zählt die Abfragen, damit eine späte alte Antwort keine neuere überschreibt.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var answered = 0

    var hasSeerr: Bool { seerr != nil }
    var hasRadarr: Bool { radarr != nil }
    var isConnected: Bool { hasSeerr || hasRadarr }

    init() {
        saved = Keychain.load(Self.key) ?? Connection()
        open()
    }

    private func open() {
        seerr = saved.seerr.flatMap { saved.seerrKey == nil && saved.seerrCookie == nil ? nil : SeerrClient(address: $0, key: saved.seerrKey, cookie: saved.seerrCookie) }
        radarr = saved.radarr.flatMap { address in saved.radarrKey.map { RadarrClient(address: address, key: $0) } }
    }

    private func save(_ connection: Connection) {
        saved = connection
        if connection == Connection() { Keychain.delete(Self.key) } else { Keychain.save(connection, Self.key) }
    }

    private func restart(_ connection: Connection) {
        run += 1
        save(connection)
        open()
        (rows, requests, queue, changed, failure, isLoading, loadedAt) = ([], [], [], [:], nil, false, .distantPast)
    }

    // MARK: - Verbinden

    /// - Parameter key: nil: Die App meldet sich mit dem Jellyfin-Konto an, das hier schon angemeldet ist.
    func connectSeerr(_ address: String, key: String?) async throws {
        var found = try await SeerrClient.find(address, key: key)
        if key == nil {
            guard let client = client() else { throw WishError("Melde dich erst bei Jellyfin an.") }
            let (code, secret) = try await found.startQuickConnect()
            do { try await client.approveQuickConnect(code) } catch {
                throw WishError("Dein Jellyfin erlaubt kein Quick Connect, oder Seerr gehört zu einem anderen Jellyfin. Nimm den API-Schlüssel.")
            }
            found = try await found.finishQuickConnect(secret)
        }
        let account: String
        do { account = try await found.account() } catch let error as WishError where error.needsLogin {
            throw WishError(key == nil ? "Die Anmeldung bei Seerr hat nicht geklappt." : "Der Schlüssel stimmt nicht. Du findest ihn in Seerr unter Einstellungen, Allgemein.")
        }
        var connection = saved
        (connection.seerr, connection.seerrKey, connection.seerrCookie, connection.account) = (found.address, key, found.cookie, account)
        restart(connection)
    }

    func connectRadarr(_ address: String, key: String) async throws {
        let found = try await RadarrClient.find(address, key: key)
        try await found.version()
        guard let profile = try await found.profiles().first, let folder = try await found.folders().first else {
            throw WishError("In Radarr fehlt noch ein Ordner oder ein Qualitätsprofil. Richte es dort erst fertig ein.")
        }
        var connection = saved
        (connection.radarr, connection.radarrKey, connection.profile, connection.folder) = (found.address, found.key, profile.id, folder.path)
        restart(connection)
    }

    func disconnectSeerr() {
        var connection = saved
        (connection.seerr, connection.seerrKey, connection.seerrCookie, connection.account) = (nil, nil, nil, nil)
        restart(connection)
    }

    func disconnectRadarr() {
        var connection = saved
        (connection.radarr, connection.radarrKey, connection.profile, connection.folder) = (nil, nil, nil, nil)
        restart(connection)
    }

    /// Beim Abmelden von Jellyfin. Die Wünsche gehören zu dieser Person.
    func forget() { restart(Connection()) }

    func radarrChoices() async throws -> (profiles: [RadarrChoice], folders: [RadarrFolder]) {
        guard let radarr else { return ([], []) }
        return (try await radarr.profiles(), try await radarr.folders())
    }

    func setRadarr(profile: Int? = nil, folder: String? = nil) {
        var connection = saved
        connection.profile = profile ?? connection.profile
        connection.folder = folder ?? connection.folder
        save(connection)
    }

    // MARK: - Laden

    /// Lädt alle Reihen. Nach fünf Minuten oder auf Wunsch neu.
    func load(isForced: Bool = false) async {
        guard isConnected, !isLoading, isForced || -loadedAt.timeIntervalSinceNow > 300 else { return }
        let current = run
        isLoading = true
        failure = nil
        async let states: Void = loadStates(current)
        var found: [WishRow] = [], problem: String?
        if let seerr {
            async let trending = Self.row("angesagt", "Gerade angesagt") { try await seerr.trending(page: $0) }
            async let movies = Self.row("filme", "Beliebte Filme") { try await seerr.movies(page: $0) }
            async let shows = Self.row("serien", "Beliebte Serien") { try await seerr.shows(page: $0) }
            async let upcoming = Self.row("bald", "Bald im Kino") { try await seerr.upcoming(page: $0) }
            for answer in await [trending, movies, shows, upcoming] {
                switch answer {
                case .success(let row): if !row.items.isEmpty { found.append(row) }
                case .failure(let error): problem = error.message
                }
            }
        }
        await states
        guard current == run else { return }
        isLoading = false
        // Wer die Seite vorher verlässt, bricht das Laden ab. Halbe Listen sollen dann nicht als fertig gelten.
        guard !Task.isCancelled else { return }
        rows = found
        if found.isEmpty { failure = problem ?? failure }
        guard failure == nil else { return }
        loadedAt = .now
        // Die Listen sind frisch vom Server, eigene Notizen wären jetzt älter.
        changed = [:]
    }

    private nonisolated static func row(_ id: String, _ title: String, _ load: @escaping @Sendable (Int) async throws -> WishPage) async -> Result<WishRow, WishError> {
        do { return .success(WishRow(id: id, title: title, items: try await load(1).items, more: load)) } catch {
            return .failure(error as? WishError ?? WishError(error.localizedDescription))
        }
    }

    /// Nur was sich dauernd ändert: Wünsche und laufende Downloads.
    func refresh() async {
        guard isConnected, !isLoading else { return }
        await loadStates(run)
    }

    private func loadStates(_ current: Int) async {
        let known = Dictionary(requests.map { ($0.id, $0) }) { first, _ in first }
        asked += 1
        let order = asked, radarr = radarr, seerr = seerr
        async let loading = Self.caught { try await radarr?.queue() }
        async let wished = Self.caught { try await seerr?.requests(known: known) }
        let (now, found) = await (loading, wished)
        guard current == run, order >= answered, !Task.isCancelled else { return }
        answered = order
        if let items = now.0 ?? nil { queue = items }
        if let items = found.0 ?? nil {
            requests = items
            // Was die Liste jetzt selbst weiß, braucht keine eigene Notiz mehr.
            for item in items { changed[item.id] = nil }
        }
        failure = found.1 ?? now.1
    }

    private nonisolated static func caught<Value: Sendable>(_ action: @Sendable () async throws -> Value) async -> (Value?, String?) {
        do { return (try await action(), nil) } catch { return (nil, error is CancellationError ? nil : error.localizedDescription) }
    }

    func search(_ term: String, page: Int) async throws -> WishPage {
        if let seerr { return try await seerr.search(term, page: page) }
        guard page == 1, let radarr else { return WishPage(items: [], hasMore: false) }
        return WishPage(items: try await radarr.search(term), hasMore: false)
    }

    func details(_ item: WishItem) async throws -> WishItem {
        var shown = item
        if let seerr { shown = try await seerr.details(item) } else if let radarr, item.isMovie { shown = try await radarr.movie(item.tmdbId) ?? item }
        // Radarr weiß weniger als die Liste, aus der man kam.
        shown.overview = shown.overview ?? item.overview
        shown.poster = shown.poster ?? item.poster
        shown.backdrop = shown.backdrop ?? item.backdrop
        shown.requestId = shown.requestId ?? item.requestId
        return shown
    }

    /// Der Titel mit dem neuesten Stand, egal aus welcher Liste er kam.
    func latest(_ item: WishItem) -> WishItem {
        var shown = item
        if let loading = queue.first(where: { $0.id == item.id }) {
            (shown.state, shown.progress, shown.minutesLeft) = (loading.state, loading.progress, loading.minutesLeft)
        } else if let own = changed[item.id] {
            (shown.state, shown.requestId, shown.progress, shown.minutesLeft) = (own.state, own.requestId, nil, nil)
        } else if let request = requests.first(where: { $0.id == item.id }) {
            (shown.state, shown.progress, shown.minutesLeft, shown.requestId) = (request.state, request.progress, request.minutesLeft, request.requestId)
        }
        return shown
    }

    // MARK: - Wünschen

    func wish(_ item: WishItem, seasons: [Int]? = nil) async throws {
        if let seerr { note(item, try await seerr.request(item, seasons: seasons)) } else { try await addToRadarr(item) }
        await refresh()
    }

    /// Am Wunsch vorbei gleich zu Radarr.
    func addToRadarr(_ item: WishItem) async throws {
        guard item.isMovie else { throw WishError("Radarr kennt nur Filme. Für Serien brauchst du Seerr.") }
        guard let radarr, let profile = saved.profile, let folder = saved.folder else { throw WishError("Verbinde zuerst Seerr oder Radarr.") }
        try await radarr.add(item.tmdbId, profile: profile, folder: folder)
        note(item, .searching)
    }

    func withdraw(_ item: WishItem) async throws {
        guard let seerr, let id = item.requestId else { return }
        try await seerr.withdraw(id)
        requests.removeAll { $0.id == item.id }
        note(item, .none)
        await refresh()
    }

    private func note(_ item: WishItem, _ state: WishState) {
        var item = item
        (item.state, item.requestId, item.progress, item.minutesLeft) = (state, nil, nil, nil)
        changed[item.id] = item
    }
}

#if DEBUG
extension WishCenter {
    func showDemo(queue: [WishItem], requests: [WishItem], row: WishRow) {
        (self.queue, self.requests, rows, loadedAt) = (queue, requests, [row], .distantFuture)
        seerr = SeerrClient(address: URL(string: "https://demo.invalid")!, key: "demo")
        radarr = RadarrClient(address: URL(string: "https://demo.invalid")!, key: "demo")
    }
}
#endif

extension WishState {
    func title(progress: Double? = nil) -> String? {
        switch self {
        case .none: nil
        case .pending: "Wartet auf Freigabe"
        case .declined: "Abgelehnt"
        case .failed: "Fehlgeschlagen"
        case .searching: "Wird gesucht"
        case .loading: progress.map { "Lädt · \(Int($0 * 100)) %" } ?? "Lädt"
        case .partly: "Teilweise da"
        case .available: "Ist da"
        }
    }
}

extension WishItem {
    var stateTitle: String? { state.title(progress: progress) }

    var timeLeft: String? {
        guard state == .loading, let minutesLeft else { return nil }
        switch minutesLeft {
        case ...0: return "gleich fertig"
        case ..<60: return "noch etwa \(minutesLeft) Min."
        case ..<1440: return "noch etwa \(minutesLeft / 60) Std. \(minutesLeft % 60) Min."
        default: return "noch länger als einen Tag"
        }
    }

    var stars: String? { rating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) } }
}
