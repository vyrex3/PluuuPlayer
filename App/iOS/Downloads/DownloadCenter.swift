import JellyfinKit
import Observation
import UIKit

/// Ein geladener oder gerade ladender Titel.
struct Download: Codable, Identifiable {
    enum State: String, Codable { case waiting, loading, paused, failed, finished }

    struct Subtitle: Codable {
        let file: String
        let title: String?
        let language: String?
        let format: String?
        let isForced: Bool
        let isHearingImpaired: Bool
    }

    var item: JellyfinItem
    var sourceID: String?
    var sourceName: String?
    var state = State.waiting
    var message: String?
    var file: String?
    var subtitles: [Subtitle] = []
    var received: Int64 = 0
    var expected: Int64 = 0
    /// Was der Server noch nicht kennt, getrennt nach Konto.
    var marks: [String: OfflineMark]?
    /// Aus Fassungen vor 0.11, ohne Angabe, welchem Konto es gehört. Hilft nur noch hier beim Weiterschauen und wird nicht gesendet.
    var position: Double?
    var isWatched: Bool?
    var addedAt = Date.now
    /// Konto, das ihn geladen hat, siehe `Account`.
    var owner: String?
    /// Name des Ordners. Fehlt bei Downloads aus Fassungen bis 0.16, dort ist es die Kennung des Titels.
    var place: String?

    var id: String { item.id }
    /// Eindeutig, auch wenn zwei Konten denselben Titel laden.
    var key: String { place ?? item.id }
    var progress: Double { expected > 0 ? min(Double(received) / Double(expected), 1) : 0 }
    var isActive: Bool { state == .waiting || state == .loading }
}

private enum DownloadError: LocalizedError {
    case forbidden, onlyStream, noSpace(Int64), rejected

    var errorDescription: String? {
        switch self {
        case .forbidden: "Dein Server erlaubt diesem Benutzer keine Downloads."
        case .onlyStream: "Diese Quelle gibt es nur als Stream. Wähle eine andere."
        case .noSpace(let size): "Zu wenig Speicher. Gebraucht werden \(size.formatted(.byteCount(style: .file)))."
        case .rejected: "Die Quelle hat keine Datei geliefert. Versuch es mit einer anderen."
        }
    }
}

/// Lädt Filme und Folgen auf das Gerät, auch wenn die App im Hintergrund ist.
/// Das System führt die Übertragungen selbst weiter und weckt die App, wenn etwas fertig ist.
@MainActor
@Observable
final class DownloadCenter: NSObject {
    static let shared = DownloadCenter()

    /// Downloads aller Konten.
    private var all: [Download] = []
    /// Was das angemeldete Konto geladen hat.
    var downloads: [Download] { all.filter { Account.owns($0.owner, client()) } }

    @ObservationIgnored var client: () -> JellyfinClient? = { nil }
    @ObservationIgnored var settings: () -> PlayerSettings.Values = { .init() }
    @ObservationIgnored var backgroundCompletion: (() -> Void)?
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    /// Weitere Wege zur selben Datei, falls der erste nicht klappt.
    @ObservationIgnored private var alternatives: [String: [StreamCandidate]] = [:]
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var lastUpdate = Date.distantPast
    @ObservationIgnored private var isAllowed: Bool?
    @ObservationIgnored private lazy var progress = OfflineProgress(
        all: { [unowned self] in all.map { .init(id: $0.id, sourceID: $0.sourceID, marks: $0.marks ?? [:]) } },
        change: { [unowned self] id, change in
            // Die Stellen sind selbst nach Konten getrennt. Haben zwei Konten denselben Titel, bleiben beide Einträge gleich.
            for key in all.filter({ $0.id == id }).map(\.key) {
                update(key) {
                    var marks = $0.marks ?? [:]
                    change(&marks)
                    ($0.marks, $0.position, $0.isWatched) = (marks.isEmpty ? nil : marks, nil, nil)
                }
            }
        },
        client: { [unowned self] in client() }
    )

    private static let root = URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    private static let index = root.appending(path: "index.json")

    private override init() {
        super.init()
        #if DEBUG
        if Demo.screen != nil {
            all = Demo.downloads
            return
        }
        #endif
        var root = Self.root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Filme gehören nicht ins iCloud-Backup, sie lassen sich jederzeit neu laden.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        if let data = try? Data(contentsOf: Self.index) {
            all = (try? JSONDecoder().decode([Download].self, from: data)) ?? []
        }

        let configuration = URLSessionConfiguration.background(withIdentifier: "\(Bundle.main.bundleIdentifier ?? "pluuu").downloads")
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.sessionSendsLaunchEvents = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        Task { await reconnect() }
    }

