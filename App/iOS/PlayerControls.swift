import AetherEngine
import AVFoundation
import SwiftUI

/// Bedienung per Touch: Tippen blendet die Leisten ein und aus.
struct PlayerControls: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var engine: AetherEngine
    let close: () -> Void

    @Environment(\.theme) private var theme
    @State private var isVisible = true
    @State private var showsTracks = false
    @State private var fillsScreen = false
    /// Jede Bedienung setzt einen neuen Wert und startet damit die Ausblendezeit neu.
    @State private var lastTouch = Date.now

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) { isVisible.toggle() }
                    lastTouch = .now
                }

            if isVisible {
                Color.black.opacity(0.45).ignoresSafeArea().allowsHitTesting(false)
                VStack {
                    topBar
                    Spacer()
                    Scrubber(engine: engine, clock: engine.clock, touched: { lastTouch = .now })
                }
                .padding()
                transport
            } else if isBusy {
                ProgressView().controlSize(.large)
            }
        }
        .tint(.white)
        .foregroundStyle(.white)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task(id: lastTouch) {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, engine.state == .playing, !showsTracks else { return }
            withAnimation(.easeInOut(duration: 0.3)) { isVisible = false }
        }
        .sheet(isPresented: $showsTracks, onDismiss: { lastTouch = .now }) {
            TrackPicker(playback: playback, engine: engine).presentationDetents([.medium, .large])
        }
        .onDisappear { engine.videoGravity = .resizeAspect }
    }

    private var isBusy: Bool {
        switch engine.playbackPhase {
        case .loading, .seeking, .rebuffering, .stalled: true
        default: !engine.hasFirstFrameReadyForDisplay
        }
    }

    private var topBar: some View {
        HStack(spacing: 24) {
            button("Schließen", "xmark", action: close)
            VStack(alignment: .leading) {
                Text(playback.item?.title ?? "").font(.headline).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).opacity(0.7).lineLimit(1) }
            }
            Spacer()
            if playback.isPictureInPicturePossible {
                button("Bild in Bild", "pip.enter") { playback.startPictureInPicture() }
            }
            button(
                fillsScreen ? "Ganzes Bild zeigen" : "Bildschirm füllen",
                fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            ) {
                fillsScreen.toggle()
                engine.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
            }
            button("Ton, Untertitel und Bild", "slider.horizontal.3") { showsTracks = true }
        }
    }

    private var subtitle: String? {
        guard let item = playback.item, let series = item.seriesName else { return nil }
        return [series, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
    }

    private var transport: some View {
        HStack(spacing: 48) {
            button("10 Sekunden zurück", "gobackward.10") { playback.skip(-10) }.font(.title)
            ZStack {
                if isBusy {
                    ProgressView().controlSize(.large)
                } else {
                    let isPlaying = engine.state == .playing
                    button(isPlaying ? "Pause" : "Abspielen", isPlaying ? "pause.fill" : "play.fill") {
                        engine.togglePlayPause()
                    }
                    .font(.system(size: 36, weight: .black))
                    .foregroundStyle(theme.palette.accent.text)
                }
            }
            .frame(width: 84, height: 84)
            .background { if !isBusy { playDisc } }
            button("10 Sekunden vor", "goforward.10") { playback.skip(10) }.font(.title)
        }
    }

    private var playDisc: some View {
        Circle().fill(theme.palette.accent.color)
            .overlay { Circle().stroke(theme.outline, lineWidth: theme.outlineWidth) }
            .background { Circle().fill(theme.outline).offset(y: theme.depth) }
    }

    private func button(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            lastTouch = .now
            action()
        } label: {
            Image(systemName: symbol).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

/// Zeitleiste. Beobachtet die Uhr der Engine selbst, damit nicht der ganze Player zehnmal
/// pro Sekunde neu gezeichnet wird.
private struct Scrubber: View {
    let engine: AetherEngine
    @ObservedObject var clock: PlaybackClock
    let touched: () -> Void
    @Environment(\.theme) private var theme

    @State private var target: Double?

    var body: some View {
        let duration = max(engine.duration, 1)
        let time = min(target ?? clock.currentTime, duration)
        HStack(spacing: 12) {
            Text(time.playbackTime)
            Slider(
                value: Binding(get: { time }, set: { target = $0; touched() }),
                in: 0 ... duration,
                onEditingChanged: { isEditing in
                    guard !isEditing, let target else { return }
                    Task {
                        await engine.seek(to: target)
                        self.target = nil
                    }
                }
            )
            .tint(theme.palette.accent.color)
            .accessibilityLabel("Position")
            .accessibilityValue(time.playbackTime)
            Text("-" + (duration - time).playbackTime)
        }
        .font(.caption.monospacedDigit())
    }
}
