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

/// Raster mit allen Titeln einer Mediathek, Sammlung oder Wiedergabeliste. Lädt beim Scrollen nach.
struct ItemGrid: View {
    let client: JellyfinClient
    @State private var model: FolderModel

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    init(client: JellyfinClient, parent: JellyfinItem) {
        self.client = client
        _model = State(initialValue: FolderModel(client: client, parent: parent))
    }

    private var parent: JellyfinItem { model.parent }
    /// Sammlungen und Wiedergabelisten spielt man als Ganzes, Mediatheken nicht.
    private var isList: Bool { parent.isPlaylist || parent.type == "BoxSet" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Erst mit den Titeln, sonst stünde die Auswahl am Apple TV auf dem Herz.
                if isList, !model.items.isEmpty || model.isFinished || model.isFiltered { listButtons }
                if !parent.isPlaylist, !model.items.isEmpty || model.isFiltered {
                    FilterBar(sort: $model.sort, isReversed: $model.isReversed, filter: $model.filter, choices: model.choices, genre: $model.genre) {
                        if !isList { ShuffleButton(parentId: parent.id, types: ["Movie", "Episode", "Video"]) }
                    }
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)],
                    spacing: Metrics.spacing
                ) {
                    ForEach(model.items) { item in
                        ItemCard(client: client, item: item)
                            .onAppear { if item.id == model.items.last?.id { model.loadMore() } }
                    }
                }
                .padding(.horizontal)
                if let failure = model.failure, !model.items.isEmpty {
                    FailureView(message: failure) { model.loadMore() }.frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical)
        }
        .themedPage()
        .overlay {
            if let failure = model.failure, model.items.isEmpty {
                FailureView(message: failure) { model.loadMore() }
            } else if model.items.isEmpty, !model.isFinished {
                BusyMascot()
            } else if model.items.isEmpty {
                MascotMessage(title: theme.style.spec.words.empty, message: model.isFiltered ? "Dazu passt hier nichts. Mit „Zurücksetzen“ siehst du wieder alles." : nil)
            }
        }
        .task(id: app.libraryVersion) { await model.open() }
    }

    private var listButtons: some View {
        FlowLayout(spacing: 12 * Metrics.gapScale) {
            let playable = model.items.filter(\.isPlayable)
            if !playable.isEmpty {
                Button { app.playAll(playable) } label: { Label("Alle abspielen", systemImage: "play.fill") }.buttonStyle(.themedProminent)
                Button { app.playAll(playable.shuffled()) } label: { Label("Zufällig", systemImage: "shuffle") }.buttonStyle(.themed)
            }
            MarkButtons(item: parent)
        }
        .padding(.horizontal)
    }
}
