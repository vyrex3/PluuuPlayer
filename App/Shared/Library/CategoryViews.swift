import JellyfinKit
import SwiftUI

/// Eine Kategorie als ganze Seite: oben Reihen, darunter alle Titel mit Genre und Sortierung.
struct CategoryPage: View {
    let client: JellyfinClient
    let category: Category

    @Environment(AppModel.self) private var app

    var body: some View {
        if category == .live {
            LiveTVView(client: client, model: app.live(for: client))
        } else if category == .favorites {
            FavoritesView(client: client)
        } else {
            TitlesPage(client: client, model: app.model(for: category, client: client))
        }
    }
}

private struct TitlesPage: View {
    let client: JellyfinClient
    @Bindable var model: CategoryModel

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                filterBar
                if model.genre == nil, !model.filter.isActive {
                    ForEach(model.shelves) { ShelfRow(client: client, shelf: $0) }
                }
                SectionTitle(model.genre ?? "Alle \(model.category.title)").padding(.horizontal)
                grid
                if !model.isFinished, model.failure == nil {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
                if let failure = model.failure {
                    FailureView(message: failure) { model.loadMore() }.frame(maxWidth: .infinity)
                } else if model.isFinished, model.items.isEmpty {
                    MascotMessage(title: theme.style.spec.words.empty, message: emptyMessage).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical)
        }
        .themedPage()
        .task(id: app.libraryVersion) { await model.open(version: app.libraryVersion) }
        #if os(iOS)
        .refreshable { await model.reload() }
        #endif
    }

    private var emptyMessage: String {
        if model.filter.isActive { return "Dazu passt hier nichts. Mit „Zurücksetzen“ siehst du wieder alles." }
        return model.category == .anime
            ? "Die App erkennt Anime am Genre oder Schlagwort „Anime“ oder an einer Mediathek mit „Anime“ im Namen."
            : "Hier gibt es auf dem Server noch nichts."
    }

    @ViewBuilder
    private var filterBar: some View {
        FilterBar(sort: $model.sort, isReversed: $model.isReversed, filter: $model.filter, choices: model.choices) {
            Button { app.search(in: model.category) } label: { Label("Suchen", systemImage: "magnifyingglass") }.buttonStyle(.themed)
                .accessibilityLabel("In \(model.category.title) suchen")
            if model.category == .movies || model.category == .series { ShuffleButton(parentId: nil, types: [model.category == .series ? "Episode" : "Movie"]) }
        }
        ScrollView(.horizontal) {
            HStack(spacing: 10 * Metrics.gapScale) {
                chip("Alle", nil)
                ForEach(model.genres, id: \.self) { chip($0, $0) }
            }
            .padding(.horizontal)
            .padding(.vertical, 6 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func chip(_ title: String, _ genre: String?) -> some View {
        Button(title) { model.genre = genre }
            .buttonStyle(ThemedButtonStyle(isProminent: model.genre == genre))
            .accessibilityAddTraits(model.genre == genre ? .isSelected : [])
    }

    private var grid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)],
            spacing: Metrics.spacing
        ) {
            ForEach(model.items) { item in
                ItemCard(client: client, item: item)
                    .onAppear {
                        // Schon vor dem Ende nachladen, dann merkt man beim Scrollen nichts davon.
                        if model.items.suffix(18).contains(where: { $0.id == item.id }) { model.loadMore() }
                    }
            }
        }
        .padding(.horizontal)
    }
}

struct ShelfRow: View {
    let client: JellyfinClient
    let shelf: Shelf

    @Environment(\.theme) private var theme

    var body: some View {
        ItemRow(
            client: client, title: shelf.title(theme.style.spec.words), items: shelf.items,
            shape: shelf.isWide ? .landscape : .poster
        )
    }
}

/// Mediathek auf dem iPhone: oben die Kategorien, darunter ihr Inhalt.
struct LibraryHub: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let category = app.hubCategory {
                CategoryPage(client: client, category: category)
            } else {
                LibrariesView(client: client)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { switcher }
    }

    private var switcher: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Category.allCases) { button($0.title, $0.symbol, $0) }
                    button("Ordner", "folder.fill", nil)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(app.hubCategory, anchor: .center) }
            .onChange(of: app.hubCategory) { _, new in withAnimation { proxy.scrollTo(new, anchor: .center) } }
        }
        .background(.ultraThinMaterial)
    }

    private func button(_ title: String, _ symbol: String, _ category: Category?) -> some View {
        Button { app.hubCategory = category } label: { Label(title, systemImage: symbol) }
            .buttonStyle(ThemedButtonStyle(isProminent: app.hubCategory == category))
            .accessibilityAddTraits(app.hubCategory == category ? .isSelected : [])
            .id(category)
    }
}

/// Vier Kategorien als große Knöpfe auf der Startseite.
struct CategoryTiles: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(Category.allCases.filter { $0 != .favorites }.enumerated()), id: \.element) { index, category in
                Button { app.open(category) } label: {
                    VStack(spacing: 7) {
                        Image(systemName: category.symbol).font(.title2.weight(.bold)).frame(height: 28)
                            .foregroundStyle(theme.palette.accent.color)
                        Text(category.title).font(.system(.caption, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(theme.palette.surface.text)
                    .frame(maxWidth: .infinity, minHeight: 76)
                    .background(theme.palette.surface.color)
                    .themedFrame(cornerRadius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SquishButtonStyle())
                .entering(index)
            }
        }
        .padding(.horizontal)
    }
}
