import JellyfinKit
import SwiftUI

/// Maße, die sich zwischen Sofa und Hand unterscheiden.
enum Metrics {
    #if os(tvOS)
    static let posterWidth: CGFloat = 220
    static let landscapeWidth: CGFloat = 400
    static let episodeWidth: CGFloat = 300
    static let personWidth: CGFloat = 170
    static let spacing: CGFloat = 40
    static let imageScale = 2
    /// Knöpfe und kleine Kacheln: Schrift ist am Fernseher größer und braucht mehr Platz.
    static let controlScale: CGFloat = 1.5
    /// Abstand zwischen Knöpfen, damit sich vergrößerte Nachbarn nicht berühren.
    static let gapScale: CGFloat = 2.2
    /// Der Rand, den Fernseher abschneiden können. Bilder dürfen hinein, Text nicht.
    static let safeEdge: CGFloat = 80
    static let bleedEdges: Edge.Set = [.top, .horizontal]
    /// Mit der Fernbedienung muss immer zu sehen sein, was gerade ausgewählt ist.
    static let showsFocusRing = true
    /// Platz, damit der Rahmen am Anfang einer Reihe nicht abgeschnitten wird.
    static let ringInset: CGFloat = 10
    static let infoHeight: CGFloat = 60
    #else
    static let posterWidth: CGFloat = 120
    static let landscapeWidth: CGFloat = 220
    static let episodeWidth: CGFloat = 116
    static let personWidth: CGFloat = 84
    static let spacing: CGFloat = 18
    static let imageScale = 3
    static let controlScale: CGFloat = 1
    static let gapScale: CGFloat = 1
    static let safeEdge: CGFloat = 0
    static let bleedEdges: Edge.Set = .top
    static let showsFocusRing = false
    static let ringInset: CGFloat = 0
    static let infoHeight: CGFloat = 30
    #endif
}

/// Kachel mit Bild, Titel und Fortschritt. Führt zur Detailseite.
struct ItemCard: View {
    let client: JellyfinClient
    let item: JellyfinItem
    var shape = JellyfinClient.ImageShape.poster
    /// nil: füllt die Spalte eines Rasters.
    var width: CGFloat?
    /// Der wievielte in der Reihe. Spätere Kacheln treten etwas später auf.
    var order = 0
    /// Was ein Tipp tut, zum Beispiel sofort abspielen. nil: Er öffnet die Seite des Titels.
    var choose: ((JellyfinItem) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if let choose {
                    Button { choose(item) } label: { picture.overlay(alignment: .topLeading) { playMark } }
                } else {
                    NavigationLink(value: item) { picture }
                }
            }
            .cardButtonStyle()
            .contextMenu { ItemMenu(app: app, item: item) }
            .accessibilityLabel([title, subtitle, choose == nil ? nil : "sofort abspielen"].compactMap { $0 }.joined(separator: ", "))

            CardCaption(title: title, subtitle: subtitle)
        }
        .frame(width: width)
        .entering(order)
    }

    private var picture: some View {
        RemoteImage(url: client.imageURL(for: item, shape: shape, width: imageWidth))
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay(alignment: .bottom) { progress }
            .overlay(alignment: .topTrailing) { playedMark }
            .overlay(alignment: .topLeading) { if choose == nil, item.userData?.isFavorite == true { mark("heart.fill") } }
            .themedFrame()
            .contentShape(Rectangle())
    }

    private var playMark: some View {
        Image(systemName: "play.fill").font(.footnote.weight(.black)).foregroundStyle(theme.palette.accent.text)
            .padding(8 * Metrics.controlScale)
            .background(theme.palette.accent.color, in: Circle())
            .overlay { Circle().stroke(theme.outline, lineWidth: 2) }
            .padding(7)
    }

    private var aspectRatio: CGFloat { shape == .poster ? 2.0 / 3.0 : 16.0 / 9.0 }

    private var imageWidth: Int {
        Int(width ?? (shape == .poster ? Metrics.posterWidth : Metrics.landscapeWidth) * 1.4) * Metrics.imageScale
    }

    private var title: String {
        guard item.kind == .episode else { return item.title }
        return item.seriesName ?? item.title
    }

    private var subtitle: String? {
        guard item.kind == .episode else { return item.productionYear.map(String.init) }
        return [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var progress: some View {
        if let percentage = item.userData?.playedPercentage, percentage > 0, percentage < 100 {
            GeometryReader { geometry in
                // Die dunklen Stile füllen den Balken fast weiß. Auf weißem Grund sähe man ihn nicht.
                Capsule().fill(theme.style.isQuiet ? Color.black.opacity(0.65) : Color.white)
                    .overlay(alignment: .leading) {
                        Capsule().fill(theme.palette.accent.color).frame(width: geometry.size.width * percentage / 100)
                    }
                    .clipShape(Capsule())
                    .overlay { Capsule().stroke(theme.outline, lineWidth: 2) }
            }
            .frame(height: 10)
            .padding(10)
            .padding(.bottom, theme.style.spec.frame == .drip ? 10 : 0)
        }
    }

    @ViewBuilder
    private var playedMark: some View {
        if item.userData?.played == true { mark("checkmark") }
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.caption.weight(.black))
            .foregroundStyle(theme.palette.accent.text)
            .padding(6)
            .background(theme.palette.accent.color, in: Circle())
            .overlay { Circle().stroke(theme.outline, lineWidth: 2) }
            .padding(7)
    }
}

struct CardCaption: View {
    let title: String
    var subtitle: String?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(.footnote, weight: .heavy)).lineLimit(1)
            if let subtitle { Text(subtitle).font(.system(.caption2, weight: .semibold)).lineLimit(1).opacity(0.75) }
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
    var choose: ((JellyfinItem) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title).padding(.horizontal).entering(x: -40, y: 0)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ItemCard(
                            client: client, item: item, shape: shape,
                            width: shape == .poster ? Metrics.posterWidth : Metrics.landscapeWidth, order: index, choose: choose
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

    @Environment(\.theme) private var theme

    var body: some View {
        MascotMessage(title: theme.style.spec.words.error, message: message) {
            Button("Erneut versuchen", action: retry).buttonStyle(.themedProminent)
        }
    }
}

extension Error {
    /// Abgebrochene Anfragen entstehen beim Verlassen einer Ansicht und sind kein Fehler.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
