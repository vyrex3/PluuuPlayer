import Foundation
import JellyfinKit
import Observation
import TrackerKit

/// Verwaltet die verbundenen Dienste und meldet ihnen, was gerade läuft.
@MainActor
@Observable
final class TrackerCenter {
    struct Account: Codable {
        var token: TrackerToken?
        var isEnabled = true
        /// Ob die App dort weitermacht, wo der Dienst aufgehört hat. Fehlt in älteren Anmeldungen.
        var resumes: Bool?
    }

    private static let storageKey = "trackers"

    private(set) var accounts: [TrackerService: Account]
    /// Letztes Ergebnis je Dienst, zur Anzeige in den Einstellungen.
    private(set) var messages: [TrackerService: String] = [:]

    private var current: (id: String, item: Task<TrackedItem?, Never>)?
    /// Meldungen laufen nacheinander, damit „Stopp" nie „Start" überholt.
    private var queue: Task<Void, Never>?

    /// Wird nach jedem An- und Abmelden gerufen.
    @ObservationIgnored var onSession: (TrackerService) -> Void = { _ in }
    /// Laufende Erneuerungen. Trakt nimmt ein Erneuerungstoken nur einmal an, zwei zugleich würden den Benutzer abmelden.
    @ObservationIgnored private var renewals: [TrackerService: Task<TrackerToken, any Error>] = [:]

    init() {
        accounts = Keychain.load(Self.storageKey) ?? [:]
    }

    func account(_ service: TrackerService) -> Account { accounts[service] ?? Account() }

    func isConnected(_ service: TrackerService) -> Bool { account(service).token != nil }

    func setEnabled(_ isEnabled: Bool, for service: TrackerService) {
        update(service) { $0.isEnabled = isEnabled }
    }

    func setResumes(_ resumes: Bool, for service: TrackerService) {
        update(service) { $0.resumes = resumes }
    }

    /// Wartet, bis die letzte Meldung bei den Diensten ist, aber nicht ewig.
    func settle() async {
        if let queue { await wait(for: queue, seconds: 5) }
    }

    func connect(_ service: TrackerService, with token: TrackerToken) {
        update(service) {
            $0.token = token
            $0.isEnabled = true
        }
        messages[service] = nil
        onSession(service)
    }

    /// Der QR-Code, den der Fernseher gerade zeigt.
    @ObservationIgnored var handover: Handover?

    /// Das Handy hat die Anmeldung geschickt.
    /// - Returns: false, wenn sie nicht zu dem Code gehört, der gerade zu sehen ist.
    @discardableResult
    func receive(_ message: String) -> Bool {
        guard let handover, let token = handover.open(message) else { return false }
        self.handover = nil
        connect(handover.service, with: token)
        return true
    }

    func disconnect(_ service: TrackerService) {
        update(service) { $0.token = nil }
        messages[service] = nil
        onSession(service)
    }

    /// Der Dienst nimmt das Token nicht mehr an.
    func expire(_ service: TrackerService) {
        guard isConnected(service) else { return }
        disconnect(service)
        messages[service] = TrackerError.signedOut.localizedDescription
    }

    /// Gültiges Token, falls nötig erneuert. nil ohne Anmeldung.
    func token(for service: TrackerService) async throws -> TrackerToken? {
        guard let token = account(service).token, token.needsRefresh(), token.refreshToken != nil else { return account(service).token }
        let renewal = renewals[service] ?? Task {
            defer { renewals[service] = nil }
            let fresh = try await client(for: service).refresh(token)
            // Wer sich inzwischen abgemeldet hat, bleibt abgemeldet.
            if account(service).token == token { update(service) { $0.token = fresh } }
            return fresh
        }
        renewals[service] = renewal
        do { return try await renewal.value } catch {
            if error as? TrackerError == .signedOut { expire(service) }
            throw error
        }
    }

    func client(for service: TrackerService) -> TrackerClient {
        TrackerClient(service: service, clientID: Self.clientID(service) ?? "", appVersion: Self.appVersion)
    }

    private func update(_ service: TrackerService, _ change: (inout Account) -> Void) {
        var account = account(service)
        change(&account)
        accounts[service] = account
        Keychain.save(accounts, Self.storageKey)
    }

    /// Zweite Kennung bei AniList, deren Anmeldung mit einem Text zum Kopieren endet. Damit geht es am Fernseher ohne App auf dem Handy. Leer: noch nicht eingerichtet.
    static var aniListPageID: String? { (Bundle.main.infoDictionary?["AniListPageID"] as? String).flatMap { $0.isEmpty ? nil : $0 } }

    static var aniListPage: URL? { aniListPageID.flatMap { URL(string: "https://anilist.co/api/v2/oauth/authorize?client_id=\($0)&response_type=token") } }

