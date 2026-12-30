import JellyfinKit
import SwiftUI
import TrackerKit

/// Seiten, die sich von überall öffnen lassen.
enum AppRoute: Hashable { case together, remote(RemoteDevice?), recordings, wishes, traktLibrary }

extension RemoteDevice {
    var symbol: String {
        let words = "\(name) \(client ?? "")".lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { words.contains($0) } }
        if has("tv", "fernseh", "shield", "wohnzimmer", "chromecast") { return "tv.fill" }
        if has("ipad", "tablet") { return "ipad" }
        if has("phone", "handy", "pixel", "galaxy", "ios", "android") { return "iphone" }
        return "desktopcomputer"
    }

    /// Was dort läuft, in einer Zeile.
    var status: String {
        guard let item = nowPlayingItem else { return client ?? "Bereit" }
        return "\(isPaused ? "Pausiert" : "Läuft"): \([item.seriesName, item.title].compactMap { $0 }.joined(separator: " – "))"
    }
}

/// Andere Geräte steuern und gemeinsam schauen.
struct TogetherView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @State private var code = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle("Watch Party")
                    party.frame(maxWidth: .infinity, alignment: .leading).themedPanel()
                }
                #if os(tvOS)
                .focusSection()
                #endif
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle("Andere Geräte steuern")
                    Text("Such dir hier einen Film aus, und er läuft auf dem Fernseher oder PC. Pause, Spulen und Lautstärke steuerst du von diesem Gerät.").font(.callout).opacity(0.85)
                    devices
                }
                #if os(tvOS)
                .focusSection()
                #endif
            }
            .frame(maxWidth: 860 * Metrics.controlScale)
            .padding()
            .padding(.horizontal, Metrics.safeEdge)
            .frame(maxWidth: .infinity)
        }
        .themedPage()
        .task {
            while !Task.isCancelled {
                if app.connect.target == nil { await app.connect.look() }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    @ViewBuilder
    private var party: some View {
        let center = app.party
        switch center.phase {
        case .joining:
            HStack(spacing: 14) {
                ProgressView()
                Text("Einen Moment …").font(.headline)
            }
        case .active: PartyCard()
        case .none:
            VStack(alignment: .leading, spacing: 16) {
                Text("Schaut zusammen, jeder auf seinem Gerät. Pause und Spulen gelten für alle. Alle müssen am selben Jellyfin-Server angemeldet sein.")
                Button { Task { await center.start(client) } } label: { Label("Watch Party eröffnen", systemImage: "person.3.fill") }.buttonStyle(.themedProminent)
                Text("Oder tritt mit einem Code bei:").font(.callout.bold())
                FlowLayout(spacing: 12 * Metrics.gapScale) {
                    AppTextField("Code", text: $code, submit: join)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.title2.weight(.black).monospaced())
                        #if os(iOS)
                        .padding(.horizontal, 14).frame(minHeight: 46).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        #endif
                        .frame(width: 170 * Metrics.controlScale)
                        .accessibilityLabel("Code der Watch Party")
                    Button("Beitreten", action: join).buttonStyle(.themed)
                }
                if let failure = center.failure { Label(failure, systemImage: "exclamationmark.triangle.fill").font(.callout.bold()) }
            }
        }
    }

    private func join() { Task { await app.party.join(client, code) } }

    @ViewBuilder
    private var devices: some View {
        if let found = app.connect.devices {
            if found.isEmpty {
                Text("Gerade ist kein anderes Gerät da. Öffne Pluuu Player auf dem Handy, Fernseher oder PC und melde dich dort mit demselben Benutzer an.")
                    .frame(maxWidth: .infinity, alignment: .leading).themedPanel()
            }
            ForEach(found) { DeviceRow(client: client, device: $0) }
        } else if app.connect.failure == nil {
            ProgressView().frame(maxWidth: .infinity).padding()
        }
        if let failure = app.connect.failure { Label(failure, systemImage: "exclamationmark.triangle.fill").themedPanel() }
    }
}

/// Code, Teilnehmer und Knöpfe der laufenden Watch Party.
private struct PartyCard: View {
    @Environment(AppModel.self) private var app
    @State private var hasCopied = false

