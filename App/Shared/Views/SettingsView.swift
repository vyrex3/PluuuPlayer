import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var asksSignOut = false

    private static let languages = ["de", "en", "fr", "es", "it", "ja", "ko", "tr", "pl", "ru"]

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                NavigationLink { DesignView() } label: {
                    Label("Aussehen", systemImage: "paintpalette.fill").font(.headline)
                }
                NavigationLink { MascotDesignView() } label: {
                    Label("Deine Figur", systemImage: "face.smiling.inverse").font(.headline)
                }
                NavigationLink { PlayerDesignView() } label: {
                    Label("Player gestalten", systemImage: "play.rectangle.fill").font(.headline)
                }
            } footer: {
                ListNote("Stil, Farben und Knöpfe für die App und den Player selbst gestalten und die Figur anziehen.")
            }
            .themedRows()

            Section {
                Picker("Quelle wählen", selection: $settings.values.sourceChoice) {
                    ForEach(SourceChoice.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                ListNote("Vor dem Abspielen")
            } footer: {
                ListNote("Fragt nach, welche Fassung eines Films laufen soll, zum Beispiel 4K oder 1080p.")
            }
            .themedRows()

            Section {
                Picker("Hochskalierung", selection: $settings.values.upscaling) {
                    ForEach(Upscaling.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Anime automatisch erkennen", isOn: $settings.values.detectsAnime)
            } header: {
                ListNote("Bild")
            } footer: {
                ListNote("""
                Rechnet niedrig aufgelöste Videos auf die Auflösung des Displays hoch. Braucht iOS oder tvOS 26 \
                und mehr Akku. HDR und Dolby Vision bleiben immer unverändert.
                """)
            }
            .themedRows()

            Section {
                Toggle("Lossless", isOn: $settings.values.audioOutput.isLossless)
                Toggle(
                    "Höhenkanäle (TrueHD Atmos, DTS:X)",
                    isOn: $settings.values.audioOutput.rendersHeightChannels
                )
                languagePicker("Sprache", none: "Standard der Datei", selection: $settings.values.audioLanguage)
            } header: {
                ListNote("Ton")
            } footer: {
                ListNote("""
                Lossless gibt TrueHD, DTS-HD MA, FLAC und PCM ohne Qualitätsverlust aus. Am Apple TV braucht das \
                einen Receiver oder eine Soundbar an HDMI oder eARC, sonst kommt nur Stereo an. Über Bluetooth \
                wird jeder Ton komprimiert übertragen.

                Höhenkanäle brauchen iOS oder tvOS 26 und haben bei Atmos und DTS:X Vorrang vor Lossless.
                """)
            }
            .themedRows()

            Section(title: "Untertitel und Wiedergabe") {
                languagePicker("Untertitel", none: "Aus", selection: $settings.values.subtitleLanguage)
                Toggle("Nächste Folge automatisch abspielen", isOn: $settings.values.playsNextEpisode)
            }
            .themedRows()

            #if os(iOS)
            Section {
                Picker("Qualität", selection: $settings.values.downloadQuality) {
                    ForEach(DownloadQuality.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Nur im WLAN laden", isOn: $settings.values.downloadsOnlyOnWifi)
            } header: {
                ListNote("Downloads")
            } footer: {
                ListNote("Ganze Staffeln lädt die App ohne Nachfrage, bei „Jedes Mal fragen“ dann bis 1080p. Eine geänderte WLAN-Einstellung gilt für neue Downloads.")
            }
            .themedRows()
            #endif

            Section {
                NavigationLink { TrackersView() } label: {
                    Label("Tracker", systemImage: "list.bullet.clipboard.fill").font(.headline)
                }
            } footer: {
                ListNote("Bei Trakt, Simkl, WeTrakr, AniList und MyAnimeList anmelden.")
            }
            .themedRows()

            Section(title: "Konto") {
                LabeledContent("Server", value: app.serverName)
                LabeledContent("Benutzer", value: app.client?.credentials?.userName ?? "")
                Button("Abmelden", role: .destructive) { asksSignOut = true }
            }
            .themedRows()

            Section {
                NavigationLink("Open-Source-Lizenzen") { LicensesView() }
            }
            .themedRows()
        }
        .themedPage()
        .confirmationDialog("Von diesem Server abmelden?", isPresented: $asksSignOut, titleVisibility: .visible) {
            Button("Abmelden", role: .destructive) { app.signOut() }
        }
    }

    private func languagePicker(_ title: String, none: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text(none).tag("")
            ForEach(Self.languages, id: \.self) { code in
                Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
            }
        }
    }
}

/// Hinweise zu den eingebundenen Bibliotheken. Vor einer Veröffentlichung gehören hier auch die
/// vollständigen Lizenztexte hinein, siehe README.
private struct LicensesView: View {
    private struct Component: Identifiable {
        let name: String
        let license: String
        let source: String
        var id: String { name }
    }

    private let components = [
        Component(
            name: "AetherEngine 7.87.0", license: "LGPL-3.0 mit App-Store-Ausnahme, © 2026 Vincent Herbst",
            source: "github.com/superuser404notfound/AetherEngine/tree/7.87.0"
        ),
        Component(
            name: "FFmpeg", license: "LGPL-2.1 oder neuer",
            source: "github.com/superuser404notfound/FFmpegBuild"
        ),
        Component(name: "dav1d", license: "BSD-2-Clause", source: "code.videolan.org/videolan/dav1d"),
        Component(name: "zimg", license: "WTFPL", source: "github.com/sekrit-twc/zimg"),
        Component(name: "libzvbi", license: "LGPL-2.0 oder neuer", source: "github.com/zapping-vbi/zvbi"),
        Component(name: "libdovi", license: "MIT, © quietvoid", source: "github.com/quietvoid/dovi_tool"),
        Component(
            name: "LibTrueHD", license: "MIT und Apache-2.0",
            source: "github.com/superuser404notfound/LibTrueHD"
        ),
        Component(name: "Anime4K", license: "MIT, © 2019–2021 bloc97", source: "github.com/bloc97/Anime4K"),
    ]

    var body: some View {
        List(components) { component in
            VStack(alignment: .leading, spacing: 4) {
                Text(component.name).font(.headline)
                Text(component.license)
                Text(component.source).font(.caption).foregroundStyle(.secondary)
            }
            .themedRows()
            #if os(tvOS)
            .focusable()
            #endif
        }
        .themedPage()
        .navigationTitle("Lizenzen")
    }
}