    /// Findet nach einem Neustart die Übertragungen wieder, die das System weitergeführt hat.
    private func reconnect() async {
        for case let task as URLSessionDownloadTask in await session.allTasks {
            guard let key = task.taskDescription, entry(key) != nil else {
                task.cancel()
                continue
            }
            tasks[key] = task
        }
        for download in all where download.state == .loading && tasks[download.key] == nil {
            update(download.key) { $0.state = .paused }
        }
        startWaiting()
    }

    /// Ein anderes Konto, oder keines mehr. Laufende Übertragungen gehen mit der Anmeldung zu Ende, mit der sie begonnen haben, wartende bleiben für ihr Konto liegen.
    func sessionChanged() {
        isAllowed = nil
        if let owner = Account.of(client()), all.contains(where: { $0.owner == nil }) {
            for index in all.indices where all[index].owner == nil { all[index].owner = owner }
            save()
        }
        startWaiting()
    }

    private func startWaiting() { for download in downloads where download.state == .waiting { enqueue(download.key) } }

    // MARK: - Abfragen

    subscript(id: String) -> Download? { downloads.first { $0.id == id } }
    private func entry(_ key: String) -> Download? { all.first { $0.key == key } }

    func isFinished(_ id: String) -> Bool { self[id]?.state == .finished }

    var activeCount: Int { downloads.count(where: \.isActive) }

    var usedBytes: Int64 { downloads.filter { $0.state == .finished }.reduce(0) { $0 + $1.received } }

