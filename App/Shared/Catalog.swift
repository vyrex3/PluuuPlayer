import Foundation
import JellyfinKit
import Observation

/// Eine Reihe aus dem Katalog mit ihren ersten Titeln.
struct CatalogShelf: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let items: [CatalogItem]
}

/// Sucht gerade eine Quelle. Höchstens eine zugleich.
@MainActor
@Observable
final class CatalogSearch: Identifiable {
    let item: CatalogItem
    let target: CatalogTarget
    fileprivate(set) var text = "Einen Moment …"
    fileprivate(set) var failure: String?
    fileprivate(set) var isOver = false
    @ObservationIgnored fileprivate var task: Task<Void, Never>?

    init(item: CatalogItem, target: CatalogTarget) { (self.item, self.target) = (item, target) }

    func cancel() { if !isOver { task?.cancel() } }
    /// Endet, sobald gefunden, gescheitert oder abgebrochen.
    func finished() async { await task?.value }
}

/// „Erweiterte Suche & Entdecken“. Ist der Schalter aus, fragt hier niemand irgendetwas.
@MainActor
@Observable
final class CatalogCenter {
    struct Choice: Codable, Equatable {
        var isOn = false
        var address: String?
    }

    struct Saved: Codable { var accounts: [String: Choice] = [:] }

    private static let key = "entdecken"

    private(set) var shelves: [CatalogShelf] = []
    private(set) var failure: String?
    /// nil: noch nicht gefragt.
    private(set) var isReachable: Bool?
    private(set) var current: CatalogSearch?
    private var choice = Choice()

    @ObservationIgnored var client: () -> JellyfinClient? = { nil }
    @ObservationIgnored var connect: (JellyfinClient, String?) throws -> CatalogClient = { try CatalogClient(client: $0, address: $1) }
    /// Gefunden: Titel in Jellyfin und ob die Quelle schon geprüft ist.
    @ObservationIgnored var found: (JellyfinItem, Bool) -> Void = { _, _ in }
    @ObservationIgnored private var known: CatalogClient?
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Steigt beim Ausschalten und bei jedem Wechsel des Kontos. Was dann noch unterwegs ist, gilt nicht mehr.
    @ObservationIgnored private var life = 0
    /// Welche Folge hinter einer Kennung in Jellyfin steckt, für die nächste Folge.
    @ObservationIgnored private var played: [String: (item: CatalogItem, season: Int, episode: Int)] = [:]

    // MARK: - Schalter. Gilt für diesen Benutzer auf diesem Server.

    var isOn: Bool { choice.isOn }
    var address: String? { choice.address }

    private var account: String? {
        guard let client = client(), let user = client.credentials?.userId else { return nil }
        return "\(client.baseURL.absoluteString)|\(user)"
    }

    func set(_ isOn: Bool) {
        var wanted = choice
        wanted.isOn = isOn
        save(wanted)
    }

    /// Leer: die übliche Adresse neben Jellyfin.
    func setAddress(_ address: String) {
        var wanted = choice
        let text = address.trimmingCharacters(in: .whitespaces)
        wanted.address = text.isEmpty ? nil : text
        save(wanted)
    }

    private func save(_ wanted: Choice) {
        guard let account, wanted != choice else { return }
        var saved = Preferences.load(Self.key, default: Saved())
        saved.accounts[account] = wanted
        Preferences.save(saved, Self.key)
        restart()
        if isOn { Task { await load() } }
    }

    /// Vergisst alles Geladene, beendet, was noch läuft, und liest die Einstellung des Kontos. Ein Film im Player bleibt davon unberührt.
    func restart() {
        life += 1
        current?.cancel()
        loading?.cancel()
        (known, shelves, failure, isReachable, current, loading, loadedAt, played) = (nil, [], nil, nil, nil, nil, .distantPast, [:])
        choice = account.flatMap { Preferences.load(Self.key, default: Saved()).accounts[$0] } ?? Choice()
    }

    private func connection() throws -> CatalogClient {
        guard isOn else { throw CancellationError() }
        if let known { return known }
        guard let client = client() else { throw CatalogError("login") }
        let made = try connect(client, address)
        known = made
        return made
    }

    // MARK: - Katalog

