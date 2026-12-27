import JellyfinKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if let client = app.client {
                main(client)
            } else {
                LoginView()
            }
        }
        .sheet(item: $app.sourceRequest, onDismiss: { app.startChosenSource() }) { request in
            if let client = app.client { SourcePicker(client: client, request: request) }
        }
        .fullScreenCover(item: $app.playRequest) { request in
            if let client = app.client, let playback = app.playback {
                PlayerScreen(request: request, client: client, playback: playback)
            } else {
                VStack(spacing: 20) {
                    Text("Der Player konnte auf diesem Gerät nicht gestartet werden.")
                    Button("Schließen") { app.playRequest = nil }.buttonStyle(.themedProminent)
                }
            }
        }
    }
}

extension RootView {
    @ViewBuilder
    private func main(_ client: JellyfinClient) -> some View {
        #if DEBUG
        switch Demo.screen {
        case .detail: NavigationStack { ItemDetailView(client: client, item: Demo.movie) }
        case .series: NavigationStack { ItemDetailView(client: client, item: Demo.series) }
        case .search: NavigationStack { SearchView(client: client, term: "Ne") }
        case .design: NavigationStack { DesignView() }
        case .player: NavigationStack { PlayerDesignView() }
        case .sources: SourcePicker(client: client, request: Demo.sourceRequest(client))
        case .trackers: NavigationStack { TrackersView() }
        default: MainView(client: client, selection: Demo.screen?.area ?? .home)
        }
        #else
        MainView(client: client)
        #endif
    }
}

enum AppArea: Hashable {
    case home, libraries, search, settings
}

/// Auf dem iPad erscheinen die Bereiche wahlweise als Seitenleiste, auf dem iPhone als Leiste unten.
struct MainView: View {
    let client: JellyfinClient
    @State var selection = AppArea.home

    @Environment(\.theme) private var theme

    private var symbols: TabSymbols { theme.style.spec.tabs }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Start", systemImage: symbols.home, value: AppArea.home) {
                page { HomeView(client: client).navigationTitle("Start") }
            }
            Tab("Mediathek", systemImage: symbols.libraries, value: AppArea.libraries) {
                page { LibrariesView(client: client).navigationTitle("Mediathek") }
            }
            Tab("Suche", systemImage: symbols.search, value: AppArea.search) {
                page { SearchView(client: client) }
            }
            Tab("Einstellungen", systemImage: symbols.settings, value: AppArea.settings) {
                NavigationStack { SettingsView().navigationTitle("Einstellungen") }
            }
        }
        #if os(iOS)
        .tabViewStyle(.sidebarAdaptable)
        #endif
    }

    private func page(@ViewBuilder content: () -> some View) -> some View {
        NavigationStack {
            content().navigationDestination(for: JellyfinItem.self) { item in
                if item.kind == .collection {
                    ItemGrid(client: client, parent: item).navigationTitle(item.title)
                } else {
                    ItemDetailView(client: client, item: item)
                }
            }
            .navigationDestination(for: JellyfinPerson.self) { PersonView(client: client, person: $0) }
        }
    }
}
