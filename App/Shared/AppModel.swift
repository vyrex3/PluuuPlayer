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
    enum Purpose { case play, download }

    let id = UUID()
    var purpose = Purpose.play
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
    @ObservationIgnored private var liveModel: LiveModel?
    /// Startet erst, wenn das Auswahlfenster ganz zu ist. Zwei Fenster zugleich kann iOS nicht wechseln.
    private var chosenRequest: PlayRequest?
    private var isPreparing = false

    let clientInfo: ClientInfo
    let settings = PlayerSettings()
    let design = DesignStore()
    let searches = SearchHistory()
    let titles = TitleIndex()
    let trackers = TrackerCenter()
    @ObservationIgnored private(set) lazy var discover = DiscoverCenter(trackers: trackers, titles: titles)
    @ObservationIgnored private(set) lazy var resume = ResumeCenter(trackers: trackers, discover: discover)
    let songs = SongCenter()
    /// nil nur, wenn die Player-Engine auf diesem Gerät nicht startet.
    let playback: PlaybackController?
    #if os(iOS)
    let downloads = DownloadCenter.shared
    #endif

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
        #if os(iOS)
        playback?.offline = downloads
        downloads.client = { [weak self] in self?.client }
        downloads.settings = { [settings] in settings.values }
        #endif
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
        if let liveModel { return liveModel }
        let model = LiveModel(client: client)
        liveModel = model
        return model
    }

    /// Was auf einem Sender gerade läuft, auch wenn er schon seit Stunden an ist.
    func program(on channel: JellyfinItem, at now: Date = .now) -> LiveProgram? {
        if let known = liveModel?.current(on: channel.id, at: now) { return known }
        guard let program = channel.currentProgram, program.end.map({ $0 > now }) ?? true else { return nil }
        return program
    }

    func nextProgram(on channel: JellyfinItem, after now: Date = .now) -> LiveProgram? { liveModel?.next(on: channel.id, after: now) }

    /// Holt das Programm für den Sender, der im Player läuft.
    func needProgram(on channel: JellyfinItem) {
        guard let client, channel.kind == .channel else { return }
        live(for: client).need([channel.id], from: .now, to: .now.addingTimeInterval(10800))
    }

    /// Öffnet eine Kategorie: auf dem iPhone in der Mediathek, auf großen Bildschirmen als eigenen Bereich.
    func open(_ category: Category) {
        hubCategory = category
        area = hasCategoryTabs ? .category(category) : .libraries
    }

    var hasCategoryTabs = false

    private func forgetLibrary() {
        categories = [:]
        liveModel = nil
        titles.close()
        resume.forget()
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
        let item = resume.apply(to: item)
        // Sender haben nur eine Quelle, und Geladenes braucht keine.
        var asks = settings.values.sourceChoice != .never && item.kind != .channel
        #if os(iOS)
        if downloads.isFinished(item.id) { asks = false }
        #endif
        guard asks else {
            playRequest = PlayRequest(item: item, fromBeginning: fromBeginning)
            return
        }
        findVersions(of: item, purpose: .play, always: settings.values.sourceChoice == .always, fromBeginning: fromBeginning)
    }

    #if os(iOS)
    func download(_ item: JellyfinItem) {
        guard settings.values.downloadQuality == .ask else { return downloads.add(item) }
        findVersions(of: item, purpose: .download, always: false)
    }
    #endif

    /// Holt die Fassungen und fragt nur nach, wenn es etwas zu wählen gibt.
    private func findVersions(
        of item: JellyfinItem, purpose: SourceRequest.Purpose, always: Bool, fromBeginning: Bool = false
    ) {
        guard let client, !isPreparing else { return }
        isPreparing = true
        let versions = Task { try await client.playbackPlan(itemId: item.id).versions }
        let answer = Answer()
        Task { answer.versions = try? await versions.value }
        Task {
            // Antwortet der Server sofort und gibt es nur eine Fassung, startet der Film ohne Umweg.
            for _ in 0 ..< 12 where answer.versions == nil { try? await Task.sleep(for: .milliseconds(50)) }
            isPreparing = false
            let request = SourceRequest(purpose: purpose, item: item, fromBeginning: fromBeginning, versions: versions)
            guard let found = answer.versions, found.count < 2, !always else {
                sourceRequest = request
                return
            }
            #if os(iOS)
            if purpose == .download { return downloads.add(item, version: found.first) }
            #endif
            playRequest = PlayRequest(item: item, fromBeginning: fromBeginning)
        }
    }

    func choose(_ version: JellyfinMediaSource?, for request: SourceRequest) {
        #if os(iOS)
        if request.purpose == .download {
            downloads.add(request.item, version: version)
            sourceRequest = nil
            return
        }
        #endif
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
