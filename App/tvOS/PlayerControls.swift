import AetherEngine
import JellyfinKit
import SwiftUI

/// Bedienung mit der Siri Remote.
/// Ohne Leiste: links/rechts springt, Klick pausiert, hoch/runter blendet die Leiste ein. Beim Fernsehen schaltet hoch/runter um, und der Klick öffnet die Leiste.
struct PlayerControls: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var engine: AetherEngine
    let look: PlayerLook
    let close: () -> Void

    private enum Field { case picture, skip, back, playPause, forward, record, song, panel, figures, tracks, stats }

    @Environment(AppModel.self) private var app
    @State private var showsBar = false
    /// Zeigt nach einem Sprung kurz die Zeitleiste, ohne den Fokus zu verschieben.
    @State private var showsTime = false
    @State private var showsTracks = false
    @State private var panel: PlayerTab?
    /// Beim Intro genügt fünfzehn Sekunden lang die Auswahltaste, ohne die Leiste zu öffnen.
    @State private var offersSkip = false
    @State private var book = EpisodeBook()
    @State private var sheets = PreviewSheets()
    @State private var lastInput = Date.now
    @FocusState private var focus: Field?

    var body: some View {
        ZStack(alignment: .bottom) {
            if !showsBar {
                Button {
                    if offersSkip, let part = playback.skippable { return playback.jumpOver(part) }
                    if !isChannel { playback.togglePause() }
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
            if let notice = playback.notice, !showsBar, !showsTime {
                Text(notice).font(.callout.bold()).multilineTextAlignment(.center).themedPanel()
                    .padding(80).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            if isBusy {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !showsBar, !showsTime, offersSkip, let part = playback.skippable {
                SkipLabel(text: playback.skipLabel(part)).padding(80).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            StatsOverlay(playback: playback, mode: app.settings.values.stats).padding(60).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // Sonst wäre alles nur so hoch wie die Leiste und stünde in der Mitte.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
        .onAppear {
            focus = .picture
            #if DEBUG
            if Demo.screen == .controls { show() }
            #endif
        }
        .onChange(of: focus) { lastInput = .now }
        .task(id: playback.skippable) {
            offersSkip = playback.skippable != nil
            guard offersSkip, (try? await Task.sleep(for: .seconds(15))) != nil else { return }
            offersSkip = false
        }
        .onPlayPauseCommand {
            playback.togglePause()
            show()
        }
        .onExitCommand {
            if app.songs.state != nil { app.songs.close() } else if showsBar { hide() } else { close() }
        }
        .onChange(of: lastInput) { app.there.seen() }
        .task(id: lastInput) {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, engine.state == .playing, !showsTracks, panel == nil else { return }
            hide()
        }
        .fullScreenCover(isPresented: $showsTracks, onDismiss: { lastInput = .now }) {
            TelevisionPanel { TrackPicker(playback: playback, engine: engine) }
        }
        .fullScreenCover(item: $panel, onDismiss: { lastInput = .now }) { tab in
            if let client = app.client { TelevisionPanel { PlayerPanel(playback: playback, engine: engine, client: client, book: book, chosen: tab) } }
        }
    }

    private var isBusy: Bool {
        // Während der Fernseher den Bildmodus wechselt, liegt die Pause nicht an der Quelle.
        if engine.isAwaitingDisplaySwitch { return false }
        #if DEBUG
        if Demo.screen == .controls { return false }
        #endif
        switch engine.playbackPhase {
        case .loading, .seeking, .rebuffering, .stalled: return true
        default: return !engine.hasFirstFrameReadyForDisplay
        }
    }

    private var isChannel: Bool { playback.item?.kind == .channel }

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .down where isChannel: app.zap(1)
        case .up where isChannel: app.zap(-1)
        case .left: skip(-Double(look.skipSeconds))
        case .right: skip(Double(look.skipSeconds))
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
                Text(playback.item?.title ?? "").font(.system(.title3, weight: .bold))
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            if look.showsFormats { FormatLabels(labels: playback.formatLabels) }
            if let notice = playback.notice { Text(notice).font(.callout.bold()) }
            if playback.isLive {
                LiveBar(item: playback.item, clock: engine.clock) { Task { await engine.seekToLiveEdge() } }
            } else {
                TimeBar(playback: playback, clock: engine.clock, bar: look.bar, target: target, sheets: sheets)
            }
            if showsBar, let part = playback.skippable {
                HStack {
                    Spacer()
                    Button { playback.jumpOver(part) } label: { Label(playback.skipLabel(part), systemImage: "forward.end.fill") }.focused($focus, equals: .skip)
                }
                .focusSection()
            }
            if showsBar {
                HStack(spacing: 32) {
                    button("\(look.skipSeconds) Sekunden zurück", "gobackward.\(look.skipSeconds)") { skip(-Double(look.skipSeconds)) }
                        .focused($focus, equals: .back)
                    button(
                        engine.state == .playing ? "Pause" : "Abspielen",
                        engine.state == .playing ? "pause.fill" : "play.fill"
                    ) {
                        playback.togglePause()
                    }
                    .focused($focus, equals: .playPause)
                    button("\(look.skipSeconds) Sekunden vor", "goforward.\(look.skipSeconds)") { skip(Double(look.skipSeconds)) }
                        .focused($focus, equals: .forward)
                    Spacer()
                    if let client = app.client, let channel = playback.item, isChannel {
                        RecordNowButton(client: client, channel: channel) { isRecording in
                            Label(isRecording ? "Aufnahme beenden" : "Aufnehmen", systemImage: isRecording ? "stop.circle.fill" : "record.circle")
                        }
                        .focused($focus, equals: .record)
                    }
                    button("Welches Lied läuft gerade?", "music.note") { app.songs.listen(to: engine) }
                        .focused($focus, equals: .song)
                    button("Anzeige: \(app.settings.values.stats.title)", "info.circle") { app.settings.values.stats = app.settings.values.stats.next }
                        .focused($focus, equals: .stats)
                    // Mit Text, damit man die Folgen gleich findet.
                    Button {
                        lastInput = .now
                        panel = firstTab
                    } label: { Label(firstTab.title, systemImage: "list.bullet") }
                        .focused($focus, equals: .panel)
                    if playback.isAnime, !isChannel {
                        Button {
                            lastInput = .now
                            panel = .characters
                        } label: { Label("Charaktere", systemImage: "person.2.fill") }
                            .focused($focus, equals: .figures)
                    }
                    button("Sprache, Untertitel und Bild", "captions.bubble.fill") { showsTracks = true }
                        .focused($focus, equals: .tracks)
                }
                .focusSection()
            }
        }
        .buttonStyle(PlayerButtonStyle())
        .padding(.horizontal, 90)
        .padding(.top, 120)
        .padding(.bottom, 60)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .center)
        }
    }

    /// Solange der Film an die neue Stelle springt, zeigt die Leiste schon das Bild von dort.
    private var target: Double? {
        #if DEBUG
        if Demo.screen == .controls { return 3480 }
        #endif
        return playback.seekTarget
    }

    private var firstTab: PlayerTab { isChannel ? .channels : playback.item?.kind == .episode ? .episodes : .chapters }

    private var subtitle: String? {
        guard let item = playback.item else { return nil }
        if let program = app.program(on: item) { return program.title }
        guard let series = item.seriesName else { return nil }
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

/// Knöpfe der Leiste. Mit eigenen Farben, denn die des Systems ändern sich mit tvOS.
private struct PlayerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PlayerButtonBody(configuration: configuration) }
}

private struct PlayerButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.theme) private var theme
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .font(.system(.headline, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(isFocused ? theme.palette.accent.text : Color.white)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 26).padding(.vertical, 12)
            .background(isFocused ? theme.palette.accent.color : Color.white.opacity(0.2), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(isFocused ? 1.1 : 1)
            .animation(.spring(duration: 0.2), value: isFocused)
    }
}

