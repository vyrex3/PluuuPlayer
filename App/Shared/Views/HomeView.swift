import JellyfinKit
import SwiftUI

struct HomeView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @State private var rows: [Row]?
    @State private var failure: String?

    private struct Row: Identifiable {
        let id: String
        let title: String
        let items: [JellyfinItem]
        var shape = JellyfinClient.ImageShape.poster
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                ForEach(rows ?? []) { row in
                    ItemRow(client: client, title: row.title, items: row.items, shape: row.shape)
                }
            }
            .padding(.vertical)
        }
        .overlay {
            if let failure, rows == nil {
                FailureView(message: failure) { Task { await load() } }
            } else if rows == nil {
                ProgressView()
            } else if rows?.isEmpty == true {
                ContentUnavailableView("Noch keine Filme oder Serien", systemImage: "film")
            }
        }
        .task(id: app.libraryVersion) { await load() }
        #if os(iOS)
        .refreshable { await load() }
        #endif
    }

    private func load() async {
        failure = nil
        do {
            async let resume = client.resumeItems()
            async let nextUp = client.nextUp()
            let libraries = try await client.libraries().filter(\.isVideoLibrary)
            var result = [
                Row(id: "resume", title: "Weiterschauen", items: try await resume, shape: .landscape),
                Row(id: "nextUp", title: "Als Nächstes", items: try await nextUp, shape: .landscape),
            ]
            for library in libraries {
                // Eine Mediathek ohne Zugriff soll nicht die ganze Startseite verhindern.
                let latest = (try? await client.latest(in: library.id)) ?? []
                result.append(Row(id: library.id, title: "Neu in \(library.title)", items: latest))
            }
            try Task.checkCancellation()
            rows = result.filter { !$0.items.isEmpty }
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

extension JellyfinItem {
    /// Musik, Bücher und Live-TV zeigt die App nicht an. Gemischte Mediatheken haben keinen Typ.
    var isVideoLibrary: Bool {
        switch collectionType ?? "" {
        case "", "unknown", "movies", "tvshows", "homevideos", "musicvideos", "boxsets", "folders": true
        default: false
        }
    }
}