    var body: some View {
        let party = app.party, code = party.code ?? ""
        VStack(alignment: .leading, spacing: 14) {
            Text("Dein Code").font(.footnote.bold()).opacity(0.8)
            Text(code).font(.system(size: 46 * Metrics.controlScale, weight: .black)).kerning(8)
                .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
            FlowLayout(spacing: 8) { ForEach(Array(party.members.enumerated()), id: \.offset) { Sticker($0.element) } }
            Text(party.canReturn ? "Die anderen schauen gerade." : "Such dir jetzt einen Film oder eine Folge aus. Sobald du auf Abspielen drückst, startet sie bei allen.")
            FlowLayout(spacing: 12 * Metrics.gapScale) {
                if party.canReturn { Button { party.comeBack() } label: { Label("Wieder einsteigen", systemImage: "play.fill") }.buttonStyle(.themedProminent) }
                #if os(iOS)
                Button { UIPasteboard.general.string = code; hasCopied = true } label: { Label(hasCopied ? "Kopiert" : "Code kopieren", systemImage: hasCopied ? "checkmark" : "doc.on.doc") }.buttonStyle(.themed)
                ShareLink(item: "Schau mit mir auf Pluuu Player. Der Code für die Watch Party: \(code)") { Label("Teilen", systemImage: "square.and.arrow.up") }.buttonStyle(.themed)
                #endif
                Button("Party verlassen") { Task { await party.leave() } }.buttonStyle(.themed)
            }
        }
    }
}