    /// Alle Reihen für die Startseite. Nach einer halben Stunde neu.
    func load(isForced: Bool = false) async {
        if let loading { return await loading.value }
        guard isOn, isForced || Date.now.timeIntervalSince(loadedAt) > 1800, let client = client() else { return }
        let life = life, key = client.cacheKey("katalog")
        // Die Meldung von vorhin sähe sonst aus wie die neue Antwort.
        if isForced { (failure, isReachable) = (nil, nil) }
        let task = Task {
            if shelves.isEmpty, let saved: [CatalogShelf] = await DiskCache.load(key), life == self.life, shelves.isEmpty { shelves = saved }
            var problem: String?, fresh: [CatalogShelf] = []
            do {
                let catalog = try connection()
                try await catalog.check()
                guard life == self.life else { return }
                isReachable = true
                let rows = try await catalog.rows()
                fresh = await withTaskGroup(of: (Int, CatalogShelf?).self) { group in
                    for (index, row) in rows.enumerated() {
                        group.addTask { (index, (try? await catalog.row(row.id)).map { CatalogShelf(id: row.id, title: row.title, items: $0.items) }) }
                    }
                    var all: [Int: CatalogShelf] = [:]
                    for await (index, shelf) in group { if let shelf, !shelf.items.isEmpty { all[index] = shelf } }
                    return all.sorted { $0.key < $1.key }.map(\.value)
                }
            } catch is CancellationError {
                return
            } catch { problem = error.localizedDescription }
            // Inzwischen ausgeschaltet oder ein anderes Konto.
            guard life == self.life else { return }
            (failure, isReachable) = (problem, problem == nil)
            guard !fresh.isEmpty else { return }
            (shelves, loadedAt) = (fresh, .now)
            DiskCache.save(fresh, key)
        }
        loading = task
        await task.value
        if life == self.life { loading = nil }
    }

    func row(_ id: String, page: Int) async throws -> CatalogPage { try await connection().row(id, page: page) }
    func search(_ term: String, page: Int = 1) async throws -> CatalogPage { try await connection().search(term, page: page) }
    func details(_ item: CatalogItem) async throws -> CatalogItem { try await connection().details(item) }
    func episodes(of item: CatalogItem, season: Int) async throws -> [CatalogEpisode] { try await connection().episodes(of: item.tmdbId, season: season) }

    // MARK: - Abspielen

    /// Die Folge nach dieser, falls sie über den Katalog lief und Jellyfin selbst keine weitere kennt.
    func episode(after itemId: String?) async -> (item: CatalogItem, next: CatalogEpisode)? {
        guard isOn, let itemId, let last = played[itemId] else { return nil }
        let today = CatalogEpisode.today()
        for season in [last.season, last.season + 1] {
            guard let all = try? await episodes(of: last.item, season: season) else { return nil }
            if let next = all.first(where: { (season > last.season || $0.episode > last.episode) && !$0.isUpcoming(today: today) }) { return (last.item, next) }
        }
        return nil
    }

    /// Sucht eine Quelle und meldet sie mit `found`. Ein zweiter Druck auf dasselbe tut nichts.
    func play(_ item: CatalogItem, season: Int? = nil, episode: Int? = nil) {
        guard isOn, let server = client() else { return }
        let target = CatalogTarget(item, season: season, episode: episode)
        if let current, !current.isOver {
            if current.target == target { return }
            current.cancel()
        }
        let search = CatalogSearch(item: item, target: target), life = life
        current = search
        search.task = Task {
            do {
                let catalog = try connection()
                var answer = try await catalog.resolve(target), misses = 0
                while !["ready", "failed"].contains(answer.status) {
                    guard let id = answer.requestId else { throw CatalogError("error") }
                    search.text = answer.text
                    do {
                        try await Task.sleep(for: .seconds(min(max(answer.retryAfter ?? 5, 1), 60)))
                        do {
                            answer = try await catalog.status(id)
                            misses = 0
                        } catch let error as CatalogError where ["offline", "upstream"].contains(error.code) && misses < 4 {
                            // Ein kurzer Aussetzer im Netz beendet die Suche auf dem Server nicht.
                            misses += 1
                        }
                    } catch {
                        // Auf dem Server soll danach niemand weitersuchen. Der eigene Auftrag ist schon abgebrochen, deshalb ein neuer.
                        Task { try? await catalog.cancel(id) }
                        throw error
                    }
                }
                guard answer.status == "ready", let id = answer.itemId else { throw CatalogError(answer.code ?? "error", retryAfter: answer.retryAfter) }
                search.text = answer.text
                let playable = try await server.item(id)
                try Task.checkCancellation()
                guard life == self.life else { throw CancellationError() }
                if let season, let episode { played[playable.id] = (item, season, episode) }
                search.isOver = true
                found(playable, answer.isChecked == true)
            } catch {
                if !(error is CancellationError), !Task.isCancelled { search.failure = error.localizedDescription }
                search.isOver = true
            }
        }
    }
}
