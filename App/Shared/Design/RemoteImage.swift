import SwiftUI
import UIKit

/// Lädt Bilder und hält sie im Speicher und auf dem Gerät. Anders als AsyncImage versucht es nach einem Fehler erneut.
@MainActor
final class ImageStore {
    static let shared = ImageStore()

    private let cache = NSCache<NSURL, UIImage>()
    /// Laufende Anfragen. Braucht eine zweite Kachel dasselbe Bild, wartet sie mit, statt es noch einmal zu laden.
    private var running: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        cache.totalCostLimit = 200 * 1024 * 1024
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = .shared
        // Jede Adresse enthält eine Prüfsumme des Bildes. Was einmal geladen ist, bleibt also gültig.
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.timeoutIntervalForRequest = 30
        #if DEBUG
        // Eine eigene Sitzung fragt den Beispielserver nur, wenn er hier eingetragen ist.
        if Demo.screen != nil { configuration.protocolClasses = Demo.protocols }
        #endif
        session = URLSession(configuration: configuration)
    }

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func load(_ url: URL) async -> UIImage? {
        if let task = running[url] { return await task.value }
        let task = Task { [session] in await Self.fetch(url, session: session) }
        running[url] = task
        let image = await task.value
        running[url] = nil
        if let image {
            cache.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        }
        return image
    }

    /// Laden und Entpacken laufen abseits der Oberfläche, damit das Scrollen flüssig bleibt.
    private nonisolated static func fetch(_ url: URL, session: URLSession) async -> UIImage? {
        if url.isFileURL { return UIImage(contentsOfFile: url.path)?.preparingForDisplay() }
        for attempt in 0 ..< 3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(attempt)) }
            guard let (data, response) = try? await session.data(from: url) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Fehlt das Bild auf dem Server, hilft auch ein zweiter Versuch nicht.
            if (400 ..< 500).contains(status) { return nil }
            guard status == 200, let image = UIImage(data: data) else { continue }
            return image.preparingForDisplay() ?? image
        }
        return nil
    }
}

/// Bild vom Server, das genau den angebotenen Platz füllt. Das Bild selbst liegt als Overlay darüber
/// und kann mit seiner eigenen Größe nie das Layout verschieben.
struct RemoteImage: View {
    let url: URL?
    /// Zeigt das Bild ganz und ohne Hintergrund, etwa bei Senderlogos.
    var fits = false

    @Environment(\.theme) private var theme
    @State private var image: UIImage?
    @State private var isMissing = false

    var body: some View {
        (fits ? Color.clear : theme.palette.surface.color)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: fits ? .fit : .fill)
                } else if fits {
                    EmptyView()
                } else if isMissing || url == nil {
                    ThemedFigure().padding(12).opacity(0.6)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: url) { await load() }
    }

    private func load() async {
        isMissing = false
        guard let url else {
            image = nil
            return
        }
        if let cached = ImageStore.shared.cached(url) {
            image = cached
            return
        }
        image = nil
        let loaded = await ImageStore.shared.load(url)
        // Beim schnellen Scrollen abgebrochen: Kommt die Kachel zurück, lädt sie neu.
        guard !Task.isCancelled else { return }
        withAnimation(.easeIn(duration: 0.2)) {
            image = loaded
            isMissing = loaded == nil
        }
    }
}