private struct DeviceRow: View {
    let client: JellyfinClient
    let device: RemoteDevice

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: AppRoute.remote(device)) {
            HStack(spacing: 16) {
                Image(systemName: device.symbol).resizable().scaledToFit().frame(width: 42 * Metrics.controlScale, height: 34 * Metrics.controlScale)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name).font(.system(.headline, weight: .black))
                    Text(device.status).font(.caption.weight(.semibold)).opacity(0.8)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let item = device.nowPlayingItem {
                    RemoteImage(url: client.imageURL(for: item, shape: .poster, width: 120))
                        .frame(width: 38 * Metrics.controlScale, height: 56 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Image(systemName: device.id == app.connect.target?.id ? "checkmark.circle.fill" : "chevron.right").font(.headline)
            }
            .padding(14)
            .foregroundStyle(theme.palette.surface.text)
            .background(theme.palette.surface.color)
            .themedFrame(cornerRadius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityLabel("\(device.name) steuern")
    }
}

/// Fernbedienung für ein anderes Gerät.
struct RemoteView: View {
    let client: JellyfinClient
    /// Das eben ausgewählte Gerät. nil: Es ist schon verbunden.
    let device: RemoteDevice?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = RemoteTitle()
    #if os(iOS)
    @State private var volume: Double?
    @State private var dragged: Double?
    #endif

    var body: some View {
        let connect = app.connect
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let target = connect.target {
                    content(target)
                } else {
                    MascotMessage(title: "Nicht mehr verbunden", message: "Das Gerät ist gerade nicht erreichbar.") {
                        Button("Geräte zeigen") { dismiss() }.buttonStyle(.themedProminent)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical)
            .frame(maxWidth: .infinity)
        }
        .themedPage()
        .navigationTitle(connect.target?.name ?? "Fernbedienung")
        .onAppear {
            if let device, connect.target.flatMap({ device.find(in: [$0]) }) == nil { connect.choose(device) }
            connect.wantsReport = true
        }
        .onDisappear { connect.wantsReport = false }
        .task(id: connect.target?.nowPlayingItem?.id) { await title.load(connect.target?.nowPlayingItem, app: app, client: client) }
    }

    @ViewBuilder
    private func content(_ target: RemoteDevice) -> some View {
        let connect = app.connect
        let item = target.nowPlayingItem, isLive = item?.kind == .channel
        let state = RemoteState(device: target, details: title.id == item?.id ? title.details : nil, report: connect.report) { $0.flatMap { Locale.current.localizedString(forLanguageCode: $0) } }
        let parts = item.map { chapters(of: $0, state) } ?? []
        VStack(alignment: .leading, spacing: 20) {
            Group {
                if let item { playing(item, on: target, state, parts) } else { idle(target) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedPanel()
            if let failure = connect.failure { Label(failure, systemImage: "exclamationmark.triangle.fill").themedPanel() }
            if let item {
                RemoteSettings(target: target, state: state, changeSource: isLive ? nil : { app.changeSource(on: target) }, fetch: isLive ? nil : { fetch(item, from: target) }).id(item.id)
            }
        }
        .frame(maxWidth: 760 * Metrics.controlScale).padding(.horizontal)
        if let item {
            if isLive { RemoteChannels(client: client, playing: item) } else { RemoteDetails(client: client, item: item, title: title, parts: parts).id(item.id) }
        }
        RemotePicker(client: client, name: target.name, similar: title.id == item?.id ? title.similar : [])
        VStack(alignment: .leading, spacing: 20) {
            // Nur Android und Fire TV lassen sich mit Tasten wie auf einer Fernbedienung steuern.
            if target.can("MoveUp") { pad.frame(maxWidth: .infinity).themedPanel() }
            Button {
                connect.release()
                dismiss()
            } label: { Label("Trennen", systemImage: "xmark.circle") }.buttonStyle(.themed)
        }
        .frame(maxWidth: 760 * Metrics.controlScale).padding(.horizontal)
    }

    private func chapters(of item: JellyfinItem, _ state: RemoteState) -> [Chapter] {
        guard item.kind != .channel else { return [] }
        let known = title.id == item.id ? title.details ?? item : item, length = known.runtimeSeconds ?? item.runtimeSeconds ?? 0
        return state.chapters(client.chapters(of: known, duration: length), duration: length)
    }

    /// Holt den Film vom anderen Gerät hierher, an derselben Stelle und mit derselben Quelle.
    private func fetch(_ item: JellyfinItem, from target: RemoteDevice) {
        let connect = app.connect, position = connect.position(), version = target.playState?.mediaSourceId
        connect.steer("Stop")
        connect.release()
        app.playHere(item, from: position, version: version)
    }

    private func idle(_ target: RemoteDevice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Auf diesem Gerät läuft gerade nichts.").font(.headline)
            Text("Wähl unten einen Film oder eine Serie aus. Ein Tipp, und es läuft auf „\(target.name)“.")
            Text("Sobald etwas läuft, stehen hier Kapitel, Sprache, Untertitel, Tonausgabe, Bildformat, Charaktere und Bewertung.").font(.callout).opacity(0.8)
        }
    }

    private func playing(_ item: JellyfinItem, on target: RemoteDevice, _ state: RemoteState, _ parts: [Chapter]) -> some View {
        let connect = app.connect, isLive = item.kind == .channel
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                RemoteImage(url: client.imageURL(for: item, shape: .poster, width: 400), fits: isLive)
                    .frame(width: 88 * Metrics.controlScale, height: (isLive ? 62 : 132) * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.seriesName ?? item.title).font(.system(.title2, weight: .black)).lineLimit(3)
                    if item.seriesName != nil { Text([item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ")).font(.callout.bold()).opacity(0.8).lineLimit(2) }
                    if isLive, let program = app.program(on: item) { Text(program.title).font(.callout.bold()).opacity(0.8).lineLimit(2) }
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let current = Chapters.current(parts, at: connect.position(at: timeline.date))
                        if parts.indices.contains(current) { Text("\(parts[current].title) · \(current + 1) von \(parts.count)").font(.callout.bold()).opacity(0.85).lineLimit(1) }
                    }
                    Text("Auf \(target.name)").font(.caption.bold()).opacity(0.7)
                }
            }
            if !state.labels.isEmpty { FlowLayout(spacing: 8) { ForEach(state.labels, id: \.self) { Sticker($0) } } }
            if !isLive { time(item) }
            FlowLayout(spacing: 12 * Metrics.gapScale) {
                if !isLive { tool("gobackward.10", "10 Sekunden zurück") { connect.seek(to: max(connect.position() - 10, 0)) } }
                tool(target.isPaused ? "play.fill" : "pause.fill", target.isPaused ? "Weiter" : "Pause", isBig: true) { connect.steer("PlayPause") }
                if !isLive { tool("goforward.30", "30 Sekunden vor") { connect.seek(to: connect.position() + 30) } }
                if item.kind == .episode { tool("forward.end.fill", "Nächste Folge") { connect.steer("NextTrack") } }
                if isLive, target.can("ChannelDown") { tool("chevron.up", "Voriger Sender") { connect.press("ChannelDown") } }
                if isLive, target.can("ChannelUp") { tool("chevron.down", "Nächster Sender") { connect.press("ChannelUp") } }
                tool("stop.fill", "Beenden") { connect.steer("Stop") }
            }
            if target.can("SetVolume") { sound(target) }
        }
    }

    private func time(_ item: JellyfinItem) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let length = max(item.runtimeSeconds ?? 0, 1), position = min(app.connect.position(at: timeline.date), length)
            VStack(spacing: 2) {
                #if os(iOS)
                Slider(value: Binding { dragged ?? position } set: { dragged = $0 }, in: 0 ... length) { isDragging in
                    // Erst beim Loslassen geht der Befehl hinaus. Sonst wären es beim Ziehen Dutzende.
                    guard !isDragging, let goal = dragged else { return }
                    app.connect.seek(to: goal)
                    dragged = nil
                }
                .accessibilityLabel("Stelle")
                let shown = dragged ?? position
                #else
                SeekTrack(fraction: position / length, bar: .line).frame(height: 40)
                let shown = position
                #endif
                HStack {
                    Text(shown.playbackTime)
                    Spacer()
                    Text(length.playbackTime)
                }
                .font(.footnote.bold().monospacedDigit())
            }
        }
    }

    private func sound(_ target: RemoteDevice) -> some View {
        HStack(spacing: 12 * Metrics.gapScale) {
            tool(target.playState?.isMuted == true ? "speaker.slash.fill" : "speaker.wave.2.fill", "Stumm") { app.connect.press("ToggleMute") }
            #if os(iOS)
            Slider(value: Binding { volume ?? Double(target.playState?.volumeLevel ?? 100) } set: { volume = $0 }, in: 0 ... 100) { isDragging in
                guard !isDragging, let goal = volume else { return }
                app.connect.press("SetVolume", ["Volume": String(Int(goal))])
                Task {
                    // Bis das Gerät den neuen Wert gemeldet hat, bleibt der Regler, wo er ist.
                    try? await Task.sleep(for: .seconds(2))
                    volume = nil
                }
            }
            .accessibilityLabel("Lautstärke")
            #else
            tool("minus", "Leiser") { app.connect.press("VolumeDown") }
            tool("plus", "Lauter") { app.connect.press("VolumeUp") }
            #endif
        }
    }

    private var pad: some View {
        let press = { (name: String) in app.connect.press(name) }
        return VStack(spacing: 10 * Metrics.gapScale) {
            tool("chevron.up", "Hoch") { press("MoveUp") }
            HStack(spacing: 10 * Metrics.gapScale) {
                tool("chevron.left", "Links") { press("MoveLeft") }
                tool("checkmark", "OK", isBig: true) { press("Select") }
                tool("chevron.right", "Rechts") { press("MoveRight") }
            }
            tool("chevron.down", "Runter") { press("MoveDown") }
            HStack(spacing: 10 * Metrics.gapScale) {
                tool("arrow.uturn.backward", "Zurück") { press("Back") }
                tool("house.fill", "Startseite") { press("GoHome") }
            }
        }
    }

    private func tool(_ symbol: String, _ label: String, isBig: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(isBig ? .title.weight(.black) : .title3.weight(.bold)).frame(minWidth: isBig ? 40 : 22, minHeight: isBig ? 34 : 22) }
            .buttonStyle(ThemedButtonStyle(isProminent: isBig))
            .accessibilityLabel(label)
    }
}

