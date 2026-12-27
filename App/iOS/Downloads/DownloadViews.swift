import JellyfinKit
import SwiftUI

/// Alles, was auf dem Gerät liegt oder gerade geladen wird.
struct DownloadsView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app

    private struct Group: Identifiable {
        let id: String
        let title: String
        let items: [Download]
    }

    var body: some View {
        let all = app.downloads.downloads
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if !all.isEmpty { storage }
                ForEach(groups(all)) { group in
                    SectionTitle(group.title).padding(.top, 8)
                    ForEach(group.items) { DownloadRow(client: client, download: $0) }
                }
            }
            .padding()
        }
        .themedPage()
        .overlay {
            if all.isEmpty {
                MascotMessage(
                    title: "Noch nichts geladen",
                    message: "Tippe bei einem Film oder einer Folge auf den Pfeil nach unten. Danach kannst du sie hier auch ohne Internet schauen."
                )
            }
        }
        .task { await app.downloads.syncPositions() }
    }

    private var storage: some View {
        Label {
            Text("\(size(app.downloads.usedBytes)) belegt · \(size(app.downloads.freeBytes)) frei")
        } icon: {
            Image(systemName: "internaldrive.fill")
        }
        .font(.system(.subheadline, weight: .bold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedPanel()
    }

    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    /// Erst was noch lädt, dann Filme, dann jede Serie für sich.
    private func groups(_ all: [Download]) -> [Group] {
        let open = all.filter { $0.state != .finished }
        let done = all.filter { $0.state == .finished }
        let movies = done.filter { $0.item.kind != .episode }.sorted { $0.addedAt > $1.addedAt }
        let series = Dictionary(grouping: done.filter { $0.item.kind == .episode }) { $0.item.seriesName ?? "Serie" }
        var result: [Group] = []
        if !open.isEmpty { result.append(Group(id: "offen", title: "Wird geladen", items: open)) }
        if !movies.isEmpty { result.append(Group(id: "filme", title: "Filme", items: movies)) }
        for name in series.keys.sorted() {
            let episodes = (series[name] ?? []).sorted {
                ($0.item.parentIndexNumber ?? 0, $0.item.indexNumber ?? 0) < ($1.item.parentIndexNumber ?? 0, $1.item.indexNumber ?? 0)
            }
            result.append(Group(id: "serie-\(name)", title: name, items: episodes))
        }
        return result
    }
}

private struct DownloadRow: View {
    let client: JellyfinClient
    let download: Download

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Button { app.play(download.item) } label: {
                HStack(spacing: 14) {
                    RemoteImage(url: app.downloads.image(download.id, isWide: true) ?? client.imageURL(for: download.item, shape: .landscape, width: 400))
                        .frame(width: 116, height: 65)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            if download.state == .finished {
                                Image(systemName: "play.fill").font(.callout.weight(.black)).foregroundStyle(theme.palette.accent.text)
                                    .padding(9).background(theme.palette.accent.color, in: Circle())
                            }
                        }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(.subheadline, weight: .heavy)).lineLimit(2)
                        Text(status).font(.caption.weight(.semibold)).opacity(0.75).lineLimit(3)
                        if download.state == .loading || download.state == .paused {
                            ProgressView(value: download.progress).tint(theme.palette.accent.color)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SquishButtonStyle())
            .disabled(download.state != .finished)
            DownloadMenu(download: download) {
                Image(systemName: icon).font(.title2.weight(.bold)).frame(width: 40, height: 60).contentShape(Rectangle())
            }
        }
        .foregroundStyle(theme.palette.surface.text)
        .padding(10)
        .background(theme.palette.surface.color)
        .themedFrame(cornerRadius: 14)
    }

    private var title: String {
        let item = download.item
        guard item.kind == .episode else { return item.title }
        // Fertige Folgen stehen schon unter dem Namen ihrer Serie.
        let name = [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ")
        return download.state == .finished ? name : [item.seriesName, name].compactMap { $0 }.joined(separator: "\n")
    }

    private var status: String {
        let total = download.expected.formatted(.byteCount(style: .file))
        switch download.state {
        case .waiting: return "Wird vorbereitet …"
        case .loading:
            guard download.expected > 0 else { return download.received.formatted(.byteCount(style: .file)) }
            return "\(Int(download.progress * 100)) % von \(total)"
        case .paused: return "Angehalten bei \(Int(download.progress * 100)) %"
        case .failed: return download.message ?? "Fehlgeschlagen"
        case .finished: return [total, download.sourceName].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var icon: String {
        switch download.state {
        case .waiting, .loading: "pause.circle"
        case .paused: "play.circle"
        case .failed: "arrow.clockwise.circle"
        case .finished: "ellipsis.circle"
        }
    }
}

/// Was man mit einem Download tun kann.
private struct DownloadMenu<Content: View>: View {
    let download: Download
    @ViewBuilder let label: Content

    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            switch download.state {
            case .loading: Button("Anhalten", systemImage: "pause.fill") { app.downloads.pause(download.id) }
            case .paused: Button("Fortsetzen", systemImage: "play.fill") { app.downloads.resume(download.id) }
            case .failed: Button("Noch mal versuchen", systemImage: "arrow.clockwise") { app.downloads.resume(download.id) }
            case .finished: Button("Abspielen", systemImage: "play.fill") { app.play(download.item) }
            case .waiting: EmptyView()
            }
            Button(download.isActive ? "Abbrechen" : "Löschen", systemImage: "trash", role: .destructive) {
                withAnimation { app.downloads.remove(download.id) }
            }
        } label: {
            label
        }
        .accessibilityLabel("Download verwalten")
    }
}

