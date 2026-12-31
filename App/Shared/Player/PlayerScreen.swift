import AetherEngine
import JellyfinKit
import SwiftUI

/// Vollbild-Player. Die Bedienelemente (`PlayerControls`) gibt es je Gerät in eigener Fassung.
struct PlayerScreen: View {
    let request: PlayRequest
    let client: JellyfinClient
    @ObservedObject var playback: PlaybackController

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ZStack {
                Color.black
                AetherPlayerSurface(engine: playback.engine)
                SubtitleOverlay(
                    engine: playback.engine, clock: playback.engine.clock, look: look, videoSize: videoSize, delay: playback.subtitleDelay
                )
            }
            .ignoresSafeArea()

            if let failure = playback.failure {
                failureView(failure)
            } else {
                PlayerControls(playback: playback, engine: playback.engine, look: look, close: { dismiss() })
                if let zapped = app.zapped {
                    ChannelBanner(client: client, channel: zapped)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 70 * Metrics.controlScale).padding(.horizontal, 24 * Metrics.controlScale)
                        .allowsHitTesting(false)
                }
                SongCard(songs: app.songs)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 96 * Metrics.controlScale).padding(.horizontal)
            }
        }
        .environment(\.theme, playerTheme)
        .fontDesign(playerTheme.style.spec.fontDesign)
        .task { await play(request.item, version: request.versionID, fromBeginning: request.fromBeginning, isPatient: request.isPatient) }
        .onChange(of: app.switchRequest?.id) {
            guard let new = app.switchRequest else { return }
            app.songs.close()
            Task { await play(new.item, version: new.versionID, fromBeginning: new.fromBeginning, isPatient: new.isPatient) }
        }
        .animation(.spring(duration: 0.35), value: app.songs.state)
        .animation(.easeInOut(duration: 0.25), value: app.zapped?.id)
        .onAppear {
            app.party.playerOpened()
            app.there = StillThere(limit: app.settings.values.asksAfter)
        }
        .task(id: app.sleep) { await sleepInTime() }
        .alert(question?.title ?? "", isPresented: Binding { question != nil } set: { if !$0 { question = nil } }, presenting: question) { question in
            Button(question.confirm, action: question.action)
            Button("Schließen", role: .cancel) { dismiss() }
        } message: { Text($0.message) }
        .onDisappear {
            app.sleep = nil
            playback.stop()
            app.party.playerClosed()
            app.songs.close()
        }
        .onChange(of: playback.isFinished) { _, isFinished in
            if isFinished { Task { await playNextOrClose() } }
        }
    }

    private var look: PlayerLook { app.design.player }
    private var playerTheme: AppTheme { look.theme(for: app.design.theme) }

    private var videoSize: CGSize? {
        guard let stream = playback.plan?.source.videoStream, let width = stream.width, let height = stream.height
        else { return nil }
        return CGSize(width: width, height: height)
    }

    private func play(_ item: JellyfinItem, version: String? = nil, fromBeginning: Bool, isPatient: Bool = false) async {
        await playback.start(
            item, version: version, client: client, settings: app.playbackValues, fromBeginning: fromBeginning, isPatient: isPatient
        )
    }

    private func playNextOrClose() async {
        // In einer Watch Party wechselt der Server für alle zugleich.
        if app.party.next() { return }
        let isMixed = playback.mix?.contains(playback.item?.id) == true
        let next = app.settings.values.playsNextEpisode || isMixed ? await playback.nextEpisode() : nil
        // Wurde der Player inzwischen geschlossen, darf die nächste Folge nicht mehr starten.
        guard playback.isFinished else { return }
        guard let next else {
            // Kennt Jellyfin die nächste Folge noch nicht, sucht der Server sie jetzt.
            let wants = app.settings.values.playsNextEpisode && app.sleep == nil && !app.there.asksBeforeNext()
            let follow = wants ? await app.catalog.episode(after: playback.item?.id) : nil
            guard playback.isFinished else { return }
            app.afterPlayer = follow.map { follow in { [app] in app.playFromCatalog(follow.item, follow.next) } }
            return dismiss()
        }
        if let sleep = app.sleep, sleep.until == nil {
            app.sleep = nil
            question = Question(title: "Gute Nacht!", message: "Der Einschlaf-Timer hat hier angehalten.", confirm: "Nächste Folge") { start(next) }
        } else if app.there.asksBeforeNext() {
            question = Question(title: "Schaust du noch?", message: "Als Nächstes kommt „\(next.title)“.", confirm: "Ja, weiter") {
                app.there.seen()
                start(next)
            }
        } else {
            start(next)
        }
    }

    /// Zufällig ausgewählte Titel beginnen vorn, die nächste Folge an der gemerkten Stelle.
    private func start(_ next: JellyfinItem) {
        Task { await play(app.resume.apply(to: next), fromBeginning: playback.mix?.contains(next.id) == true) }
    }

    /// Was der Player von sich aus fragt.
    private struct Question {
        let title: String
        let message: String
        let confirm: String
        let action: () -> Void
    }

    @State private var question: Question?

    private func sleepInTime() async {
        guard let until = app.sleep?.until else { return }
        try? await Task.sleep(for: .seconds(max(until.timeIntervalSinceNow, 0)))
        guard !Task.isCancelled else { return }
        app.sleep = nil
        playback.applyPause(true)
        question = Question(title: "Gute Nacht!", message: "Der Einschlaf-Timer hat den Film angehalten.", confirm: "Weiterschauen") { playback.setPaused(false) }
    }

    private func failureView(_ message: String) -> some View {
        MascotMessage(title: playerTheme.style.spec.words.error, message: message) {
            FlowLayout(spacing: 12 * Metrics.gapScale) {
                if playback.item?.kind == .channel { Button("Nächster Sender") { app.zap(1) }.buttonStyle(.themedProminent) }
                Button("Schließen") { dismiss() }.buttonStyle(ThemedButtonStyle(isProminent: playback.item?.kind != .channel))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.8))
    }
}
