import JellyfinKit
import SwiftUI

struct LibrariesView: View {
    let client: JellyfinClient

    @State private var libraries: [JellyfinItem]?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Layout.landscapeWidth * 0.7), spacing: Layout.spacing)],
                spacing: Layout.spacing
            ) {
                ForEach(libraries ?? []) { ItemCard(client: client, item: $0, shape: .landscape) }
            }
            .padding()
        }
        .overlay {
            if let failure {
                FailureView(message: failure) { Task { await load() } }
            } else if libraries == nil {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func load() async {
        failure = nil
        do {
            libraries = try await client.libraries().filter(\.isVideoLibrary)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

/// Raster mit allen Titeln einer Mediathek oder Sammlung. Lädt beim Scrollen nach.
struct ItemGrid: View {
    let client: JellyfinClient
    let parent: JellyfinItem

    @State private var items: [JellyfinItem] = []
    @State private var total: Int?
    @State private var isLoading = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Layout.posterWidth * 0.85), spacing: Layout.spacing)],
                spacing: Layout.spacing
            ) {
                ForEach(items) { item in
                    ItemCard(client: client, item: item)
                        .onAppear {
                            if item.id == items.last?.id { Task { await loadMore() } }
                        }
                }
            }
            .padding()
        }
        .overlay {
            if let failure, items.isEmpty {
                FailureView(message: failure) { Task { await loadMore() } }
            } else if total == nil {
                ProgressView()
            } else if items.isEmpty {
                ContentUnavailableView("Hier ist noch nichts", systemImage: "film")
            }
        }
        .task { if items.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard !isLoading, items.count < (total ?? .max) else { return }
        isLoading = true
        failure = nil
        defer { isLoading = false }
        do {
            let types: [String] = switch parent.collectionType ?? "" {
            case "movies": ["Movie"]
            case "tvshows": ["Series"]
            default: []
            }
            let page = try await client.items(
                in: parent.id, types: types, recursive: !types.isEmpty, startIndex: items.count
            )
            // Ändert sich die Mediathek beim Blättern, kann ein Titel doppelt kommen.
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            total = page.items.isEmpty ? items.count : page.totalRecordCount ?? .max
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

struct SearchView: View {
    let client: JellyfinClient

    @State private var term = ""
    @State private var results: [JellyfinItem] = []
    @State private var finishedTerm = ""

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Layout.posterWidth * 0.85), spacing: Layout.spacing)],
                spacing: Layout.spacing
            ) {
                ForEach(results) { ItemCard(client: client, item: $0) }
            }
            .padding()
        }
        .overlay {
            if results.isEmpty, !finishedTerm.isEmpty { ContentUnavailableView.search(text: finishedTerm) }
        }
        .searchable(text: $term, prompt: "Filme, Serien und Folgen")
        .task(id: term) { await search() }
        #if os(iOS)
        .navigationTitle("Suche")
        #endif
    }

    private func search() async {
        let query = term.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            results = []
            finishedTerm = ""
            return
        }
        // Erst suchen, wenn kurz nichts mehr getippt wurde.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let page = try? await client.items(types: ["Movie", "Series", "Episode"], searchTerm: query)
        guard !Task.isCancelled else { return }
        results = page?.items ?? []
        finishedTerm = query
    }
}
