import SwiftUI
import UIKit

/// Lädt Bilder und hält sie im Speicher. Anders als AsyncImage versucht es nach einem Fehler erneut.
@MainActor
final class ImageStore {
    static let shared = ImageStore()

    private let cache = NSCache<NSURL, UIImage>()

    private init() {
        cache.totalCostLimit = 200 * 1024 * 1024
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
    }

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func load(_ url: URL) async -> UIImage? {
        for attempt in 0 ..< 3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(attempt)) }
            if Task.isCancelled { return nil }
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Fehlt das Bild auf dem Server, hilft auch ein zweiter Versuch nicht.
            if (400 ..< 500).contains(status) { return nil }
            guard status == 200, let image = UIImage(data: data) else { continue }
            let ready = await image.byPreparingForDisplay() ?? image
            cache.setObject(ready, forKey: url as NSURL, cost: Int(ready.size.width * ready.size.height * 4))
            return ready
        }
        return nil
    }
}

/// Bild vom Server, das genau den angebotenen Platz füllt. Das Bild selbst liegt als Overlay darüber
/// und kann mit seiner eigenen Größe nie das Layout verschieben.
struct RemoteImage: View {
    let url: URL?

    @Environment(\.theme) private var theme
    @State private var image: UIImage?
    @State private var isMissing = false

    var body: some View {
        theme.palette.surface.color
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if isMissing || url == nil {
                    Image("Mascot").resizable().scaledToFit().padding(12).opacity(0.6)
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