private struct InvisibleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct TimeBar: View {
    let playback: PlaybackController
    @ObservedObject var clock: PlaybackClock
    let bar: PlayerLook.BarStyle
    let target: Double?
    let sheets: PreviewSheets

    var body: some View {
        let duration = max(playback.duration, 1)
        let time = min(max(target ?? clock.currentTime, 0), duration)
        VStack(alignment: .leading, spacing: 8) {
            if target != nil {
                // Über der Stelle auf der Leiste, aber nie über den Rand hinaus.
                GeometryReader { room in
                    PreviewPicture(playback: playback, sheets: sheets, seconds: time, width: 400)
                        .offset(x: min(max(room.size.width * time / duration - 200, 0), room.size.width - 400))
                }
                .frame(height: 225)
            }
            if let chapter = playback.chapterTitle(at: time) { Text(chapter).font(.system(.callout, weight: .bold)).foregroundStyle(.secondary).lineLimit(1) }
            line(time, duration)
        }
        .font(.callout.monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    private func line(_ time: Double, _ duration: Double) -> some View {
        HStack(spacing: 24) {
            Text(time.playbackTime)
            SeekTrack(fraction: time / duration, bar: bar, buffered: clock.bufferedPosition / duration, marks: playback.chapterMarks).frame(height: 40)
            Text("-" + (duration - time).playbackTime)
        }
    }
}