/// Filme und Serien zum sofortigen Abspielen auf dem anderen Gerät: Suche, Angefangenes und Neues.
private struct RemotePicker: View {
    let client: JellyfinClient
    let name: String
    let similar: [JellyfinItem]

    private struct Row: Identifiable {
        let title: String
        let items: [JellyfinItem]
        let shape: JellyfinClient.ImageShape
        var id: String { title }
    }

    @Environment(AppModel.self) private var app
    @State private var rows: [Row]?
    @State private var term = ""
    @State private var hits: [JellyfinItem]?
    @State private var failure: String?
    @State private var status: String?

    private var query: String { term.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Etwas abspielen")
                AppTextField("Film oder Serie suchen", text: $term)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    #endif
                    .frame(maxWidth: 460 * Metrics.controlScale)
                if let status { Text(status).font(.callout.bold()) }
            }
            .padding(.horizontal)
            if !query.isEmpty {
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").padding(.horizontal)
                } else if let hits, hits.isEmpty {
                    Text("Zu „\(query)“ gibt es auf dem Server nichts.").padding(.horizontal)
                } else if let hits {
                    ItemRow(client: client, title: "Treffer", items: hits, choose: play)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            } else if let rows {
                if !similar.isEmpty { ItemRow(client: client, title: "Das könnte dir auch gefallen", items: similar, choose: play) }
                // Was bei Trakt, Simkl oder WeTrakr angefangen ist
                if let shelf = app.resume.shelf, case .named(let title) = shelf.kind { ItemRow(client: client, title: title, items: shelf.items, shape: .landscape, choose: play) }
                ForEach(rows) { ItemRow(client: client, title: $0.title, items: $0.items, shape: $0.shape, choose: play) }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        .task { if rows == nil { await load() } }
        .task { await app.resume.load(client, version: app.libraryVersion) }
        .task(id: query) { await search() }
        .task(id: status) {
            guard status != nil, (try? await Task.sleep(for: .seconds(6))) != nil else { return }
            status = nil
        }
    }

