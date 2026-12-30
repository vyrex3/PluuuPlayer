import JellyfinKit
import SwiftUI

struct LibrariesView: View {
    let client: JellyfinClient

    @State private var libraries: [JellyfinItem]?
    @State private var posters: [String: [JellyfinItem]] = [:]
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Metrics.landscapeWidth * 0.7), spacing: Metrics.spacing)],
                spacing: Metrics.spacing + 4
            ) {
                ForEach(Array((libraries ?? []).enumerated()), id: \.element.id) { index, library in
                    LibraryCard(client: client, library: library, posters: posters[library.id], colorIndex: index)
                        .task { await loadPosters(for: library) }
                }
            }
            .padding()
        }
        .themedPage()
        .overlay {
            if let failure {
                FailureView(message: failure) { Task { await load() } }
            } else if libraries == nil {
                BusyMascot()
            }
        }
        .task { if libraries == nil { await load() } }
        #if os(iOS)
        .refreshable { await load() }
        #endif
    }

    private func load() async {
        failure = nil
        do {
            libraries = try await client.libraries().filter(\.isVideoLibrary)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    /// Hat eine Mediathek kein eigenes Bild, zeigt ihre Kachel Plakate daraus.
    private func loadPosters(for library: JellyfinItem) async {
        guard posters[library.id] == nil, client.imageURL(for: library, shape: .landscape, width: 1) == nil else { return }
        let page = try? await client.titles(in: library, limit: 8)
        guard !Task.isCancelled else { return }
        posters[library.id] = (page?.items ?? []).filter { client.imageURL(for: $0, shape: .poster, width: 1) != nil }
    }
}

private struct LibraryCard: View {
    let client: JellyfinClient
    let library: JellyfinItem
    /// nil, solange noch geladen wird.
    let posters: [JellyfinItem]?
    let colorIndex: Int

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: library) {
                Color.clear
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        if let url = client.imageURL(for: library, shape: .landscape, width: 700) {
                            RemoteImage(url: url)
                        } else {
                            GeometryReader { fan(in: $0.size) }
                        }
                    }
                    .themedFrame()
                    .contentShape(Rectangle())
            }
            .cardButtonStyle()
            .accessibilityLabel(library.title)

            CardCaption(title: library.title)
        }
    }

    /// Bis zu drei Plakate, aufgefächert wie Spielkarten.
    private func fan(in size: CGSize) -> some View {
        let shown = Array((posters ?? []).prefix(3))
        let height = size.height * 0.88
        return ZStack {
            background
            if shown.isEmpty {
                ThemedFigure().padding(10).opacity(posters == nil ? 0.4 : 1)
            }
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                let position = CGFloat(index) - CGFloat(shown.count - 1) / 2
                RemoteImage(url: client.imageURL(for: item, shape: .poster, width: 300))
                    .frame(width: height * 2 / 3, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).stroke(theme.outline, lineWidth: 2) }
                    .rotationEffect(.degrees(Double(position) * 11))
                    .offset(x: position * height * 0.5, y: size.height * (0.12 + 0.05 * abs(position)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var background: Color {
        let palette = theme.palette
        return [palette.highlight, palette.accent, palette.surface][colorIndex % 3].color
    }
}

/// Raster mit allen Titeln einer Mediathek oder Sammlung. Lädt beim Scrollen nach.
struct ItemGrid: View {
    let client: JellyfinClient
    let parent: JellyfinItem

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var items: [JellyfinItem] = []
    @State private var total: Int?
    @State private var isLoading = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            if !items.isEmpty {
                ShuffleButton(parentId: parent.id, types: ["Movie", "Episode", "Video"]).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.top)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)],
                spacing: Metrics.spacing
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
        .themedPage()
        .overlay {
            if let failure, items.isEmpty {
                FailureView(message: failure) { Task { await loadMore() } }
            } else if total == nil {
                BusyMascot()
            } else if items.isEmpty {
                MascotMessage(title: theme.style.spec.words.empty)
            }
        }
        .task(id: app.libraryVersion) {
            // Nach dem Anschauen stimmen die Häkchen wieder.
            if items.isEmpty { await loadMore() } else if let states = try? await client.states(of: items.map(\.id)) { items.apply(states) }
        }
    }

    private func loadMore() async {
        guard !isLoading, items.count < (total ?? .max) else { return }
        isLoading = true
        failure = nil
        defer { isLoading = false }
        do {
            let page = try await client.titles(in: parent, startIndex: items.count)
            // Ändert sich die Mediathek beim Blättern, kann ein Titel doppelt kommen.
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            total = page.items.isEmpty ? items.count : page.totalRecordCount ?? .max
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}
