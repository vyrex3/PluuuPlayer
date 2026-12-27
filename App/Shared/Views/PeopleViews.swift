import JellyfinKit
import SwiftUI

/// Waagerechte Reihe mit den Schauspielern eines Titels.
struct CastRow: View {
    let client: JellyfinClient
    let people: [JellyfinPerson]
    /// nil: Überschrift des Stils, zum Beispiel „Besetzung".
    var title: String?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title ?? theme.style.spec.words.cast)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    // Wer zwei Rollen spielt, kommt doppelt vor. Die Position macht jeden Eintrag eindeutig.
                    ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                        PersonCard(client: client, person: person)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

private struct PersonCard: View {
    let client: JellyfinClient
    let person: JellyfinPerson

    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: person) {
            VStack(spacing: 6) {
                portrait
                Text(person.name ?? "").font(.system(.caption, weight: .heavy))
                if let role = person.role, !role.isEmpty {
                    Text(role).font(.system(.caption2, weight: .semibold)).opacity(0.75)
                }
            }
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .foregroundStyle(theme.palette.background.text)
            .frame(width: Metrics.personWidth + 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityElement(children: .combine)
    }

    private var portrait: some View {
        ZStack {
            if let url = client.imageURL(for: person, width: Int(Metrics.personWidth) * Metrics.imageScale) {
                RemoteImage(url: url)
            } else {
                theme.palette.surface.color
                Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(theme.palette.accent.color)
            }
        }
        .frame(width: Metrics.personWidth, height: Metrics.personWidth)
        .clipShape(Circle())
        .overlay { Circle().stroke(theme.style.spec.frame == .comic ? theme.outline : theme.palette.accent.color, lineWidth: theme.hasThickOutlines ? 3 : 1.5) }
    }
}

/// Alles auf dem Server, in dem jemand mitspielt.
struct PersonView: View {
    let client: JellyfinClient
    let person: JellyfinPerson

    @State private var titles: [JellyfinItem]?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Metrics.posterWidth * 0.85), spacing: Metrics.spacing)],
                spacing: Metrics.spacing
            ) {
                ForEach(titles ?? []) { ItemCard(client: client, item: $0) }
            }
            .padding()
        }
        .themedPage()
        .overlay {
            if let failure {
                FailureView(message: failure) { Task { await load() } }
            } else if titles == nil {
                ProgressView().controlSize(.large)
            } else if titles?.isEmpty == true {
                MascotMessage(title: "Nichts gefunden", message: "Auf dem Server gibt es nichts weiter mit \(person.name ?? "dieser Person").")
            }
        }
        .navigationTitle(person.name ?? "Person")
        .task { if titles == nil { await load() } }
    }

    private func load() async {
        failure = nil
        do {
            titles = try await client.titles(with: person)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}