    /// Fällt eine Reihe aus, stehen die anderen trotzdem da.
    private func load() async {
        async let resume = try? client.resumeItems(limit: 12)
        async let next = try? client.nextUp(limit: 12)
        async let movies = try? client.titles(TitleQuery(types: ["Movie"], sort: .newest), limit: 20)
        async let series = try? client.titles(TitleQuery(types: ["Series"], sort: .newest), limit: 20)
        let found = await [
            Row(title: "Weiterschauen", items: resume ?? [], shape: .landscape), Row(title: "Nächste Folgen", items: next ?? [], shape: .landscape),
            Row(title: "Neue Filme", items: movies ?? [], shape: .poster), Row(title: "Neue Serien", items: series ?? [], shape: .poster),
        ]
        if !Task.isCancelled { rows = found.filter { !$0.items.isEmpty } }
    }

    private func search() async {
        (hits, failure) = (nil, nil)
        // Erst wenn man kurz innehält, fragt die App. Sonst wäre es bei jedem Buchstaben eine Anfrage.
        guard !query.isEmpty, (try? await Task.sleep(for: .milliseconds(320))) != nil else { return }
        do {
            let found = try await client.items(types: ["Movie", "Series"], searchTerm: query, limit: 24).items
            if !Task.isCancelled { hits = found }
        } catch {
            if !Task.isCancelled, !error.isCancellation { failure = error.localizedDescription }
        }
    }

    private func play(_ item: JellyfinItem) {
        app.connect.pick {
            // Bei einer Serie die nächste offene Folge
            try await (item.kind == .series ? client.episodeToPlay(of: item.id) : item).map { app.resume.apply(to: $0) }
        } done: { found in
            switch found {
            case .success(.some): break
            case .success: status = "Zu „\(item.title)“ gibt es noch keine Folgen."
            case .failure(let error): status = error.localizedDescription
            }
        } play: { title in
            guard let device = app.connect.target else { return }
            app.play(title, on: device) { status = "„\(title.seriesName.map { "\($0), \(title.episodeLabel ?? "")" } ?? title.title)“ startet auf „\(name)“ …" }
        }
    }
}

/// Schmale Leiste unten, solange ein anderes Gerät verbunden ist oder eine Watch Party läuft.
struct TogetherBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let connect = app.connect, party = app.party
        Group {
            // Eine Meldung geht kurz vor. Sonst bliebe unsichtbar, warum zum Beispiel ein Film in der Watch Party nicht startet.
            if let message = app.message {
                Text(message).font(.callout.bold()).frame(minHeight: 40)
            } else if let target = connect.target {
                HStack(spacing: 14) {
                    NavigationLink(value: AppRoute.remote(nil)) {
                        label(target.symbol, target.name, target.nowPlayingItem.map { $0.seriesName ?? $0.title } ?? "Verbunden")
                    }
                    .accessibilityLabel("\(target.name) steuern")
                    if target.nowPlayingItem != nil {
                        icon(target.isPaused ? "play.fill" : "pause.fill", target.isPaused ? "Weiter" : "Pause") { connect.steer("PlayPause") }
                    }
                    icon("xmark", "Trennen", action: connect.release)
                }
            } else if party.isActive {
                HStack(spacing: 14) {
                    NavigationLink(value: AppRoute.together) { label("person.3.fill", "Watch Party \(party.code ?? "")", "\(party.members.count) dabei") }
                    if party.canReturn { Button("Einsteigen", action: party.comeBack).buttonStyle(.themedProminent) }
                }
            }
        }
        .buttonStyle(SquishButtonStyle())
        .foregroundStyle(theme.palette.surface.text)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(theme.palette.surface.color)
        .themedFrame(cornerRadius: 16)
        .padding(.horizontal).padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func label(_ symbol: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3.bold())
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.footnote.weight(.black))
                Text(subtitle).font(.caption2.weight(.semibold)).opacity(0.8)
            }
            .lineLimit(1)
        }
        .frame(minHeight: 40).contentShape(Rectangle())
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.headline.weight(.black)).frame(width: 40, height: 40).contentShape(Rectangle()) }.accessibilityLabel(label)
    }

    /// showsDevices: false auf der Seite „Verbinden“. Dort erscheinen nur noch Hinweise.
    static func isNeeded(_ app: AppModel, showsDevices: Bool) -> Bool {
        app.message != nil || showsDevices && (app.connect.target != nil || app.party.isActive)
    }
}
