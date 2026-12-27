import JellyfinKit
import SwiftUI

struct RemoteImage: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeIn(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
    }
}

/// Maße, die sich zwischen Sofa und Hand unterscheiden.
enum Layout {
    #if os(tvOS)
    static let posterWidth: CGFloat = 220
    static let landscapeWidth: CGFloat = 400
    static let spacing: CGFloat = 40
    static let imageScale = 2
    #else
    static let posterWidth: CGFloat = 120
    static let landscapeWidth: CGFloat = 220
    static let spacing: CGFloat = 16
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: item) {
                Color.clear
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay { RemoteImage(url: client.imageURL(for: item, shape: shape, width: imageWidth)) }
                    .overlay(alignment: .bottom) { progress }
                    .overlay(alignment: .topTrailing) { playedMark }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            #if os(tvOS)
            .buttonStyle(.card)
            #else
            .buttonStyle(.plain)
            #endif
            .accessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.bold()).lineLimit(1)
                Text(subtitle ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityHidden(true)
        }
        .frame(width: width)
    }

    private var aspectRatio: CGFloat { shape == .poster ? 2.0 / 3.0 : 16.0 / 9.0 }

    private var imageWidth: Int {
        Int(width ?? (shape == .poster ? Layout.posterWidth : Layout.landscapeWidth) * 1.4) * Layout.imageScale
    }

    private var title: String { item.seriesName ?? item.title }

    private var subtitle: String? {
        if item.kind == .episode { return [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ") }
        return item.productionYear.map(String.init)
    }

    @ViewBuilder
    private var progress: some View {
        if let percentage = item.userData?.playedPercentage, percentage > 0, percentage < 100 {
            ProgressView(value: percentage, total: 100)
                .tint(.white)
                .padding(8)
                .background { LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom) }
        }
    }

    @ViewBuilder
    private var playedMark: some View {
        if item.userData?.played == true {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.6))
                .padding(6)
        }
    }
}

/// Waagerecht scrollende Reihe mit Überschrift.
struct ItemRow: View {
    let client: JellyfinClient
    let title: String
    let items: [JellyfinItem]
    var shape = JellyfinClient.ImageShape.poster

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Layout.spacing) {
                    ForEach(items) { item in
                        ItemCard(
                            client: client, item: item, shape: shape,
                            width: shape == .poster ? Layout.posterWidth : Layout.landscapeWidth
                        )
                    }
                }
                .padding(.horizontal)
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
        ContentUnavailableView {
            Label("Laden fehlgeschlagen", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Erneut versuchen", action: retry)
        }
    }
}

extension Error {
    /// Abgebrochene Anfragen entstehen beim Verlassen einer Ansicht und sind kein Fehler.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
