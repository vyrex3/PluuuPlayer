import AetherEngine
import AVFoundation
import Combine
import Foundation
import JellyfinKit
import MediaPlayer
import UIKit
#if os(tvOS)
import AVKit
#endif

/// Verbindet Jellyfin mit der Player-Engine: startet Titel, meldet den Fortschritt und räumt auf.
/// Es gibt eine Instanz für die gesamte Laufzeit der App, so wie AetherEngine es verlangt.
@MainActor
final class PlaybackController: ObservableObject {
    let engine: AetherEngine
    var onProgressSaved: (() -> Void)?

    @Published private(set) var item: JellyfinItem?
    @Published private(set) var plan: PlaybackPlan?
    @Published private(set) var failure: String?
    @Published private(set) var isFinished = false
    @Published private(set) var upscaling = Upscaling.off
    @Published private(set) var audioOutput = AudioOutput()
    /// Die Engine verrät ihr Tempo nicht. Sie setzt es bei jedem neuen Titel auf 1 zurück, `start` auch hier.
    @Published private(set) var speed: Float = 1
    #if os(iOS)
    @Published private(set) var isPictureInPicturePossible = false
    private let pictureInPicture: PictureInPictureSession
    #endif

    private var client: JellyfinClient?
    /// Zählt jeden Start und Stopp mit. So erkennt ein laufender Start, dass er überholt ist.
    private var generation = 0
    private var hasReportedStart = false
    private var progressTask: Task<Void, Never>?
    private var stateSubscription: AnyCancellable?

    init() throws {
        let engine = try AetherEngine()
        // Die App zeigt die Videofläche selbst an, ohne AVPlayerViewController. Tonsitzung und
        // Sperrbildschirm muss deshalb die Engine übernehmen.
        engine.nativeAudioSessionActivationEnabled = true
        engine.deactivatesAudioSessionOnStop = true
        engine.ownsVideoNowPlayingSession = true
        engine.ownsVideoNowPlayingCommands = true
        engine.ownsSoftwareNowPlaying = true
        self.engine = engine
        #if os(iOS)
        pictureInPicture = PictureInPictureSession(engine: engine)
        pictureInPicture.canStartAutomaticallyFromInline = true
        // Der Player bleibt unter dem Bild-in-Bild-Fenster geöffnet, es gibt nichts wiederherzustellen.
        pictureInPicture.onRestoreUserInterface = { done in done(true) }
        pictureInPicture.$isPossible.assign(to: &$isPictureInPicturePossible)
        #endif
        stateSubscription = engine.$state.dropFirst().sink { [weak self] state in self?.stateChanged(state) }
    }

    // MARK: - Starten und stoppen

    func start(
        _ item: JellyfinItem, client: JellyfinClient, settings: PlayerSettings.Values, fromBeginning: Bool
    ) async {
        generation += 1
        let current = generation
        finishReporting()
        self.client = client
        self.item = item
        failure = nil
        isFinished = false
        speed = 1

        do {
            let plan = try await client.playbackPlan(itemId: item.id)
            let upscaling = await preferredUpscaling(for: item, client: client, settings: settings)
            guard current == generation, !Task.isCancelled else { return }
            self.plan = plan
            self.upscaling = upscaling
            audioOutput = settings.audioOutput
            engine.setNowPlayingInfo(nowPlayingInfo(for: item))

            let resume = fromBeginning ? 0 : item.resumeSeconds
            try await engine.load(
                url: plan.url,
                startPosition: resume > 5 ? resume : nil,
                options: loadOptions(for: plan, client: client, settings: settings, upscaling: upscaling)
            )
            guard current == generation else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            startReporting(plan, client: client)
        } catch {
            guard current == generation, !error.isCancellation else { return }
            failure = error.localizedDescription
        }
    }

    func stop() {
        generation += 1
        finishReporting()
        engine.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        item = nil
        plan = nil
        failure = nil
        isFinished = false
    }

    func nextEpisode() async -> JellyfinItem? {
        guard let item, let client else { return nil }
        return try? await client.nextEpisode(after: item)
    }

    // MARK: - Steuerung

    func skip(_ seconds: Double) {
        let end = engine.duration > 0 ? engine.duration : .greatestFiniteMagnitude
        // Schnelle Sprünge hintereinander sollen sich addieren, auch wenn der letzte noch läuft.
        let origin = engine.isSeeking ? (pendingSkipTarget ?? engine.clock.currentTime) : engine.clock.currentTime
        let target = min(max(origin + seconds, 0), end)
        pendingSkipTarget = target
        Task { await engine.seek(to: target) }
    }

    private var pendingSkipTarget: Double?

    func setSpeed(_ newValue: Float) {
        speed = min(newValue, engine.maxSupportedRate)
        engine.setRate(speed)
    }

    func setUpscaling(_ newValue: Upscaling) async {
        await change(\.upscaling, to: newValue) { newValue.apply(to: &$0) }
    }