    /// Kennung, unter der Pluuu Player beim Dienst registriert ist. Kommt beim Bauen aus den Repository-Variablen.
    /// Die von MyAnimeList darf nicht öffentlich stehen, `Scripts/ipa-packen.py` setzt sie erst beim Packen ein. Fehlt sie, ist der Dienst in dieser Fassung nicht verfügbar.
    static func clientID(_ service: TrackerService) -> String? {
        let ids = Bundle.main.infoDictionary?["TrackerClientIDs"] as? [String: String]
        return ids?[service.rawValue].flatMap { $0.isEmpty ? nil : $0 }
    }

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Führt etwas mit einem Titel bei allen Diensten aus, bei denen man angemeldet ist, zum Beispiel bewerten.
    /// - Returns: Wo es geklappt hat, sonst der Grund.
    func everywhere(
        _ item: JellyfinItem, only: TrackerService? = nil, _ action: (TrackerClient, DiscoverItem, TrackerToken) async throws -> Void
    ) async -> (done: [TrackerService], problem: String?) {
        var done: [TrackerService] = [], problem: String?
        for service in DiscoverRow.services where isConnected(service) && (only == nil || only == service) {
            do {
                if let entry = item.asDiscoverItem(for: service), let token = try await token(for: service) {
                    try await action(client(for: service), entry, token)
                    done.append(service)
                } else {
                    problem = "\(service.title) erkennt diesen Titel nicht."
                }
            } catch {
                problem = error.localizedDescription
            }
        }
        return (done, problem)
    }

    // MARK: - Melden

    func report(_ event: TrackingEvent, item: JellyfinItem, progress: Double, client: JellyfinClient) {
        let active = TrackerService.allCases.filter { account($0).isEnabled && isConnected($0) }
        guard !active.isEmpty else { return }
        if current?.id != item.id {
            current = (item.id, Task { await Self.trackedItem(for: item, client: client) })
        }
        guard let details = current?.item else { return }
        queue = Task { [previous = queue] in
            await previous?.value
            guard let tracked = await details.value else { return }
            for service in active { await send(event, tracked, progress: progress, to: service) }
        }
    }

    private func send(_ event: TrackingEvent, _ item: TrackedItem, progress: Double, to service: TrackerService) async {
        let client = client(for: service)
        do {
            guard let token = try await token(for: service) else { return }
            if service.tracksOnlyAnime {
                // Diese Dienste kennen keinen laufenden Film, nur gesehene Folgen.
                guard item.isAnime, event == .stop, progress >= 80 else { return }
                let isNew = try await client.markWatched(item, token: token)
                messages[service] = isNew ? "\(name(item)) eingetragen" : "\(name(item)) nicht geändert"
            } else {
                try await client.scrobble(event, item, progress: progress, token: token)
                messages[service] = switch event {
                case .start: "Läuft gerade: \(name(item))"
                case .pause: "Pausiert: \(name(item))"
                case .stop: progress >= 80 ? "\(name(item)) als gesehen eingetragen" : "\(name(item)) gemerkt bei \(Int(progress)) %"
                }
            }
        } catch {
            if error as? TrackerError == .signedOut { expire(service) }
            messages[service] = error.localizedDescription
        }
    }

    private func name(_ item: TrackedItem) -> String {
        item.episode.map { "\(item.title) S\($0.season) E\($0.number)" } ?? item.title
    }

    /// Holt die Kennungen des Titels. Bei Folgen zählen die der Serie.
    private static func trackedItem(for item: JellyfinItem, client: JellyfinClient) async -> TrackedItem? {
        guard let loaded = try? await client.item(item.id) else { return nil }
        let details = await client.recognized(loaded)
        guard details.kind == .episode else {
            return TrackedItem(
                title: details.title, year: details.productionYear, ids: ids(details), episode: nil,
                isAnime: details.isAnime
            )
        }
        guard let seriesId = details.seriesId, let series = try? await client.item(seriesId),
              let season = details.parentIndexNumber, let number = details.indexNumber else { return nil }
        let isAnime = await client.recognized(series).isAnime
        return TrackedItem(
            title: series.title, year: series.productionYear, ids: ids(series),
            episode: .init(season: season, number: number, ids: ids(details)), isAnime: isAnime
        )
    }

    private static func ids(_ item: JellyfinItem) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in item.providerIds ?? [:] { result[name.lowercased()] = value }
        return result
    }

}

/// Wartet, bis eine Aufgabe fertig ist, aber höchstens so lange. Die Aufgabe selbst läuft danach weiter.
@MainActor
func wait(for task: Task<Void, Never>, seconds: Double) async {
    let limit = Task<Void, Never> { try? await Task.sleep(for: .seconds(seconds)) }
    let waiting = Task<Void, Never> {
        await task.value
        limit.cancel()
    }
    await limit.value
    waiting.cancel()
}
