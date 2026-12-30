import AetherEngine
import JellyfinKit
import SwiftUI

/// Auswahl von Ton, Untertiteln, Hochskalierung und Tempo während der Wiedergabe.
struct TrackPicker: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var engine: AetherEngine
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        NavigationStack {
            List {
                Group {
                    audioTracks
                    subtitleTracks
                    if !playback.isLive {
                        sleepTimer
                        shifting
                        if playback.active?.method != .local { SubtitleSearchSection(playback: playback) { dismiss() } }
                    }
                    speakers
                    sound
                    quality
                    audioQuality
                    buffer
                    upscaling
                    if !playback.isLive { skipping }
                    stats
                    speed
                    details
                }
                .themedRows()
            }
            .themedPage()
            .navigationTitle("Wiedergabe")
            .toolbar {
                Button("Fertig") { dismiss() }
            }
        }
    }

    // MARK: - Abschnitte

    @ViewBuilder
    private var audioTracks: some View {
        Section(title: "Sprache und Ton") {
            if playback.isTranscoding {
                // Der Server schickt nur eine Spur. Für eine andere muss er neu beginnen.
                ForEach(playback.plan?.source.audioStreams ?? [], id: \.self) { stream in
                    row(stream.displayName(fallback: "Tonspur"), isSelected: stream.index == selectedServerAudio) {
                        var selection = playback.selection
                        selection.audioIndex = stream.index
                        Task { await playback.select(selection) }
                    }
                }
            } else if engine.audioTracks.isEmpty {
                Text("Der Film enthält keine Tonspur, die sich auswählen lässt.")
            } else {
                ForEach(engine.audioTracks) { track in
                    row(track.audioTitle, isSelected: track.id == engine.activeAudioTrackIndex) {
                        engine.selectAudioTrack(index: track.id)
                    }
                }
            }
        }
    }

    private var selectedServerAudio: Int? {
        let streams = playback.plan?.source.audioStreams ?? []
        return playback.selection.audioIndex ?? (streams.first { $0.isDefault == true } ?? streams.first)?.index
    }

    /// Original oder kleiner. Gilt wie jede Wahl hier auch für den nächsten Film.
    @ViewBuilder
    private var quality: some View {
        if playback.active?.method != .local {
            Section {
                ForEach(StreamQuality.allCases) { option in
                    row(option.description, isSelected: option == playback.quality) {
                        app.settings.values.quality = option
                        Task { await playback.setQuality(option) }
                    }
                }
            } header: {
                ListNote("Qualität")
            } footer: {
                ListNote("Kleinere Fassungen rechnet dein Server während des Schauens aus. Das spart Datenvolumen und hilft bei langsamem Internet.")
            }
        }
    }

    private var buffer: some View {
        Section {
            ForEach(BufferSize.allCases) { option in
                row(option.title, isSelected: option == playback.buffer) {
                    app.settings.values.buffer = option
                    Task { await playback.setBuffer(option) }
                }
            }
        } header: {
            ListNote("Puffer")
        } footer: {
            ListNote(playback.isLive || isTranscoding ? "Bei Sendern und umgewandelten Filmen bestimmt der Server, wie viel im Voraus kommt. Die Wahl gilt ab dem nächsten Film."
                : "So viel lädt die App im Voraus. Mehr hilft gegen Aussetzer und braucht so lange freien Speicher.")
        }
    }

    private var audioQuality: some View {
        Section {
            ForEach(AudioConversion.allCases, id: \.self) { option in
                row(option.title, isSelected: playback.audioOutput.conversion == option) { audioSetting(\.conversion).wrappedValue = option }
            }
            Toggle("Höhenkanäle (TrueHD Atmos, DTS:X)", isOn: audioSetting(\.rendersHeightChannels))
        } header: {
            ListNote("DTS und TrueHD umwandeln in")
        } footer: {
            ListNote(losslessStatus)
        }
        .disabled(isTranscoding)
    }

    private var speakers: some View {
        Section {
            ForEach(AudioLayout.allCases) { option in
                row(option.title, isSelected: option == app.settings.values.shape.layout) { app.settings.values.shape.layout = option }
            }
        } header: {
            ListNote("Lautsprecher")
        } footer: {
            ListNote("""
            „Automatisch“ lässt den Ton, wie er ist. 2.0, 5.1 und 7.1 rechnen ihn auf genau so viele Lautsprecher um. „Dolby Atmos“ gibt Höhenkanäle aus, wenn die Tonspur sie hat. \
            Stereo auf mehr Lautsprecher verteilen kann hier nur dein Receiver, bei ihm heißt das „Dolby Surround“ oder „Neural:X“.
            """)
        }
        .disabled(isTranscoding)
    }

    private var sound: some View {
        @Bindable var settings = app.settings
        return Section {
            Picker("Stimmen lauter", selection: $settings.values.shape.dialogDecibels) {
                ForEach(AudioShape.dialogSteps, id: \.self) { Text(AudioShape.dialogTitle($0)).tag($0) }
            }
            Toggle("Nachtmodus", isOn: $settings.values.shape.isNight)
            Toggle("Raumklang für Kopfhörer", isOn: $settings.values.shape.isForHeadphones)
            #if os(tvOS)
            Picker("An Receiver durchreichen", selection: Binding { playback.passthrough } set: { newValue in
                settings.values.passthrough = newValue
                Task { await playback.setPassthrough(newValue) }
            }) {
                ForEach(Passthrough.allCases) { Text($0.title).tag($0) }
            }
            #endif
        } header: {
            ListNote("Klang")
        } footer: {
            #if os(tvOS)
            ListNote("Der Nachtmodus macht Lautes leiser und Leises lauter. Durchreichen ist ein Versuch und braucht einen Receiver am HDMI-Anschluss. Bleibt es dort still oder rauscht es, schalte es wieder aus.")
            #else
            ListNote("Der Nachtmodus macht Lautes leiser und Leises lauter.")
            #endif
        }
        .disabled(isTranscoding)
    }

    private var skipping: some View {
        @Bindable var settings = app.settings
        return Section {
            Picker("Intro und Rückblick", selection: $settings.values.intro) { ForEach(SkipMode.allCases) { Text($0.title).tag($0) } }
            Picker("Abspann und Vorschau", selection: $settings.values.outro) { ForEach(SkipMode.allCases) { Text($0.title).tag($0) } }
        } header: {
            ListNote("Intro und Abspann")
        } footer: {
            ListNote("Klappt, wenn dein Server die Stellen kennt (zum Beispiel mit dem Plugin „Intro Skipper“) oder die Kapitel passend heißen.")
        }
    }

    private var sleepTimer: some View {
        Section {
            Picker("Film anhalten", selection: sleepChoice) {
                Text("Aus").tag(0)
                // Läuft schon einer, steht hier, wie lange noch.
                if let sleep = app.sleep, sleep.until != nil { Text(sleep.title(.now)).tag(-2) }
                Text("Am Ende des Titels").tag(-1)
                ForEach(SleepTimer.minutes, id: \.self) { Text("In \($0) Minuten").tag($0) }
            }
        } header: {
            ListNote("Einschlaf-Timer")
        } footer: {
            ListNote("Hält den Film von selbst an, falls du einschläfst.")
        }
    }

    private var sleepChoice: Binding<Int> {
        Binding {
            guard let sleep = app.sleep else { return 0 }
            return sleep.until == nil ? -1 : -2
        } set: { choice in
            switch choice {
            case 0: app.sleep = nil
            case -1: app.sleep = SleepTimer(until: nil)
            case -2: break
            default: app.sleep = .after(choice, now: .now)
            }
        }
    }

    private var shifting: some View {
        Section {
            ShiftRow(title: "Ton", value: playback.audioDelay, step: 0.05) { playback.setAudioDelay($0) }
            ShiftRow(title: "Untertitel", value: playback.subtitleDelay, step: 0.25) { playback.setSubtitleDelay($0) }
        } header: {
            ListNote("Zeit verschieben")
        } footer: {
            ListNote("Kommt der Ton oder der Untertitel zu früh, schieb ihn nach hinten (plus). Gilt für diesen Titel.")
        }
    }

    private var stats: some View {
        Section(title: "Anzeige über dem Film") {
            ForEach(StatsMode.allCases) { option in
                row(option.title, isSelected: option == app.settings.values.stats) { app.settings.values.stats = option }
            }
        }
    }

    @ViewBuilder
    private var subtitleTracks: some View {
        Section(title: "Untertitel") {
            if playback.isTranscoding {
                row("Aus", isSelected: playback.selection.subtitleIndex == nil) { selectServerSubtitle(nil) }
                ForEach(playback.plan?.source.subtitleStreams ?? [], id: \.self) { stream in
                    row(stream.displayName(fallback: "Untertitel"), isSelected: stream.index == playback.selection.subtitleIndex) {
                        selectServerSubtitle(stream.index)
                    }
                }
            } else {
                row("Aus", isSelected: !engine.isSubtitleActive) { engine.clearSubtitle() }
                ForEach(engine.subtitleTracks) { track in
                    row(track.subtitleTitle, isSelected: isActiveSubtitle(track)) {
                        engine.selectSubtitleTrack(index: track.id)
                    }
                }
            }
        }
    }

    private func selectServerSubtitle(_ index: Int?) {
        var selection = playback.selection
        selection.subtitleIndex = index
        Task { await playback.select(selection) }
    }

    private func isActiveSubtitle(_ track: TrackInfo) -> Bool {
        engine.isSubtitleActive && track.id == engine.activeSubtitleTrackIndex
    }

    private var upscaling: some View {
        Section {
            ForEach(Upscaling.allCases) { option in
                row(option.title, isSelected: option == playback.upscaling) {
                    Task { await playback.setUpscaling(option) }
                }
            }
        } header: {
            ListNote("Hochskalierung")
        } footer: {
            ListNote(upscalingStatus)
        }
    }

    private var speed: some View {
        Section(title: "Tempo") {
            ForEach(availableSpeeds, id: \.self) { speed in
                row(Self.speedTitle(speed), isSelected: speed == playback.speed) {
                    playback.setSpeed(speed)
                }
            }
        }
    }

    private var availableSpeeds: [Float] {
        Self.speeds.filter { $0 <= engine.maxSupportedRate }
    }

    private static func speedTitle(_ speed: Float) -> String {
        let number = Double(speed).formatted(.number.precision(.fractionLength(0 ... 2)))
        return number + "×"
    }

    private var details: some View {
        Section(title: "Wiedergabe") {
            LabeledContent("Bild", value: playback.videoFormatLabel)
            LabeledContent("Ton", value: playback.audioFormat?.label ?? "–")
            LabeledContent("Tonausgang", value: playback.audioRoute.title)
            LabeledContent("Quelle", value: playback.sourceTitle)
            LabeledContent("Spulen", value: engine.isSourceSeekable == false ? "Nicht möglich" : "Möglich")
        }
    }

    // MARK: - Bausteine

    private func row(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if isSelected { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var isTranscoding: Bool { playback.isTranscoding }

    /// Schaltet sofort um und merkt sich die Wahl für den nächsten Film.
    private func audioSetting<Value>(_ setting: WritableKeyPath<AudioOutput, Value>) -> Binding<Value> {
        Binding {
            playback.audioOutput[keyPath: setting]
        } set: { newValue in
            var output = playback.audioOutput
            output[keyPath: setting] = newValue
            Task {
                await playback.setAudioOutput(output)
                app.settings.values.audioOutput = playback.audioOutput
            }
        }
    }

    private var losslessStatus: String {
        if isTranscoding { return "Der Server wandelt diesen Titel um und wählt dabei auch den Ton." }
        switch playback.losslessState {
        case .active:
            return "Der Ton kommt gerade ohne Verlust an."
        case .sourceIsLossy:
            return "Diese Tonspur spielt dein Gerät direkt ab. Hier muss nichts umgewandelt werden."
        case .convertedToDolby:
            return playback.audioRoute.isStereoOnly
                ? "Über deinen Tonausgang kommt PCM nur in Stereo an. Deshalb wird der Ton in Dolby Digital Plus 5.1 umgewandelt."
                : "Der Ton wird gerade in Dolby Digital Plus 5.1 umgewandelt. Mit PCM bleibt er ohne Verlust."
        case .heightChannels:
            return "Du hörst Raumklang mit Höhenkanälen, berechnet aus der verlustfreien Spur und nicht wieder komprimiert. "
                + "Für das unveränderte 7.1 schalte die Höhenkanäle aus."
        case nil:
            return ""
        }
    }

    private var upscalingStatus: String {
        if let problem = playback.upscalingProblem { return problem }
        guard let status = engine.activeUpscale else {
            return "Nicht aktiv. HDR und Dolby Vision bleiben immer unverändert, ebenso Videos, "
                + "die schon so groß wie das Display sind."
        }
        if status.disabledReason != nil { return "Abgeschaltet, weil das Gerät nicht hinterherkam." }
        return "\(Self.dimensions(status.sourceSize)) → \(Self.dimensions(status.targetSize))"
            + (status.degraded ? " (vereinfacht)" : "")
    }

    private static func dimensions(_ size: CGSize) -> String {
        "\(Int(size.width))×\(Int(size.height))"
    }
}

extension VideoFormat {
    var title: String {
        switch self {
        case .sdr: "SDR"
        case .hdr10: "HDR10"
        case .hdr10Plus: "HDR10+"
        case .dolbyVision: "Dolby Vision"
        case .hlg: "HLG"
        }
    }
}

extension TrackInfo {
    var audioTitle: String {
        [
            languageTitle, audioFormat, channelTitle,
            LosslessAudio.isLossless(codec: codec, profile: profile) ? "Lossless" : nil,
            isCommentary ? "Kommentar" : nil,
        ]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var subtitleTitle: String {
        [languageTitle, codecTitle, isForced ? "Erzwungen" : nil, isHearingImpaired ? "Für Hörgeschädigte" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var languageTitle: String {
        language.flatMap { Locale.current.localizedString(forLanguageCode: $0) } ?? (name.isEmpty ? "Unbekannt" : name)
    }

    private var audioFormat: String {
        let hasAtmos = isAtmos || trueHDAtmos == .atmos || profile?.contains("Atmos") == true
        switch codec {
        case "truehd": return hasAtmos ? "TrueHD Atmos" : "Dolby TrueHD"
        case "eac3": return hasAtmos ? "Dolby Atmos" : "Dolby Digital+"
        case "ac3": return "Dolby Digital"
        case "dts", "dca": return isDTSX ? "DTS:X" : (profile ?? "DTS")
        default: return codec.uppercased()
        }
    }

    private var channelTitle: String? {
        switch channels {
        case 0: nil
        case 1: "Mono"
        case 2: "Stereo"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(channels) Kanäle"
        }
    }

    private var codecTitle: String {
        switch codec {
        case "subrip", "srt": "SRT"
        case "hdmv_pgs_subtitle", "pgssub": "PGS"
        case "dvd_subtitle", "dvdsub": "DVD"
        case "dvb_subtitle", "dvbsub": "DVB"
        default: codec.uppercased()
        }
    }
}

extension JellyfinStream {
    func displayName(fallback: String) -> String {
        if let displayTitle, !displayTitle.isEmpty { return displayTitle }
        let languageName = language.flatMap { Locale.current.localizedString(forLanguageCode: $0) }
        return [languageName ?? fallback, codec?.uppercased()].compactMap { $0 }.joined(separator: " · ")
    }
}
