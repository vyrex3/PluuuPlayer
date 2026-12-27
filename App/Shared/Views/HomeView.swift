import JellyfinKit
import SwiftUI

struct HomeView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @State private var rows: [Row]?
    @State private var isComplete = false
    @State private var failure: String?

    private struct Row: Identifiable, Sendable {
        let id: String
        let title: String
        let items: [JellyfinItem]
        var shape = JellyfinClient.ImageShape.poster
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(rows ?? []) { row in
                    ItemRow(client: client, title: row.title, items: row.items, shape: row.shape)
                }
                if rows != nil, !isComplete {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.vertical)
        }
        .themedPage()
        .overlay {
            if let failure, rows == nil {
                FailureView(message: failure) { Task { await load() } }
            } else if rows == nil {
                ProgressView().controlSize(.large)
            } else if isComplete, rows?.isEmpty == true {
                MascotMessage(title: "Noch nichts da", message: "Auf dem Server gibt es noch keine Filme oder Serien.")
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
            let top = [
                Row(id: "resume", title: "Weiterschauen", items: try await resume, shape: .landscape),
                Row(id: "nextUp", title: "Als Nächstes", items: try await nextUp, shape: .landscape),
            ].filter { !$0.items.isEmpty }

            // Beim ersten Öffnen erscheint jede Reihe, sobald sie da ist. Beim Auffrischen bleibt die alte
            // Seite stehen, bis alles geladen ist, damit nichts springt.
            let isFirstLoad = rows == nil
            if isFirstLoad { rows = top }

            var loaded: [Int: Row] = [:]
            await withTaskGroup(of: (Int, Row).self) { group in
                for (index, library) in libraries.enumerated() {
                    group.addTask { [client] in (index, await Self.row(for: library, client: client)) }
                }
                for await (index, row) in group where !row.items.isEmpty {
                    loaded[index] = row
                    if isFirstLoad { rows = top + loaded.sorted { $0.key < $1.key }.map(\.value) }
                }
            }
            try Task.checkCancellation()
            rows = top + loaded.sorted { $0.key < $1.key }.map(\.value)
            isComplete = true
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    /// Mediatheken aus Plugins kennen oft kein „Neu hinzugefügt". Dann zeigt die Reihe ihre ersten Titel.
    private nonisolated static func row(for library: JellyfinItem, client: JellyfinClient) async -> Row {
        if let latest = try? await client.latest(in: library.id), !latest.isEmpty {
            return Row(id: library.id, title: "Neu in \(library.title)", items: latest)
        }
        let titles = (try? await client.titles(in: library, limit: 20))?.items ?? []
        return Row(id: library.id, title: library.title, items: titles)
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
