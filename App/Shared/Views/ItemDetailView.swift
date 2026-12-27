import JellyfinKit
import SwiftUI
import UIKit

struct ItemDetailView: View {
    let client: JellyfinClient
    let item: JellyfinItem

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var details: JellyfinItem?
    @State private var seasons: [JellyfinItem] = []
    @State private var selectedSeason: String?
    @State private var episodes: [JellyfinItem] = []
    @State private var failure: String?

    /// Bis die vollständigen Daten da sind, reicht die Kurzfassung aus der Liste.
    private var shown: JellyfinItem { details ?? item }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                VStack(alignment: .leading, spacing: 20) {
                    stickers
                    if shown.isPlayable { playButtons }
                    if let overview = shown.overview, !overview.isEmpty {
                        Text(overview).frame(maxWidth: .infinity, alignment: .leading).comicPanel()
                    }
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle.fill").comicPanel() }
                    if shown.kind == .series { seriesContent }
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 40)
        }
        .comicPage()
        .ignoresSafeArea(edges: .top)
        .task(id: app.libraryVersion) { await load() }
        .task(id: selectedSeason) { await loadEpisodes() }
        .onChange(of: app.libraryVersion) { Task { await loadEpisodes() } }
    }

    // MARK: - Kopfbereich

    private var header: some View {
        RemoteImage(url: client.backdropURL(for: shown, width: 1920)
            ?? client.imageURL(for: shown, shape: .landscape, width: 1920))
            .frame(height: headerHeight)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    if let series = shown.seriesName {
                        Text([series, shown.episodeLabel].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(.headline, design: .rounded, weight: .heavy))
                    }
                    Text(shown.title)
                        .font(.system(.largeTitle, design: .rounded, weight: .black))
                        .lineLimit(3)
                        .minimumScaleFactor(0.6)
                }
                .comicLettering()
                .padding()
            }
            .overlay(alignment: .bottom) { Rectangle().fill(theme.outline).frame(height: theme.outlineWidth) }
    }

    private var headerHeight: CGFloat {
        #if os(tvOS)
        return 700
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? 480 : 360
        #endif
    }

    private var stickers: some View {
        FlowLayout(spacing: 8) {
            ForEach(facts + (shown.mediaSources?.first.map(MediaBadges.badges) ?? []), id: \.self) { Sticker($0) }
        }
    }

    private var facts: [String] {
        [
            shown.productionYear.map(String.init),
            shown.kind == .series ? nil : shown.runtimeSeconds.map(\.shortDuration),
            shown.officialRating,
            shown.communityRating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) },
        ].compactMap { $0 }
    }

    private var playButtons: some View {
        FlowLayout(spacing: 12) {
            let resume = shown.resumeSeconds
            Button {
                app.play(shown)
            } label: {
                Label(resume > 5 ? "Weiter ab \(resume.playbackTime)" : "Abspielen", systemImage: "play.fill")
            }
            .buttonStyle(.comicProminent)
            if resume > 5 {
                Button("Von vorn") { app.play(shown, fromBeginning: true) }.buttonStyle(.comic)
            }
            let isPlayed = shown.userData?.played == true
            Button {
                Task { await setPlayed(!isPlayed) }
            } label: {
                Image(systemName: isPlayed ? "eye.fill" : "eye")
            }
            .buttonStyle(.comic)
            .accessibilityLabel(isPlayed ? "Als ungesehen markieren" : "Als gesehen markieren")
        }
    }

    // MARK: - Serien

    @ViewBuilder
    private var seriesContent: some View {
        if seasons.count > 1 {
            FlowLayout {
                ForEach(seasons) { season in
                    let isSelected = season.id == selectedSeason
                    Button(season.title) { selectedSeason = season.id }
                        .buttonStyle(ComicButtonStyle(isProminent: isSelected))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Metrics.landscapeWidth * 0.7), spacing: Metrics.spacing, alignment: .top)],
            spacing: Metrics.spacing
        ) {
            ForEach(episodes) { ItemCard(client: client, item: $0, shape: .landscape, isInsideSeries: true) }
        }
    }

    // MARK: - Laden

    private func load() async {
        failure = nil
        do {
            details = try await client.item(item.id)
            guard shown.kind == .series else { return }
            seasons = try await client.seasons(of: item.id)
            if selectedSeason == nil {
                // Mit der ersten Staffel beginnen, in der noch etwas offen ist.
                let open = seasons.first { $0.userData?.played != true && ($0.indexNumber ?? 0) > 0 }
                selectedSeason = (open ?? seasons.first)?.id
            }
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    private func loadEpisodes() async {
        guard let selectedSeason else { return }
        do {
            let loaded = try await client.episodes(of: item.id, seasonId: selectedSeason)
            // Eine langsame Antwort darf die inzwischen gewählte Staffel nicht überschreiben.
            if selectedSeason == self.selectedSeason { episodes = loaded }
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    private func setPlayed(_ played: Bool) async {
        do {
            try await client.setPlayed(played, itemId: item.id)
            app.libraryChanged()
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}
