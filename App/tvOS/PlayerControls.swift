import AetherEngine
import SwiftUI

/// Bedienung mit der Siri Remote.
/// Ohne Leiste: links/rechts springt, Klick pausiert, hoch/runter blendet die Leiste ein.
struct PlayerControls: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var engine: AetherEngine
    let close: () -> Void

    private enum Field { case picture, back, playPause, forward, tracks }

    @State private var showsBar = false
    /// Zeigt nach einem Sprung kurz die Zeitleiste, ohne den Fokus zu verschieben.
    @State private var showsTime = false
    @State private var showsTracks = false
    @State private var lastInput = Date.now
    @FocusState private var focus: Field?

    var body: some View {
        ZStack(alignment: .bottom) {
            if !showsBar {
                Button {
                    engine.togglePlayPause()
                    show()
                } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(InvisibleButtonStyle())
                .focused($focus, equals: .picture)
                .onMoveCommand(perform: move)
                .accessibilityLabel("Video")
            }
            if showsBar || showsTime {
                bar
            }
            if isBusy {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .onAppear { focus = .picture }
        .onChange(of: focus) { lastInput = .now }
        .onPlayPauseCommand {
            engine.togglePlayPause()
            show()
        }
        .onExitCommand {
            if showsBar { hide() } else { close() }
        }
        .task(id: lastInput) {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, engine.state == .playing, !showsTracks else { return }
            hide()
        }
        .sheet(isPresented: $showsTracks, onDismiss: { lastInput = .now }) {
            TrackPicker(playback: playback, engine: engine)
        }
    }

    private var isBusy: Bool {
        // Während der Fernseher den Bildmodus wechselt, liegt die Pause nicht an der Quelle.
        if engine.isAwaitingDisplaySwitch { return false }
        switch engine.playbackPhase {
        case .loading, .seeking, .rebuffering, .stalled: return true
        default: return !engine.hasFirstFrameReadyForDisplay
        }
    }

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .left: skip(-10)
        case .right: skip(10)
        default: show()
        }
    }

    private func skip(_ seconds: Double) {
        playback.skip(seconds)
        withAnimation { showsTime = true }
        lastInput = .now
    }

    private func show() {
        withAnimation { showsBar = true }
        lastInput = .now
        // Der Knopf existiert erst nach dem nächsten Bildaufbau und kann vorher keinen Fokus bekommen.
        Task { focus = .playPause }
    }

    private func hide() {
        withAnimation {
            showsBar = false
            showsTime = false
        }
        Task { focus = .picture }
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                Text(playback.item?.title ?? "").font(.title3.bold())
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            TimeBar(engine: engine, clock: engine.clock)
            if showsBar {
                HStack(spacing: 32) {
                    button("30 Sekunden zurück", "gobackward.30") { playback.skip(-30) }
                        .focused($focus, equals: .back)
                    button(
                        engine.state == .playing ? "Pause" : "Abspielen",
                        engine.state == .playing ? "pause.fill" : "play.fill"
                    ) {
                        engine.togglePlayPause()
                    }
                    .focused($focus, equals: .playPause)
                    button("30 Sekunden vor", "goforward.30") { playback.skip(30) }
                        .focused($focus, equals: .forward)
                    Spacer()
                    button("Ton, Untertitel und Bild", "slider.horizontal.3") { showsTracks = true }
                        .focused($focus, equals: .tracks)
                }
                .focusSection()
            }
        }
        .padding(.horizontal, 90)
        .padding(.top, 120)
        .padding(.bottom, 60)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .center)
        }
    }

    private var subtitle: String? {
        guard let item = playback.item, let series = item.seriesName else { return nil }
        return [series, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
    }

    private func button(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            lastInput = .now
            action()
        } label: {
            Image(systemName: symbol)
        }
        .accessibilityLabel(label)
    }
}

private struct InvisibleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct TimeBar: View {
    let engine: AetherEngine
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        let duration = max(engine.duration, 1)
        let time = min(max(clock.currentTime, 0), duration)
        HStack(spacing: 24) {
            Text(time.playbackTime)
            ProgressView(value: time, total: duration).tint(.white)
            Text("-" + (duration - time).playbackTime)
        }
        .font(.callout.monospacedDigit())
        .accessibilityElement(children: .combine)
    }
}
