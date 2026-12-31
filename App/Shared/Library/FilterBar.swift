import JellyfinKit
import SwiftUI

/// Sortierung und Filter über einer Liste. `more`: weitere Knöpfe am Ende.
struct FilterBar<More: View>: View {
    @Binding var sort: TitleQuery.Sort
    @Binding var isReversed: Bool
    @Binding var filter: TitleFilter
    let choices: FilterChoices
    /// nil: Die Genres stehen schon woanders.
    var genre: Binding<String?>?
    @ViewBuilder let more: More

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10 * Metrics.gapScale) {
                menu(sort.title, isReversed ? "arrow.down" : "arrow.up.arrow.down", "Sortieren", isOn: false) {
                    Picker("Sortieren nach", selection: $sort) { ForEach(TitleQuery.Sort.allCases) { Text($0.title).tag($0) } }
                    Button { isReversed.toggle() } label: { Label("Umgekehrte Reihenfolge", systemImage: isReversed ? "checkmark" : "arrow.up.arrow.down") }
                }
                menu(filter.watched == .all ? "Gesehen?" : filter.watched.title, "eye", "Nach Stand filtern", isOn: filter.watched != .all) {
                    Picker("Stand", selection: $filter.watched) { ForEach(TitleFilter.Watched.allCases) { Text($0.title).tag($0) } }
                }
                // Weiter vorn als die übrigen Filter, sonst läge es auf dem iPhone außerhalb des Bildes.
                if filter.isActive || genre?.wrappedValue != nil {
                    Button {
                        filter = TitleFilter()
                        genre?.wrappedValue = nil
                    } label: { Label("Zurücksetzen", systemImage: "xmark") }
                    .buttonStyle(.themed)
                }
                Button { filter.onlyFavorites.toggle() } label: { Label("Favoriten", systemImage: filter.onlyFavorites ? "heart.fill" : "heart") }
                    .buttonStyle(ThemedButtonStyle(isProminent: filter.onlyFavorites))
                    .accessibilityAddTraits(filter.onlyFavorites ? .isSelected : [])
                if let genre, !choices.genres.isEmpty {
                    menu(genre.wrappedValue ?? "Genre", "theatermasks", "Nach Genre filtern", isOn: genre.wrappedValue != nil) {
                        Picker("Genre", selection: genre) {
                            Text("Alle").tag(String?.none)
                            ForEach(choices.genres, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    }
                }
                if !choices.eras.isEmpty {
                    menu(filter.era?.title ?? "Jahr", "calendar", "Nach Jahr filtern", isOn: filter.era != nil) {
                        Picker("Jahr", selection: $filter.era) {
                            Text("Alle").tag(Era?.none)
                            ForEach(choices.eras) { Text($0.title).tag(Era?.some($0)) }
                        }
                    }
                }
                if !choices.ratings.isEmpty {
                    menu(filter.rating ?? "Altersfreigabe", "person.2", "Nach Altersfreigabe filtern", isOn: filter.rating != nil) {
                        Picker("Altersfreigabe", selection: $filter.rating) {
                            Text("Alle").tag(String?.none)
                            ForEach(choices.ratings, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    }
                }
                more
            }
            .padding(.horizontal)
            .padding(.vertical, 6 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func menu(_ title: String, _ symbol: String, _ purpose: String, isOn: Bool, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) { Label(title, systemImage: symbol) }
            .menuStyle(.button)
            .buttonStyle(ThemedButtonStyle(isProminent: isOn))
            .accessibilityLabel("\(purpose): \(title)")
    }
}

/// Alles mit einem Herz, dazu die Playlists und Sammlungen des Servers.
struct FavoritesView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @State private var model: FavoritesModel?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(model?.shelves ?? []) { ShelfRow(client: client, shelf: $0) }
            }
            .padding(.vertical)
        }
        .themedPage()
        .overlay {
            if let failure = model?.failure, model?.shelves == nil {
                FailureView(message: failure) { Task { await model?.load() } }
            } else if model?.shelves == nil {
                BusyMascot()
            } else if model?.shelves?.isEmpty == true {
                MascotMessage(title: "Noch keine Favoriten", message: "Halte ein Plakat gedrückt oder drück auf der Seite eines Films das Herz.")
            }
        }
        .task(id: app.libraryVersion) {
            let model = model ?? FavoritesModel(client: client)
            self.model = model
            await model.load()
        }
        #if os(iOS)
        .refreshable { await model?.load() }
        #endif
    }
}

/// Was ein langer Druck auf einen Titel anbietet.
struct ItemMenu: View {
    let app: AppModel
    let item: JellyfinItem

    var body: some View {
        if item.isPlayable {
            Button { app.play(item) } label: { Label(item.resumeSeconds > 5 ? "Weiter ab \(item.resumeSeconds.playbackTime)" : "Abspielen", systemImage: "play.fill") }
            if item.resumeSeconds > 5 { Button { app.play(item, fromBeginning: true) } label: { Label("Von vorn", systemImage: "backward.end.fill") } }
        }
        if item.canBePlayed {
            let isPlayed = item.userData?.played == true
            Button { app.setPlayed(!isPlayed, item) } label: { Label(isPlayed ? "Als ungesehen markieren" : "Als gesehen markieren", systemImage: isPlayed ? "eye.slash" : "eye") }
        }
        if item.kind != .other {
            let isFavorite = item.userData?.isFavorite == true
            Button { app.setFavorite(!isFavorite, item) } label: { Label(isFavorite ? "Aus den Favoriten nehmen" : "Zu den Favoriten", systemImage: isFavorite ? "heart.slash" : "heart") }
        }
    }
}

/// Auge und Herz auf der Seite eines Titels.
struct MarkButtons: View {
    let item: JellyfinItem

    @Environment(AppModel.self) private var app

    var body: some View {
        if item.canBePlayed {
            let isPlayed = item.userData?.played == true
            Button { app.setPlayed(!isPlayed, item) } label: { Image(systemName: isPlayed ? "eye.fill" : "eye") }
                .buttonStyle(.themed)
                .accessibilityLabel(isPlayed ? "Als ungesehen markieren" : "Als gesehen markieren")
        }
        let isFavorite = item.userData?.isFavorite == true
        Button { app.setFavorite(!isFavorite, item) } label: { Image(systemName: isFavorite ? "heart.fill" : "heart") }
            .buttonStyle(.themed)
            .accessibilityLabel(isFavorite ? "Aus den Favoriten nehmen" : "Zu den Favoriten")
    }
}
