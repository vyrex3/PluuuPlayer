import JellyfinKit
import SwiftUI

/// Maße, die sich zwischen Sofa und Hand unterscheiden.
enum Metrics {
    #if os(tvOS)
    static let posterWidth: CGFloat = 220
    static let landscapeWidth: CGFloat = 400
    static let spacing: CGFloat = 40
    static let imageScale = 2
    #else
    static let posterWidth: CGFloat = 120
    static let landscapeWidth: CGFloat = 220
    static let spacing: CGFloat = 18
    static let imageScale = 3
    #endif
}

/// Kachel mit Bild, Titel und Fortschritt. Führt zur Detailseite.
struct ItemCard: View {
    let client: JellyfinClient
    let item: JellyfinItem
    var shape = JellyfinClient.ImageShape.poster
    /// nil: füllt die Spalte eines Rasters.
    var width: CGFloat?
    /// Auf der Seite einer Serie steht der Name der Folge vorn, sonst der Name der Serie.
    var isInsideSeries = false

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: item) {
                RemoteImage(url: client.imageURL(for: item, shape: shape, width: imageWidth))
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay(alignment: .bottom) { progress }
                    .overlay(alignment: .topTrailing) { playedMark }
                    .comicFrame()
                    .contentShape(Rectangle())
            }
            .cardButtonStyle()
            .accessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))

            CardCaption(title: title, subtitle: subtitle)
        }
        .frame(width: width)
    }

    private var aspectRatio: CGFloat { shape == .poster ? 2.0 / 3.0 : 16.0 / 9.0 }

    private var imageWidth: Int {
        Int(width ?? (shape == .poster ? Metrics.posterWidth : Metrics.landscapeWidth) * 1.4) * Metrics.imageScale
    }

    private var title: String {
        guard item.kind == .episode else { return item.title }
        guard isInsideSeries else { return item.seriesName ?? item.title }
        return item.indexNumber.map { "\($0). \(item.title)" } ?? item.title
    }

    private var subtitle: String? {
        guard item.kind == .episode else { return item.productionYear.map(String.init) }
        if isInsideSeries { return item.runtimeSeconds.map(\.shortDuration) }
        return [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var progress: some View {
        if let percentage = item.userData?.playedPercentage, percentage > 0, percentage < 100 {
            GeometryReader { geometry in
                Capsule().fill(.white)
                    .overlay(alignment: .leading) {
                        Capsule().fill(theme.palette.accent.color).frame(width: geometry.size.width * percentage / 100)
                    }
                    .clipShape(Capsule())
                    .overlay { Capsule().stroke(theme.outline, lineWidth: 2) }
            }
            .frame(height: 10)
            .padding(10)
        }
    }

    @ViewBuilder
    private var playedMark: some View {
        if item.userData?.played == true {
            Image(systemName: "checkmark")
                .font(.caption.weight(.black))
                .foregroundStyle(theme.palette.accent.text)
                .padding(6)
                .background(theme.palette.accent.color, in: Circle())
                .overlay { Circle().stroke(theme.outline, lineWidth: 2) }
                .padding(7)
        }
    }
}

struct CardCaption: View {
    let title: String
    var subtitle: String?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(.footnote, design: .rounded, weight: .heavy)).lineLimit(1)
            if let subtitle { Text(subtitle).font(.system(.caption2, design: .rounded, weight: .semibold)).lineLimit(1).opacity(0.75) }
        }
        .foregroundStyle(theme.palette.background.text)
        .accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder
    func cardButtonStyle() -> some View {
        #if os(tvOS)
        buttonStyle(.card)
        #else
        buttonStyle(SquishButtonStyle())
        #endif
    }
}

/// Waagerecht scrollende Reihe mit Überschrift.
struct ItemRow: View {
    let client: JellyfinClient
    let title: String
    let items: [JellyfinItem]
    var shape = JellyfinClient.ImageShape.poster

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(items) { item in
                        ItemCard(
                            client: client, item: item, shape: shape,
                            width: shape == .poster ? Metrics.posterWidth : Metrics.landscapeWidth
                        )
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            // Sonst schneidet tvOS die vergrößerte Kachel im Fokus ab.
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

struct FailureView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        MascotMessage(title: "Oh nein!", message: message) {
            Button("Erneut versuchen", action: retry).buttonStyle(.comicProminent)
        }
    }
}

extension Error {
    /// Abgebrochene Anfragen entstehen beim Verlassen einer Ansicht und sind kein Fehler.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
