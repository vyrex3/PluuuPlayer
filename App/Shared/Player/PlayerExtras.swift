import JellyfinKit
import SwiftUI
import UIKit

/// Holt die Vorschaubilder des Servers. Entpackt braucht ein großes Bild etliche Megabyte, deshalb bleiben nur drei.
@MainActor
@Observable
final class PreviewSheets {
    private var known: [String: CGImage] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var loading: Set<String> = []

    private func key(_ itemId: String, _ info: TrickplayInfo, _ sheet: Int) -> String { "\(itemId) \(info.width) \(sheet)" }

    func picture(_ itemId: String, _ info: TrickplayInfo, _ place: TrickplayInfo.Place) -> CGImage? {
        guard let sheet = known[key(itemId, info, place.sheet)] else { return nil }
        let area = CGRect(x: place.column * info.width, y: place.row * info.height, width: info.width, height: info.height)
        return area.maxX <= CGFloat(sheet.width) && area.maxY <= CGFloat(sheet.height) ? sheet.cropping(to: area) : nil
    }

    func load(_ client: JellyfinClient, _ itemId: String, _ info: TrickplayInfo, _ sheet: Int, sourceId: String?) async {
        let key = key(itemId, info, sheet)
        guard known[key] == nil, loading.insert(key).inserted else { return }
        defer { loading.remove(key) }
        // Fehlt ein Bild, steht dort nur die Zeit. Fertig entpackt lässt sich beim Ziehen schnell daraus ausschneiden.
        guard let data = try? await client.trickplaySheet(itemId: itemId, width: info.width, sheet: sheet, sourceId: sourceId),
              let image = await UIImage(data: data)?.byPreparingForDisplay()?.cgImage else { return }
        known[key] = image
        order.append(key)
        while order.count > 3 { known[order.removeFirst()] = nil }
    }
}

/// Kleines Bild zu einer Stelle im Film. Hat der Server keine Vorschaubilder, bleibt es leer.
struct PreviewPicture: View {
    let playback: PlaybackController
    let sheets: PreviewSheets
    let seconds: Double
    let width: CGFloat

    @Environment(AppModel.self) private var app

    var body: some View {
        let source = playback.plan?.source.id
        if let item = playback.item, let client = app.client, let info = TrickplayInfo.best(playback.details?.trickplay, sourceId: source), let place = info.place(at: seconds) {
            ZStack {
                Color.black.opacity(0.6)
                if let picture = sheets.picture(item.id, info, place) { Image(decorative: picture, scale: 1).resizable() }
            }
            .frame(width: width, height: width * CGFloat(info.height) / CGFloat(info.width))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.5), lineWidth: 1) }
            .task(id: place.sheet) { await sheets.load(client, item.id, info, place.sheet, sourceId: source) }
            .accessibilityHidden(true)
        }
    }
}

/// Schiebt Ton oder Untertitel in kleinen Schritten.
struct ShiftRow: View {
    let title: String
    let value: Double
    let step: Double
    let change: (Double) -> Void

    var body: some View {
        #if os(iOS)
        Stepper { LabeledContent(title, value: label) } onIncrement: { change(value + step) } onDecrement: { change(value - step) }
        #else
        // Am Fernseher gibt es keinen Stepper.
        LabeledContent(title, value: label)
        Button("\(title) früher") { change(value - step) }
        Button("\(title) später") { change(value + step) }
        #endif
        if value != 0 { Button("\(title) zurücksetzen") { change(0) } }
    }

    private var label: String {
        value == 0 ? "0 s" : value.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always()).locale(Locale(identifier: "de_DE"))) + " s"
    }
}

/// Der Server sucht Untertitel im Internet und legt den gewählten neben den Film.
struct SubtitleSearchSection: View {
    let playback: PlaybackController
    let done: () -> Void

    @Environment(AppModel.self) private var app
    @State private var state = "Dein Server sucht und lädt sie. Dafür braucht er ein Plugin wie „Open Subtitles“ und du das Recht, Untertitel zu verwalten."
    @State private var found: [RemoteSubtitle] = []
    @State private var isBusy = false

    var body: some View {
        Section {
            if found.isEmpty {
                Button("Deutsch") { search("ger") }
                Button("Englisch") { search("eng") }
                Button("Japanisch") { search("jpn") }
            }
            ForEach(found) { subtitle in
                Button { add(subtitle) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(subtitle.name ?? "Untertitel")
                        Text(subtitle.details).font(.caption).opacity(0.75)
                    }
                }
            }
            if !found.isEmpty {
                Button("Andere Sprache") { found = [] }
            }
        } header: {
            ListNote("Untertitel im Internet suchen")
        } footer: {
            ListNote(state)
        }
        .disabled(isBusy)
    }

    private func search(_ language: String) {
        guard let item = playback.item, let client = app.client else { return }
        isBusy = true
        state = "Der Server sucht …"
        Task {
            do {
                found = Array(try await client.searchSubtitles(for: item.id, language: language).prefix(15))
                state = found.isEmpty ? "Nichts gefunden." : "Wähl einen aus, dann lädt ihn der Server."
            } catch {
                state = "Das ging nicht: \(error.localizedDescription) Vielleicht fehlt das Plugin oder das Recht dazu."
            }
            isBusy = false
        }
    }

    private func add(_ subtitle: RemoteSubtitle) {
        guard let item = playback.item, let client = app.client else { return }
        done()
        playback.say("Der Untertitel wird geladen …")
        Task {
            do {
                try await client.addSubtitle(subtitle.id, to: item.id)
                // Der Server liest den Ordner danach neu ein.
                try await Task.sleep(for: .seconds(3))
                guard playback.item?.id == item.id else { return }
                await playback.reload()
                playback.say("Geladen. Du findest ihn unter „Untertitel“.")
            } catch {
                playback.say("Das ging nicht: \(error.localizedDescription)")
            }
        }
    }
}