    var freeBytes: Int64 {
        let values = try? Self.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    private func folder(_ key: String) -> URL { Self.root.appending(path: key, directoryHint: .isDirectory) }

    func image(_ id: String, isWide: Bool) -> URL? {
        guard let key = self[id]?.key else { return nil }
        let names = isWide ? ["wide.jpg", "poster.jpg"] : ["poster.jpg", "wide.jpg"]
        return names.map { folder(key).appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Steuern

    func add(_ item: JellyfinItem, version: JellyfinMediaSource? = nil) {
        if let known = self[item.id] {
            guard known.state == .failed || known.state == .paused else { return }
            remove(item.id)
        }
        let new = Download(item: item, sourceID: version?.id, sourceName: version.map { VersionInfo($0).title }, owner: Account.of(client()), place: UUID().uuidString)
        all.append(new)
        save()
        enqueue(new.key)
    }

    func pause(_ id: String) {
        guard let known = self[id] else { return }
        let key = known.key
        guard let task = tasks[key] else {
            // Noch in der Warteschlange, es läuft also keine Übertragung.
            if known.state == .waiting { update(key) { $0.state = .paused } }
            return
        }
        update(key) { $0.state = .paused }
        tasks[key] = nil
        let target = resumeFile(key)
        task.cancel { data in
            try? data?.write(to: target)
        }
    }

    func resume(_ id: String) {
        guard let download = self[id], download.state == .paused || download.state == .failed else { return }
        let key = download.key
        if let data = try? Data(contentsOf: resumeFile(key)) {
            try? FileManager.default.removeItem(at: resumeFile(key))
            update(key) {
                $0.state = .loading
                $0.message = nil
            }
            run(session.downloadTask(withResumeData: data), for: key)
        } else {
            update(key) {
                $0.state = .waiting
                $0.message = nil
                $0.received = 0
            }
            enqueue(key)
        }
    }

    func remove(_ id: String) {
        guard let key = self[id]?.key else { return }
        tasks[key]?.cancel()
        tasks[key] = nil
        alternatives[key] = nil
        try? FileManager.default.removeItem(at: folder(key))
        all.removeAll { $0.key == key }
        save()
    }

    // MARK: - Vorbereiten

    /// Nacheinander, denn Plugins suchen ihre Quellen erst auf Anfrage und wären sonst überfordert.
    private func enqueue(_ key: String) {
        preparing = Task { [previous = preparing] in
            await previous?.value
            await prepare(key)
        }
    }

    private func prepare(_ key: String) async {
        guard let download = entry(key), download.state == .waiting, let client = client(), Account.owns(download.owner, client) else { return }
        do {
            let isPermitted = if let isAllowed { isAllowed } else { try? await client.allowsDownloads() }
            // Inzwischen hat sich jemand anders angemeldet: Der Titel wartet weiter auf sein Konto.
            guard Account.owns(download.owner, self.client()) else { return }
            isAllowed = isPermitted
            if isPermitted == false { throw DownloadError.forbidden }

            var wanted = download.sourceID
            if wanted == nil { wanted = settings().downloadQuality.pick(from: try await client.versions(of: download.id))?.id }
            let plan = try await client.playbackPlan(itemId: download.id, mediaSourceId: wanted)
            let ways = plan.candidates.filter { $0.method != .transcode && !$0.isPlaylist }
            guard let first = ways.first else { throw DownloadError.onlyStream }
            // Ein halbes Gigabyte bleibt frei, sonst wird das Gerät träge.
            if let size = plan.source.size, size > freeBytes - 500_000_000 { throw DownloadError.noSpace(size) }
            let details = (try? await client.item(download.id)) ?? download.item

            // Während der Suche gelöscht oder angehalten?
            guard entry(key)?.state == .waiting, Account.owns(download.owner, self.client()) else { return }
            try FileManager.default.createDirectory(at: folder(key), withIntermediateDirectories: true)
            alternatives[key] = Array(ways.dropFirst())
            update(key) {
                $0.item = details
                $0.sourceID = plan.source.id
                $0.sourceName = VersionInfo(plan.source).title
                $0.expected = plan.source.size ?? 0
                $0.state = .loading
            }
            start(first, for: key)
            await saveExtras(of: plan, item: details, to: key, client: client)
        } catch {
            guard Account.owns(download.owner, self.client()) else { return }
            fail(key, error.localizedDescription)
        }
    }

    private func start(_ way: StreamCandidate, for key: String) {
        var request = URLRequest(url: way.url)
        for (name, value) in way.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.allowsCellularAccess = !settings().downloadsOnlyOnWifi
        run(session.downloadTask(with: request), for: key)
    }

    private func run(_ task: URLSessionDownloadTask, for key: String) {
        task.taskDescription = key
        tasks[key] = task
        task.resume()
    }

    /// Bilder und Untertitel, damit auch ohne Verbindung alles da ist.
    private func saveExtras(of plan: PlaybackPlan, item: JellyfinItem, to key: String, client: JellyfinClient) async {
        let folder = folder(key)
        for (name, url) in [
            ("poster.jpg", client.imageURL(for: item, shape: .poster, width: 500)),
            ("wide.jpg", client.imageURL(for: item, shape: .landscape, width: 900)),
        ] {
            guard let url, let (data, _) = try? await URLSession.shared.data(from: url), UIImage(data: data) != nil else { continue }
            try? data.write(to: folder.appending(path: name))
        }
        var saved: [Download.Subtitle] = []
        for (number, subtitle) in plan.externalSubtitles.enumerated() {
            var request = URLRequest(url: subtitle.url)
            // Das Token bekommt nur der eigene Server.
            if subtitle.url.host() == client.baseURL.host(), subtitle.url.port == client.baseURL.port {
                request.setValue(client.authorizationHeader, forHTTPHeaderField: "Authorization")
            }
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let name = "untertitel-\(number).\(subtitle.format ?? "srt")"
            guard (try? data.write(to: folder.appending(path: name))) != nil else { continue }
            saved.append(.init(
                file: name, title: subtitle.title, language: subtitle.language, format: subtitle.format,
                isForced: subtitle.isForced, isHearingImpaired: subtitle.isHearingImpaired
            ))
        }
        update(key) { $0.subtitles = saved }
    }

    // MARK: - Ergebnis

    private func finished(_ task: URLSessionDownloadTask, at location: URL) {
        guard let key = task.taskDescription, entry(key) != nil else { return }
        tasks[key] = nil
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 200
        let type = task.response?.mimeType ?? ""
        let size = (try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        // Manche Quellen antworten mit einer Fehlerseite statt mit dem Film.
        let isVideo = (200 ..< 300).contains(status) && size > 50_000
            && !["text/", "application/json", "mpegurl"].contains { type.contains($0) }
        guard isVideo else { return tryNext(key) }

        let suggested = (task.response?.suggestedFilename as NSString?)?.pathExtension.lowercased() ?? ""
        let name = "video." + ((2 ... 4).contains(suggested.count) && suggested != "bin" ? suggested : "mkv")
        do {
            try FileManager.default.createDirectory(at: folder(key), withIntermediateDirectories: true)
            let target = folder(key).appending(path: name)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            alternatives[key] = nil
            update(key) {
                $0.state = .finished
                $0.file = name
                $0.received = size
                $0.expected = size
                $0.message = nil
            }
        } catch {
            fail(key, error.localizedDescription)
        }
    }

    private func tryNext(_ key: String) {
        guard var ways = alternatives[key], !ways.isEmpty else { return fail(key, DownloadError.rejected.localizedDescription) }
        let next = ways.removeFirst()
        alternatives[key] = ways
        update(key) { $0.received = 0 }
        start(next, for: key)
    }

    private func failed(_ task: URLSessionTask, _ error: Error) {
        // Beim Anhalten und Löschen bricht die App selbst ab, dann steht der Titel nicht mehr auf „lädt".
        guard let key = task.taskDescription, entry(key)?.state == .loading, tasks[key] == nil || tasks[key] === task else { return }
        tasks[key] = nil
        if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: resumeFile(key))
            fail(key, "Die Verbindung ist abgebrochen. Tippe auf Fortsetzen.")
        } else {
            tryNext(key)
        }
    }

    private func fail(_ key: String, _ message: String) {
        update(key) {
            $0.state = .failed
            $0.message = message
        }
    }

    private func progressed(_ task: URLSessionDownloadTask, received: Int64, expected: Int64) {
        // Hundert Meldungen pro Sekunde würden die Oberfläche bremsen, zwei reichen.
        guard let key = task.taskDescription, -lastUpdate.timeIntervalSinceNow > 0.5,
              let index = all.firstIndex(where: { $0.key == key }) else { return }
        lastUpdate = .now
        all[index].received = received
        if expected > 0 { all[index].expected = expected }
    }

    // MARK: - Speichern

    private func resumeFile(_ key: String) -> URL { folder(key).appending(path: "fortsetzen.data") }

    private func update(_ key: String, _ change: (inout Download) -> Void) {
        guard let index = all.firstIndex(where: { $0.key == key }) else { return }
        change(&all[index])
        save()
    }

    private func save() {
        guard session != nil, let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: Self.index, options: .atomic)
    }
}

// MARK: - Übertragung

extension DownloadCenter: URLSessionDownloadDelegate {
    // Die Sitzung meldet sich auf der Hauptwarteschlange, siehe `init`.
    nonisolated func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated { finished(downloadTask, at: location) }
    }

