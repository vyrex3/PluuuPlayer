import Foundation
import JellyfinKit
import Observation
import UIKit

struct PlayRequest: Identifiable {
    let id = UUID()
    let item: JellyfinItem
    let fromBeginning: Bool
    /// Gewählte Fassung. nil überlässt die Wahl der App.
    var versionID: String?
}

/// Öffnet die Auswahl „Quelle wählen". Die Fassungen laden dabei schon.
struct SourceRequest: Identifiable {
    let id = UUID()
    let item: JellyfinItem
    let fromBeginning: Bool
    let versions: Task<[JellyfinMediaSource], Error>
}

/// Nimmt eine Antwort entgegen, auf die nur kurz gewartet wird.
@MainActor
private final class Answer {
    var versions: [JellyfinMediaSource]?
}

/// Zustand der ganzen App: Anmeldung, Einstellungen und der eine Player.
@MainActor
@Observable
final class AppModel {
    private(set) var client: JellyfinClient?
    private(set) var serverName = ""
    /// Steigt, sobald sich der Fortschritt auf dem Server geändert hat. Ansichten laden dann neu.
    private(set) var libraryVersion = 0
    var playRequest: PlayRequest?
    var sourceRequest: SourceRequest?
    /// Geöffneter Bereich und, auf dem iPhone, die Kategorie in der Mediathek. nil zeigt die Ordner des Servers.
    var area = AppArea.home
    var hubCategory: Category? = .movies
    @ObservationIgnored private var categories: [Category: CategoryModel] = [:]
    @ObservationIgnored private var live: LiveModel?
    /// Startet erst, wenn das Auswahlfenster ganz zu ist. Zwei Fenster zugleich kann iOS nicht wechseln.
    private var chosenRequest: PlayRequest?
    private var isPreparing = false

    let clientInfo: ClientInfo
    let settings = PlayerSettings()
    let design = DesignStore()
    let searches = SearchHistory()
    let trackers = TrackerCenter()
    /// nil nur, wenn die Player-Engine auf diesem Gerät nicht startet.
    let playback: PlaybackController?

    init() {
        let clientInfo = Self.makeClientInfo()
        self.clientInfo = clientInfo
        playback = try? PlaybackController()
        if let saved = SessionStore.load() {
            client = JellyfinClient(baseURL: saved.baseURL, info: clientInfo, credentials: saved.credentials)
            serverName = saved.serverName
        }
        playback?.onProgressSaved = { [weak self] in self?.libraryChanged() }
        playback?.onTracking = { [trackers] event, item, progress, client in
            trackers.report(event, item: item, progress: progress, client: client)
        }
        #if DEBUG
        if let screen = Demo.screen {
            client = screen == .login ? nil : Demo.startServer(info: clientInfo)
            serverName = "Wohnzimmer"
            area = screen.area
            hubCategory = screen.category
            if screen == .controls || screen == .menu { playback?.showDemo(Demo.movie) }
            if let style = Demo.style {
                design.theme = .standard(for: style)
                design.player.apply(nil, app: style)
            }
        }
        #endif
    }

    // MARK: - Kategorien

    func model(for category: Category, client: JellyfinClient) -> CategoryModel {
        if let known = categories[category] { return known }
        let model = CategoryModel(category: category, client: client)
        categories[category] = model
        return model
    }

    func live(for client: JellyfinClient) -> LiveModel {
        if let live { return live }
        let model = LiveModel(client: client)
        live = model
        return model
    }

    /// Öffnet eine Kategorie: auf dem iPhone in der Mediathek, auf großen Bildschirmen als eigenen Bereich.
    func open(_ category: Category) {
        hubCategory = category
        area = hasCategoryTabs ? .category(category) : .libraries
    }

    var hasCategoryTabs = false

    private func forgetLibrary() {
        categories = [:]
        live = nil
        area = .home
    }

    // MARK: - Anmeldung

    func signedIn(_ client: JellyfinClient, serverName: String) {
        guard let credentials = client.credentials else { return }
        forgetLibrary()
        SessionStore.save(SavedSession(baseURL: client.baseURL, serverName: serverName, credentials: credentials))
        self.serverName = serverName
        self.client = client
    }

    func signOut() {
        let oldClient = client
        SessionStore.delete()
        DiskCache.clear()
        forgetLibrary()
        client = nil
        serverName = ""
        Task { try? await oldClient?.signOut() }
    }

    func play(_ item: JellyfinItem, fromBeginning: Bool = false) {
        let choice = settings.values.sourceChoice
        guard let client, choice != .never else {
            playRequest = PlayRequest(item: item, fromBeginning: fromBeginning)
            return
        }
        guard !isPreparing else { return }
        isPreparing = true
        let versions = Task { try await client.playbackPlan(itemId: item.id).versions }
        let answer = Answer()
        Task { answer.versions = try? await versions.value }
        Task {
            // Antwortet der Server sofort und gibt es nur eine Fassung, startet der Film ohne Umweg.
            for _ in 0 ..< 12 where answer.versions == nil { try? await Task.sleep(for: .milliseconds(50)) }
            isPreparing = false
            if let found = answer.versions, found.count < 2, choice != .always {
                playRequest = PlayRequest(item: item, fromBeginning: fromBeginning)
            } else {
                sourceRequest = SourceRequest(item: item, fromBeginning: fromBeginning, versions: versions)
            }
        }
    }

    func choose(_ version: JellyfinMediaSource?, for request: SourceRequest) {
        chosenRequest = PlayRequest(item: request.item, fromBeginning: request.fromBeginning, versionID: version?.id)
        sourceRequest = nil
    }

    func startChosenSource() {
        playRequest = chosenRequest
        chosenRequest = nil
    }

    func libraryChanged() {
        libraryVersion += 1
    }

    private static func makeClientInfo() -> ClientInfo {
        let defaults = UserDefaults.standard
        let deviceId = defaults.string(forKey: "deviceId") ?? UUID().uuidString
        defaults.set(deviceId, forKey: "deviceId")
        return ClientInfo(
            client: "Pluuu Player",
            device: UIDevice.current.name,
            deviceId: deviceId,
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        )
    }
}
