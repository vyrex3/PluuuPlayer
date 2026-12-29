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
                    engine: playback.engine, clock: playback.engine.clock, look: look, videoSize: videoSize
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
        .task { await play(request.item, version: request.versionID, fromBeginning: request.fromBeginning) }
        .onChange(of: app.switchRequest?.id) {
            guard let new = app.switchRequest else { return }
            app.songs.close()
            Task { await play(new.item, version: new.versionID, fromBeginning: new.fromBeginning) }
        }
        .animation(.spring(duration: 0.35), value: app.songs.state)
        .animation(.easeInOut(duration: 0.25), value: app.zapped?.id)
        .onAppear { app.party.playerOpened() }
        .onDisappear {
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

    private func play(_ item: JellyfinItem, version: String? = nil, fromBeginning: Bool) async {
        await playback.start(
            item, version: version, client: client, settings: app.settings.values, fromBeginning: fromBeginning
        )
    }

    private func playNextOrClose() async {
        // In einer Watch Party wechselt der Server für alle zugleich.
        if app.party.next() { return }
        let next = app.settings.values.playsNextEpisode ? await playback.nextEpisode() : nil
        // Wurde der Player inzwischen geschlossen, darf die nächste Folge nicht mehr starten.
        guard playback.isFinished else { return }
        if let next {
            await play(app.resume.apply(to: next), fromBeginning: false)
        } else {
            dismiss()
        }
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
