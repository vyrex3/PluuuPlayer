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

    var body: some View {
        TabView(selection: $selection) {
            Tab("Start", systemImage: "house", value: AppArea.home) {
                page { HomeView(client: client).navigationTitle("Start") }
            }
            Tab("Mediathek", systemImage: "square.grid.2x2", value: AppArea.libraries) {
                page { LibrariesView(client: client).navigationTitle("Mediathek") }
            }
            Tab("Suche", systemImage: "magnifyingglass", value: AppArea.search) {
                page { SearchView(client: client) }
            }
            Tab("Einstellungen", systemImage: "gearshape", value: AppArea.settings) {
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