    nonisolated func urlSession(
        _: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        MainActor.assumeIsolated { progressed(downloadTask, received: totalBytesWritten, expected: totalBytesExpectedToWrite) }
    }

    nonisolated func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated { failed(task, error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession _: URLSession) {
        MainActor.assumeIsolated {
            backgroundCompletion?()
            backgroundCompletion = nil
        }
    }
}

// MARK: - Abspielen ohne Verbindung

extension DownloadCenter: OfflineLibrary {
    func plan(for item: JellyfinItem) -> PlaybackPlan? {
        guard let download = self[item.id], download.state == .finished, let file = download.file else { return nil }
        let video = folder(download.key).appending(path: file)
        guard FileManager.default.fileExists(atPath: video.path) else { return nil }
        let source = download.item.mediaSources?.first { $0.id == download.sourceID }
            ?? .named(download.sourceName, id: download.sourceID)
        return PlaybackPlan(
            itemId: item.id, source: source, versions: [source],
            candidates: [StreamCandidate(method: .local, url: video)],
            externalSubtitles: download.subtitles.map {
                ExternalSubtitle(
                    url: folder(download.key).appending(path: $0.file), title: $0.title, language: $0.language, format: $0.format,
                    isForced: $0.isForced, isHearingImpaired: $0.isHearingImpaired
                )
            }
        )
    }

    func position(of item: JellyfinItem) -> Double? { progress.position(item.id) ?? self[item.id]?.position }

    func remember(_ position: Double, of duration: Double, for item: JellyfinItem, client: JellyfinClient) -> String? {
        progress.remember(position, of: duration, id: item.id, client: client)
    }

    func markSynced(_ itemId: String, client: JellyfinClient, revision: String?) { progress.markSynced(itemId, client: client, revision: revision) }

    func episode(after item: JellyfinItem) -> JellyfinItem? {
        guard let series = item.seriesId else { return nil }
        func order(_ item: JellyfinItem) -> Int { (item.parentIndexNumber ?? 0) * 10_000 + (item.indexNumber ?? 0) }
        return downloads.filter { $0.state == .finished && $0.item.seriesId == series && order($0.item) > order(item) }
            .map(\.item).min { order($0) < order($1) }
    }

    /// Meldet dem Server nach, was ohne Verbindung geschaut wurde.
    func syncPositions() async { await progress.sync() }
}

/// Das System weckt die App hierüber, wenn Downloads im Hintergrund fertig geworden sind.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication, handleEventsForBackgroundURLSession _: String, completionHandler: @escaping () -> Void
    ) {
        DownloadCenter.shared.backgroundCompletion = completionHandler
    }
}