/// Lädt einen Titel und zeigt danach, wie weit er ist.
struct DownloadButton: View {
    let item: JellyfinItem
    /// Nur das Symbol, für die Folgenliste.
    var isCompact = false

    @Environment(AppModel.self) private var app

    var body: some View {
        if let download = app.downloads[item.id] {
            DownloadMenu(download: download) { label(for: download) }
                .menuStyle(.button)
                .modifier(Look(isCompact: isCompact))
        } else {
            Button { app.download(item) } label: { symbol("arrow.down.circle") }
                .modifier(Look(isCompact: isCompact))
                .accessibilityLabel("\(item.title) herunterladen")
        }
    }

    @ViewBuilder
    private func label(for download: Download) -> some View {
        switch download.state {
        case .waiting:
            ProgressView().frame(width: 34, height: 30)
        case .loading:
            Text("\(Int(download.progress * 100)) %").font(.system(.footnote, weight: .black).monospacedDigit()).frame(minWidth: 34, minHeight: 30)
        case .paused: symbol("pause.circle")
        case .failed: symbol("exclamationmark.circle")
        case .finished: symbol("checkmark.circle.fill")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(isCompact ? .title3.weight(.bold) : .headline).frame(minWidth: isCompact ? 34 : nil, minHeight: isCompact ? 30 : nil)
            .contentShape(Rectangle())
    }

    private struct Look: ViewModifier {
        let isCompact: Bool

        func body(content: Content) -> some View {
            if isCompact { content.buttonStyle(SquishButtonStyle()) } else { content.buttonStyle(.themed) }
        }
    }
}

/// Lädt alle Folgen einer Staffel, die noch fehlen.
struct SeasonDownloadButton: View {
    let title: String
    let episodes: [JellyfinItem]

    @Environment(AppModel.self) private var app
    @State private var isAsking = false

    var body: some View {
        let missing = episodes.filter { app.downloads[$0.id] == nil }
        if !missing.isEmpty {
            Button { isAsking = true } label: { Label("Staffel laden", systemImage: "arrow.down.circle") }
                .buttonStyle(.themed)
                .confirmationDialog("\(title) laden?", isPresented: $isAsking, titleVisibility: .visible) {
                    Button(missing.count == 1 ? "1 Folge laden" : "\(missing.count) Folgen laden") {
                        for episode in missing { app.downloads.add(episode) }
                    }
                } message: {
                    Text("Qualität: \(app.settings.values.downloadQuality.seasonTitle). Das kannst du in den Einstellungen ändern.")
                }
        }
    }
}
