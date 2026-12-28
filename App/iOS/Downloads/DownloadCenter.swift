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
    /// Zuletzt geschaute Stelle, solange der Server sie noch nicht kennt.
    var position: Double?
    /// Ohne Verbindung bis zum Ende geschaut, der Server weiß es noch nicht.
    var isWatched: Bool?
    var addedAt = Date.now

    var id: String { item.id }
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

    private(set) var downloads: [Download] = []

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

    private static let root = URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    private static let index = root.appending(path: "index.json")

    private override init() {
        super.init()
        #if DEBUG
        if Demo.screen != nil {
            downloads = Demo.downloads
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
            downloads = (try? JSONDecoder().decode([Download].self, from: data)) ?? []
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
            guard let id = task.taskDescription, self[id] != nil else {
                task.cancel()
                continue
            }
            tasks[id] = task
        }
        for download in downloads where download.state == .loading && tasks[download.id] == nil {
            update(download.id) { $0.state = .paused }
        }
        for download in downloads where download.state == .waiting { enqueue(download.id) }
    }

    // MARK: - Abfragen

    subscript(id: String) -> Download? { downloads.first { $0.id == id } }

    func isFinished(_ id: String) -> Bool { self[id]?.state == .finished }

    var activeCount: Int { downloads.count(where: \.isActive) }

    var usedBytes: Int64 { downloads.filter { $0.state == .finished }.reduce(0) { $0 + $1.received } }

    var freeBytes: Int64 {
        let values = try? Self.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    func folder(_ id: String) -> URL { Self.root.appending(path: id, directoryHint: .isDirectory) }

    func image(_ id: String, isWide: Bool) -> URL? {
        let names = isWide ? ["wide.jpg", "poster.jpg"] : ["poster.jpg", "wide.jpg"]
        return names.map { folder(id).appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Steuern

    func add(_ item: JellyfinItem, version: JellyfinMediaSource? = nil) {
        if let known = self[item.id] {
            guard known.state == .failed || known.state == .paused else { return }
            remove(item.id)
        }
        downloads.append(Download(item: item, sourceID: version?.id, sourceName: version.map { VersionInfo($0).title }))
        save()
        enqueue(item.id)
    }

    func pause(_ id: String) {
        guard let task = tasks[id] else {
            // Noch in der Warteschlange, es läuft also keine Übertragung.
            if self[id]?.state == .waiting { update(id) { $0.state = .paused } }
            return
        }
        update(id) { $0.state = .paused }
        tasks[id] = nil
        let target = resumeFile(id)
        task.cancel { data in
            try? data?.write(to: target)
        }
    }

    func resume(_ id: String) {
        guard let download = self[id], download.state == .paused || download.state == .failed else { return }
        if let data = try? Data(contentsOf: resumeFile(id)) {
            try? FileManager.default.removeItem(at: resumeFile(id))
            update(id) {
                $0.state = .loading
                $0.message = nil
            }
            run(session.downloadTask(withResumeData: data), for: id)
        } else {
            update(id) {
                $0.state = .waiting
                $0.message = nil
                $0.received = 0
            }
            enqueue(id)
        }
    }

    func remove(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        alternatives[id] = nil
        try? FileManager.default.removeItem(at: folder(id))
        downloads.removeAll { $0.id == id }
        save()
    }

    // MARK: - Vorbereiten

    /// Nacheinander, denn Plugins suchen ihre Quellen erst auf Anfrage und wären sonst überfordert.
    private func enqueue(_ id: String) {
        preparing = Task { [previous = preparing] in
            await previous?.value
            await prepare(id)
        }
    }

    private func prepare(_ id: String) async {
        guard let download = self[id], download.state == .waiting, let client = client() else { return }
        do {
            if isAllowed == nil { isAllowed = try? await client.allowsDownloads() }
            if isAllowed == false { throw DownloadError.forbidden }

            var plan = try await client.playbackPlan(itemId: id, mediaSourceId: download.sourceID)
            if download.sourceID == nil, let pick = settings().downloadQuality.pick(from: plan.versions), pick.id != plan.source.id {
                plan = try await client.playbackPlan(itemId: id, mediaSourceId: pick.id)
            }
            let ways = plan.candidates.filter { $0.method != .transcode && !$0.isPlaylist }
            guard let first = ways.first else { throw DownloadError.onlyStream }
            // Ein halbes Gigabyte bleibt frei, sonst wird das Gerät träge.
            if let size = plan.source.size, size > freeBytes - 500_000_000 { throw DownloadError.noSpace(size) }
            let details = (try? await client.item(id)) ?? download.item

            // Während der Suche gelöscht oder angehalten?
            guard self[id]?.state == .waiting else { return }
            try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
            alternatives[id] = Array(ways.dropFirst())
            update(id) {
                $0.item = details
                $0.sourceID = plan.source.id
                $0.sourceName = VersionInfo(plan.source).title
                $0.expected = plan.source.size ?? 0
                $0.state = .loading
            }
            start(first, for: id)
            await saveExtras(of: plan, item: details, client: client)
        } catch {
            fail(id, error.localizedDescription)
        }
    }

    private func start(_ way: StreamCandidate, for id: String) {
        var request = URLRequest(url: way.url)
        for (name, value) in way.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.allowsCellularAccess = !settings().downloadsOnlyOnWifi
        run(session.downloadTask(with: request), for: id)
    }

    private func run(_ task: URLSessionDownloadTask, for id: String) {
        task.taskDescription = id
        tasks[id] = task
        task.resume()
    }

    /// Bilder und Untertitel, damit auch ohne Verbindung alles da ist.
    private func saveExtras(of plan: PlaybackPlan, item: JellyfinItem, client: JellyfinClient) async {
        let folder = folder(item.id)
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
        update(item.id) { $0.subtitles = saved }
    }

    // MARK: - Ergebnis

    private func finished(_ task: URLSessionDownloadTask, at location: URL) {
        guard let id = task.taskDescription, self[id] != nil else { return }
        tasks[id] = nil
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 200
        let type = task.response?.mimeType ?? ""
        let size = (try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        // Manche Quellen antworten mit einer Fehlerseite statt mit dem Film.
        let isVideo = (200 ..< 300).contains(status) && size > 50_000
            && !["text/", "application/json", "mpegurl"].contains { type.contains($0) }
        guard isVideo else { return tryNext(id) }

        let suggested = (task.response?.suggestedFilename as NSString?)?.pathExtension.lowercased() ?? ""
        let name = "video." + ((2 ... 4).contains(suggested.count) && suggested != "bin" ? suggested : "mkv")
        do {
            try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
            let target = folder(id).appending(path: name)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            alternatives[id] = nil
            update(id) {
                $0.state = .finished
                $0.file = name
                $0.received = size
                $0.expected = size
                $0.message = nil
            }
        } catch {
            fail(id, error.localizedDescription)
        }
    }

    private func tryNext(_ id: String) {
        guard var ways = alternatives[id], !ways.isEmpty else { return fail(id, DownloadError.rejected.localizedDescription) }
        let next = ways.removeFirst()
        alternatives[id] = ways
        update(id) { $0.received = 0 }
        start(next, for: id)
    }

    private func failed(_ task: URLSessionTask, _ error: Error) {
        // Beim Anhalten und Löschen bricht die App selbst ab, dann steht der Titel nicht mehr auf „lädt".
        guard let id = task.taskDescription, self[id]?.state == .loading, tasks[id] == nil || tasks[id] === task else { return }
        tasks[id] = nil
        if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: resumeFile(id))
            fail(id, "Die Verbindung ist abgebrochen. Tippe auf Fortsetzen.")
        } else {
            tryNext(id)
        }
    }

    private func fail(_ id: String, _ message: String) {
        update(id) {
            $0.state = .failed
            $0.message = message
        }
    }

    private func progressed(_ task: URLSessionDownloadTask, received: Int64, expected: Int64) {
        // Hundert Meldungen pro Sekunde würden die Oberfläche bremsen, zwei reichen.
        guard let id = task.taskDescription, -lastUpdate.timeIntervalSinceNow > 0.5,
              let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        lastUpdate = .now
        downloads[index].received = received
        if expected > 0 { downloads[index].expected = expected }
    }

    // MARK: - Speichern

    private func resumeFile(_ id: String) -> URL { folder(id).appending(path: "fortsetzen.data") }

    private func update(_ id: String, _ change: (inout Download) -> Void) {
        guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        change(&downloads[index])
        save()
    }

    private func save() {
        guard session != nil, let data = try? JSONEncoder().encode(downloads) else { return }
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
        let video = folder(item.id).appending(path: file)
        guard FileManager.default.fileExists(atPath: video.path) else { return nil }
        let source = download.item.mediaSources?.first { $0.id == download.sourceID }
            ?? .named(download.sourceName, id: download.sourceID)
        return PlaybackPlan(
            itemId: item.id, source: source, versions: [source],
            candidates: [StreamCandidate(method: .local, url: video)],
            externalSubtitles: download.subtitles.map {
                ExternalSubtitle(
                    url: folder(item.id).appending(path: $0.file), title: $0.title, language: $0.language, format: $0.format,
                    isForced: $0.isForced, isHearingImpaired: $0.isHearingImpaired
                )
            }
        )
    }

    func position(of item: JellyfinItem) -> Double? { self[item.id]?.position }

    func remember(_ position: Double, of duration: Double, for item: JellyfinItem) {
        // Kurz vor dem Ende gilt der Titel als gesehen und beginnt beim nächsten Mal von vorn.
        let isWatched = duration > 0 && position / duration > 0.92
        update(item.id) {
            $0.position = isWatched ? 0 : position
            $0.isWatched = isWatched
        }
    }

    func markSynced(_ itemId: String) {
        update(itemId) {
            $0.position = nil
            $0.isWatched = nil
        }
    }

    func episode(after item: JellyfinItem) -> JellyfinItem? {
        guard let series = item.seriesId else { return nil }
        func order(_ item: JellyfinItem) -> Int { (item.parentIndexNumber ?? 0) * 10_000 + (item.indexNumber ?? 0) }
        return downloads.filter { $0.state == .finished && $0.item.seriesId == series && order($0.item) > order(item) }
            .map(\.item).min { order($0) < order($1) }
    }

    /// Meldet dem Server nach, was ohne Verbindung geschaut wurde.
    func syncPositions() async {
        guard let client = client() else { return }
        for download in downloads {
            let position = download.position ?? 0
            do {
                if download.isWatched == true {
                    try await client.setPlayed(true, itemId: download.id)
                } else if position > 0 {
                    try await client.reportOffline(itemId: download.id, mediaSourceId: download.sourceID, seconds: position)
                } else {
                    continue
                }
            } catch { return }
            markSynced(download.id)
        }
    }
}

/// Das System weckt die App hierüber, wenn Downloads im Hintergrund fertig geworden sind.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication, handleEventsForBackgroundURLSession _: String, completionHandler: @escaping () -> Void
    ) {
        DownloadCenter.shared.backgroundCompletion = completionHandler
    }
}
