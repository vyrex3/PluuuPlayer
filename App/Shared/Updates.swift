import JellyfinKit
import SwiftUI

/// Sagt Bescheid, wenn es bei GitHub eine neue Version gibt. Selbst installieren darf eine App auf Apple-Geräten nichts.
@MainActor
@Observable
final class UpdateCenter {
    private(set) var release: AppRelease?
    private(set) var message: String?
    @ObservationIgnored var say: (String) -> Void = { _ in }

    static let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    func look(isAsked: Bool = false) async {
        if isAsked { message = "Wird gesucht …" }
        let found = try? await AppRelease.latest()
        release = found.flatMap { $0.isNewer(than: Self.current) ? $0 : nil }
        message = !isAsked || release != nil ? nil : found == nil ? "GitHub antwortet gerade nicht." : "Du hast die neueste Version."
        guard !isAsked, let version = release?.version, Preferences.load("aktualisierung", default: "") != version else { return }
        // Nach jeder Version nur einmal. In den Einstellungen steht sie weiter.
        Preferences.save(version, "aktualisierung")
        say("Version \(version) ist da. Mehr dazu in den Einstellungen.")
    }
}

/// Zeile in den Einstellungen und, falls es etwas Neues gibt, der Weg dorthin.
struct UpdateRows: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let release = app.updates.release {
            #if os(tvOS)
            NavigationLink("Version \(release.version) ist da") { UpdateView(version: release.version) }
            #else
            Button { openURL(AppRelease.page) } label: { Label("Version \(release.version) laden", systemImage: "arrow.down.circle.fill").font(.headline) }
            #endif
        } else {
            Button("Nach neuer Version suchen") { Task { await app.updates.look(isAsked: true) } }
        }
        if let message = app.updates.message { Text(message) }
    }
}

#if os(tvOS)
/// Der Apple TV hat keinen Browser. Der Code führt am Handy oder PC zur Datei.
struct UpdateView: View {
    let version: String

    var body: some View {
        VStack(spacing: 36) {
            QRCode(text: AppRelease.page.absoluteString, label: "QR-Code zur neuen Version", size: 420)
            Text("Lade am PC die Apple-TV-Datei und installiere sie wie bisher über die alte Fassung.\ngithub.com/vyrex3x/PluuuPlayer/releases").font(.headline).multilineTextAlignment(.center)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themedPage()
        .navigationTitle("Version \(version)")
    }
}
#endif