    func setAudioOutput(_ newValue: AudioOutput) async {
        await change(\.audioOutput, to: newValue) { newValue.apply(to: &$0) }
    }

    /// Ändert eine Einstellung im laufenden Film. Die Engine öffnet ihn dafür an derselben Stelle neu.
    private func change<Value: Equatable>(
        _ setting: ReferenceWritableKeyPath<PlaybackController, Value>,
        to newValue: Value,
        apply: (inout LoadOptions) -> Void
    ) async {
        let previous = self[keyPath: setting]
        guard newValue != previous else { return }
        self[keyPath: setting] = newValue
        do {
            try await engine.reloadAtCurrentPosition(applying: apply)
        } catch {
            // Bei einem Abbruch hat schon die nächste Änderung übernommen.
            if !error.isCancellation { self[keyPath: setting] = previous }
        }
    }

    /// Ob gerade verlustfreier Ton ausgegeben wird. nil, solange kein Ton läuft.
    var losslessState: LosslessAudio.State? {
        guard let pipeline = engine.activeAudioDecoder,
              let track = engine.audioTracks.first(where: { $0.id == engine.activeAudioTrackIndex }) else { return nil }
        return LosslessAudio.state(codec: track.codec, profile: track.profile, pipeline: pipeline)
    }

    #if os(iOS)
    func startPictureInPicture() {
        pictureInPicture.start()
    }
    #endif

    // MARK: - Optionen für die Engine

    private func loadOptions(
        for plan: PlaybackPlan, client: JellyfinClient, settings: PlayerSettings.Values, upscaling: Upscaling
    ) -> LoadOptions {
        var options = LoadOptions()
        options.httpHeaders = ["Authorization": client.authorizationHeader]
        options.nativeRemoteHLS = plan.method == .transcode
        settings.audioOutput.apply(to: &options)
        options.confirmAtmos = true
        options.preferredAudioLanguages = settings.audioLanguage.isEmpty ? [] : [settings.audioLanguage]
        options.preferredSubtitleLanguages = settings.subtitleLanguage.isEmpty ? [] : [settings.subtitleLanguage]
        options.externalSubtitles = plan.externalSubtitles.map {
            ExternalSubtitleTrack(
                url: $0.url,
                name: $0.title,
                language: $0.language,
                isForced: $0.isForced,
                isHearingImpaired: $0.isHearingImpaired,
                formatHint: $0.format
            )
        }
        upscaling.apply(to: &options)
        #if os(tvOS)
        options.matchContentEnabled = Self.isMatchContentEnabled
        #endif
        return options
    }

    #if os(tvOS)
    /// Systemeinstellung "Inhalt anpassen": Darf der Fernseher in den Bildmodus des Films wechseln?
    private static var isMatchContentEnabled: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first?.windows.first?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? true
    }
    #endif

    private func preferredUpscaling(
        for item: JellyfinItem, client: JellyfinClient, settings: PlayerSettings.Values
    ) async -> Upscaling {
        guard settings.detectsAnime, settings.upscaling != .off else { return settings.upscaling }
        var genres = item.genres ?? []
        // Folgen tragen ihr Genre meist nur an der Serie.
        if item.kind == .episode, let seriesId = item.seriesId {
            genres += (try? await client.item(seriesId))?.genres ?? []
        }
        let isAnime = genres.contains { $0.localizedCaseInsensitiveContains("anime") }
        return isAnime ? .anime : settings.upscaling
    }

    private func nowPlayingInfo(for item: JellyfinItem) -> [String: Any] {
        var info: [String: Any] = [MPMediaItemPropertyTitle: item.title]
        if let series = item.seriesName { info[MPMediaItemPropertyArtist] = series }
        return info
    }

    // MARK: - Fortschritt melden

    private func startReporting(_ plan: PlaybackPlan, client: JellyfinClient) {
        hasReportedStart = true
        progressTask = Task { [weak self] in
            guard let start = self?.engine.clock.currentTime else { return }
            try? await client.reportStart(plan, seconds: start)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                try? await client.reportProgress(
                    plan, seconds: self.engine.clock.currentTime, isPaused: self.engine.state == .paused
                )
            }
        }
    }

    /// Meldet dem Server die letzte Position. Muss vor `engine.stop()` laufen, danach ist sie weg.
    private func finishReporting() {
        progressTask?.cancel()
        progressTask = nil
        guard hasReportedStart, let plan, let client else { return }
        hasReportedStart = false
        let position = engine.state == .ended ? engine.duration : engine.clock.currentTime
        Task { [weak self] in
            try? await client.reportStop(plan, seconds: position)
            self?.onProgressSaved?()
        }
    }

    private func stateChanged(_ state: PlaybackState) {
        switch state {
        case .ended: isFinished = true
        case .error(let message): failure = message
        default: break
        }
    }
}
