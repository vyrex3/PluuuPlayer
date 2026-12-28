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
                    versions
                    quality
                    audioQuality
                    buffer
                    upscaling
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

    /// Andere Fassungen desselben Titels, etwa in 4K oder von einer anderen Quelle.
    @ViewBuilder
    private var versions: some View {
        let versions = playback.plan?.versions ?? []
        if versions.count > 1 {
            Section(title: "Version") {
                ForEach(versions, id: \.self) { version in
                    Button { Task { await playback.selectVersion(version.id) } } label: {
                        HStack {
                            VersionRow(version: version)
                            if version.id == playback.plan?.source.id { Image(systemName: "checkmark") }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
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
            row("PCM, ohne Verlust", isSelected: playback.audioOutput.isLossless) { audioSetting(\.isLossless).wrappedValue = true }
            row("Dolby Digital Plus 5.1", isSelected: !playback.audioOutput.isLossless) { audioSetting(\.isLossless).wrappedValue = false }
            Toggle("Höhenkanäle (TrueHD Atmos, DTS:X)", isOn: audioSetting(\.rendersHeightChannels))
        } header: {
            ListNote("DTS und TrueHD umwandeln in")
        } footer: {
            ListNote(losslessStatus)
        }
        .disabled(isTranscoding)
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
            LabeledContent("Quelle", value: sourceTitle)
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

    private var sourceTitle: String {
        switch playback.active?.method {
        case .remote: "Original, direkt"
        case .server: "Original vom Server"
        case .transcode: "Vom Server umgewandelt"
        case .local: "Auf diesem Gerät"
        case nil: "–"
        }
    }

    /// Schaltet sofort um und merkt sich die Wahl für den nächsten Film.
    private func audioSetting(_ setting: WritableKeyPath<AudioOutput, Bool>) -> Binding<Bool> {
        Binding {
            playback.audioOutput[keyPath: setting]
        } set: { isOn in
            var output = playback.audioOutput
            output[keyPath: setting] = isOn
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
            return "Der Ton wird gerade in Dolby Digital Plus 5.1 umgewandelt. Mit PCM bleibt er ohne Verlust."
        case .heightChannels:
            return "Du hörst Raumklang mit Höhenkanälen, berechnet aus der verlustfreien Spur. "
                + "Für das unveränderte 7.1 schalte die Höhenkanäle aus."
        case nil:
            return ""
        }
    }

    private var upscalingStatus: String {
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
