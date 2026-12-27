import JellyfinKit
import SwiftUI

/// Merkt sich die letzten Suchbegriffe auf diesem Gerät.
@MainActor
@Observable
final class SearchHistory {
    private static let key = "recentSearches"

    private(set) var terms = UserDefaults.standard.stringArray(forKey: SearchHistory.key) ?? []

    func add(_ term: String) {
        guard term.count > 1 else { return }
        let others = terms.filter { $0.localizedCaseInsensitiveCompare(term) != .orderedSame }
        terms = Array(([term] + others).prefix(8))
        UserDefaults.standard.set(terms, forKey: Self.key)
    }

    func clear() {
        terms = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }
}

/// Suche in drei Stufen: ohne Eingabe Ideen, beim Tippen Vorschläge, nach dem Absenden alle Treffer.
struct SearchView: View {
    let client: JellyfinClient
    @State var term = ""

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var hits: [JellyfinItem] = []
    /// Eingabe, zu der `hits` gehört.
    @State private var finishedQuery = ""
    @State private var showsAllHits = false
    @State private var ideas: [JellyfinItem] = []
    @State private var failure: String?

    private var query: String { term.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if query.isEmpty {
                    recentSearches
                    ideaGrid
                } else if showsAllHits {
                    grid(hits)
                } else {
                    suggestions
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .themedPage()
        .overlay {
            if let failure, !query.isEmpty {
                FailureView(message: failure) { Task { await search() } }
            } else if !query.isEmpty, finishedQuery == query, hits.isEmpty {
                MascotMessage(title: theme.style.spec.words.empty, message: "Zu „\(query)“ gibt es auf dem Server nichts.")
            }
        }
        .searchable(text: $term, prompt: "Filme, Serien und Folgen")
        .onSubmit(of: .search) { showAll() }
        .onChange(of: term) { showsAllHits = false }
        .task(id: query) { await search() }
        .task { if ideas.isEmpty { ideas = (try? await client.suggestions()) ?? [] } }
        #if os(iOS)
        .navigationTitle("Suche")
        .scrollDismissesKeyboard(.immediately)
        #endif
    }

    // MARK: - Ohne Eingabe

    @ViewBuilder
    private var recentSearches: some View {
        if !app.searches.terms.isEmpty {
            HStack {
                SectionTitle(theme.style.spec.words.recent)
                Spacer()
                Button("Löschen") { withAnimation { app.searches.clear() } }.font(.callout.bold())
            }
            FlowLayout {
                ForEach(app.searches.terms, id: \.self) { recent in
                    Button { term = recent } label: { Label(recent, systemImage: "clock.arrow.circlepath") }
                        .buttonStyle(.themed)
                }
            }
        }
    }

    @ViewBuilder
    private var ideaGrid: some View {
        if !ideas.isEmpty {
            SectionTitle(theme.style.spec.words.ideas)
            grid(ideas)
        }
    }

    private func grid(_ items: [JellyfinItem]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)],
            spacing: Metrics.spacing
        ) {
            ForEach(items) { ItemCard(client: client, item: $0) }
        }
    }

    // MARK: - Vorschläge beim Tippen

    @ViewBuilder
    private var suggestions: some View {
        if !hits.isEmpty {
            VStack(spacing: 0) {
                ForEach(hits.prefix(7)) { item in
                    NavigationLink(value: item) { SuggestionRow(client: client, item: item, query: query) }
                        .buttonStyle(SquishButtonStyle())
                        .simultaneousGesture(TapGesture().onEnded { app.searches.add(item.seriesName ?? item.title) })
                    Rectangle().fill(theme.outline).frame(height: 1).opacity(0.3)
                }
                Button(action: showAll) {
                    Label("Alle Treffer für „\(query)“", systemImage: "magnifyingglass")
                        .font(.system(.callout, weight: .heavy))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SquishButtonStyle())
            }
            .themedPanel()
        } else if finishedQuery != query, failure == nil {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        }
    }

    private func showAll() {
        guard !query.isEmpty else { return }
        app.searches.add(query)
        showsAllHits = true
    }

    private func search() async {
        let query = self.query
        failure = nil
        guard !query.isEmpty else {
            hits = []
            finishedQuery = ""
            return
        }
        // Erst suchen, wenn kurz nichts mehr getippt wurde.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let page = try await client.items(types: ["Movie", "Series", "Episode"], searchTerm: query)
            guard !Task.isCancelled else { return }
            hits = SearchRanking.ranked(page.items, for: query)
            finishedQuery = query
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

private struct SuggestionRow: View {
    let client: JellyfinClient
    let item: JellyfinItem
    let query: String

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            RemoteImage(url: client.imageURL(for: item, shape: .poster, width: 150))
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).stroke(theme.outline, lineWidth: 2) }
            VStack(alignment: .leading, spacing: 3) {
                Text(highlightedTitle).font(.system(.body, weight: .heavy)).lineLimit(2)
                Text(details).font(.caption.weight(.semibold)).opacity(0.75).lineLimit(1)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.black)).opacity(0.6)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    /// Markiert die getippten Buchstaben wie mit einem Textmarker.
    private var highlightedTitle: AttributedString {
        var title = AttributedString(item.title)
        if let match = title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            title[match].backgroundColor = theme.palette.accent.color
            title[match].foregroundColor = theme.palette.accent.text
        }
        return title
    }

    private var details: String {
        let kind = switch item.kind {
        case .series: "Serie"
        case .episode: [item.seriesName, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
        default: "Film"
        }
        return [kind, item.productionYear.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
}
