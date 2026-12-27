import JellyfinKit
import SwiftUI
import UIKit

struct ItemDetailView: View {
    let client: JellyfinClient
    let item: JellyfinItem

    @Environment(AppModel.self) private var app
    @State private var details: JellyfinItem?
    @State private var seasons: [JellyfinItem] = []
    @State private var selectedSeason: String?
    @State private var episodes: [JellyfinItem] = []
    @State private var failure: String?

    /// Bis die vollständigen Daten da sind, reicht die Kurzfassung aus der Liste.
    private var shown: JellyfinItem { details ?? item }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                VStack(alignment: .leading, spacing: 16) {
                    if shown.isPlayable { playButtons }
                    if let overview = shown.overview { Text(overview).frame(maxWidth: 800, alignment: .leading) }
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                .padding(.horizontal)
                if shown.kind == .series { seriesContent }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .task(id: app.libraryVersion) { await load() }
        .task(id: selectedSeason) { await loadEpisodes() }
        .onChange(of: app.libraryVersion) { Task { await loadEpisodes() } }
    }

    // MARK: - Kopfbereich

    private var header: some View {
        RemoteImage(url: client.backdropURL(for: shown, width: 1920)
            ?? client.imageURL(for: shown, shape: .landscape, width: 1920))
            .frame(maxWidth: .infinity)
            .frame(height: headerHeight)
            .clipped()
            .overlay { LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    if let series = shown.seriesName {
                        Text([series, shown.episodeLabel].compactMap { $0 }.joined(separator: " · "))
                            .font(.headline).foregroundStyle(.secondary)
                    }
                    Text(shown.title).font(.largeTitle.bold())
                    Text(facts.joined(separator: "  ·  ")).font(.subheadline).foregroundStyle(.secondary)
                    badges
                }
                .padding()
            }
    }

    private var headerHeight: CGFloat {
        #if os(tvOS)
        return 700
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? 480 : 360
        #endif
    }

    private var facts: [String] {
        [
            shown.productionYear.map(String.init),
            shown.runtimeSeconds.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) },
            shown.officialRating,
            shown.communityRating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) },
        ].compactMap { $0 }
    }

    private var badges: some View {
        HStack(spacing: 8) {
            ForEach(shown.mediaSources?.first.map(MediaBadges.badges) ?? [], id: \.self) { badge in
                Text(badge)
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay { RoundedRectangle(cornerRadius: 5).stroke(.secondary) }
            }
        }
    }

    private var playButtons: some View {
        HStack(spacing: 16) {
            let resume = shown.resumeSeconds
            Button {
                app.play(shown)
            } label: {
                Label(resume > 5 ? "Weiter ab \(resume.playbackTime)" : "Abspielen", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            if resume > 5 {
                Button("Von vorn") { app.play(shown, fromBeginning: true) }.buttonStyle(.bordered)
            }
            let isPlayed = shown.userData?.played == true
            Button {
                Task { await setPlayed(!isPlayed) }
            } label: {
                Image(systemName: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(isPlayed ? "Als ungesehen markieren" : "Als gesehen markieren")
        }
    }

    // MARK: - Serien

    @ViewBuilder
    private var seriesContent: some View {
        if seasons.count > 1 {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(seasons) { season in
                        Button(season.title) { selectedSeason = season.id }
                            .buttonStyle(.bordered)
                            .tint(season.id == selectedSeason ? Color.accentColor : Color.gray)
                            .accessibilityAddTraits(season.id == selectedSeason ? .isSelected : [])
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Layout.landscapeWidth * 0.75), spacing: Layout.spacing, alignment: .top)],
            spacing: Layout.spacing
        ) {
            ForEach(episodes) { ItemCard(client: client, item: $0, shape: .landscape) }
        }
        .padding(.horizontal)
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
