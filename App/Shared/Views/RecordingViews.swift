import JellyfinKit
import SwiftUI

/// Merkt eine Sendung zum Aufnehmen vor oder streicht die Aufnahme wieder.
struct RecordButton: View {
    let client: JellyfinClient
    let program: LiveProgram
    var isCompact = false
    let say: (String?) -> Void

    @Environment(AppModel.self) private var app
    @State private var isWorking = false

    var body: some View {
        let center = app.recordings(for: client)
        let timer = center.timer(for: program)
        let title = timer == nil ? "Aufnehmen" : timer?.isRunning == true ? "Aufnahme beenden" : "Nicht aufnehmen"
        let symbol = timer == nil ? "record.circle" : "stop.circle.fill"
        if program.end ?? .distantPast > .now {
            let button = Button {
                guard !isWorking else { return }
                isWorking = true
                Task {
                    let failure = if let timer { await center.cancel(timer) } else { await center.record(program) }
                    say(failure)
                    isWorking = false
                }
            } label: {
                if isCompact {
                    Image(systemName: symbol).font(.title2.weight(.bold)).foregroundStyle(timer == nil ? AnyShapeStyle(.foreground) : AnyShapeStyle(Color.red))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                } else {
                    Label(title, systemImage: symbol)
                }
            }
            .disabled(isWorking)
            .accessibilityLabel("\(program.title): \(title)")
            if isCompact { button.buttonStyle(SquishButtonStyle()) } else { button.buttonStyle(ThemedButtonStyle(isProminent: timer != nil)) }
        }
    }
}

/// Eine Sendung mit Bild, Beschreibung und allem, was man mit ihr machen kann.
struct ProgramSheet: View {
    let client: JellyfinClient
    let request: ProgramRequest

    @Environment(AppModel.self) private var app
    @State private var full: LiveProgram?
    @State private var message: String?

    var body: some View {
        let shown = full ?? request.program, channel = request.channel
        let url = client.imageURL(for: shown, width: 480) ?? client.imageURL(for: request.program, width: 480)
        let isRunning = (shown.start ?? .distantFuture) <= .now && (shown.end ?? .distantPast) > .now
        SheetPage {
            HStack(alignment: .top, spacing: 18) {
                if let url {
                    RemoteImage(url: url).frame(width: 110 * Metrics.controlScale, height: 158 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(shown.title).font(.system(.title2, weight: .black)).padding(.trailing, 40)
                    if let episode = shown.episodeTitle { Text(episode).font(.callout.bold()).opacity(0.85) }
                    if let start = shown.start {
                        Text("\(channel.title) · \(LiveTVView.day(start)), \(start.clock)\(shown.end.map { " – \($0.clock)" } ?? "")").font(.callout.bold()).opacity(0.85)
                    }
                }
            }
            if let overview = shown.overview, !overview.isEmpty { Text(overview) }
            FlowLayout(spacing: 12 * Metrics.gapScale) {
                if isRunning {
                    Button { app.play(app.live(for: client).withProgram(channel)) } label: { Label("Einschalten", systemImage: "play.fill") }.buttonStyle(.themedProminent)
                }
                RecordButton(client: client, program: request.program) { message = $0 }
                if shown.isSeries == true, shown.end ?? .distantPast > .now {
                    Button("Ganze Serie aufnehmen") {
                        Task { message = await app.recordings(for: client).record(request.program, wholeSeries: true) ?? "Der Server nimmt ab jetzt jede Folge auf." }
                    }
                    .buttonStyle(.themed)
                }
            }
            if let message { Text(message).font(.callout.bold()) }
        }
        .task {
            await app.recordings(for: client).open()
            // In der Übersicht fehlt die Beschreibung, damit sie schnell bleibt.
            guard request.program.overview == nil, let start = request.program.start else { return }
            full = try? await client.programs(on: channelId, from: start.addingTimeInterval(1), limit: 1).first { $0.id == request.program.id }
        }
    }

    private var channelId: String { request.channel.id }
}

/// Alle Aufnahmen: was läuft, was geplant ist und was fertig ist.
struct RecordingsView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var message: String?
    @State private var asksDelete: JellyfinItem?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    private var isNarrow: Bool { widthClass == .compact }
    #else
    private let isNarrow = false
    #endif

    var body: some View {
        let center = app.recordings(for: client)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14 * Metrics.gapScale) {
                if let message { Label(message, systemImage: "exclamationmark.triangle.fill").themedPanel() }
                if let timers = center.timers, let finished = center.finished {
                    let running = timers.filter(\.isRunning), planned = timers.filter { !$0.isRunning }
                    if !running.isEmpty { SectionTitle("Läuft gerade") }
                    ForEach(running) { row($0, center) }
                    if !planned.isEmpty { SectionTitle("Geplant") }
                    ForEach(planned) { row($0, center) }
                    if !finished.isEmpty { SectionTitle("Fertig") }
                    ForEach(finished) { recording($0) }
                    if timers.isEmpty, finished.isEmpty {
                        MascotMessage(
                            title: "Noch keine Aufnahmen",
                            message: "Wähl im Programm eine Sendung aus und dann „Aufnehmen“. Der Server nimmt sie auf, auch wenn dein Gerät aus ist."
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding()
            .padding(.horizontal, Metrics.safeEdge)
        }
        .themedPage()
        .overlay {
            if center.timers == nil {
                if let failure = center.failure { FailureView(message: failure) { Task { await center.open(isForced: true) } } } else { BusyMascot() }
            }
        }
        .navigationTitle("Aufnahmen")
        .task { await center.open(isForced: true) }
        #if os(iOS)
        .refreshable { await center.open(isForced: true) }
        #endif
        .confirmationDialog("Aufnahme löschen?", isPresented: Binding { asksDelete != nil } set: { if !$0 { asksDelete = nil } }, titleVisibility: .visible, presenting: asksDelete) { item in
            Button("Löschen", role: .destructive) { Task { message = await center.delete(item) } }
        } message: { Text("„\($0.title)“ wird auf dem Server gelöscht. Das lässt sich nicht rückgängig machen.") }
    }

    private func row(_ timer: RecordingTimer, _ center: RecordingCenter) -> some View {
        HStack(spacing: 14) {
            Image(systemName: timer.isRunning ? "record.circle.fill" : "calendar").font(.title2.bold()).foregroundStyle(timer.isRunning ? AnyShapeStyle(Color.red) : AnyShapeStyle(.foreground))
            VStack(alignment: .leading, spacing: 3) {
                Text(timer.name ?? "Aufnahme").font(.system(.headline, weight: .heavy)).lineLimit(2)
                Text([timer.channelName, times(timer)].compactMap { $0 }.joined(separator: " · ")).font(.caption.weight(.semibold)).opacity(0.8)
                if let series = timer.seriesTimerId, !series.isEmpty {
                    Button("Ganze Serie nicht mehr aufnehmen") { Task { message = await center.cancelSeries(series) } }
                        .font(.caption.bold()).buttonStyle(SquishButtonStyle())
                }
            }
            Spacer(minLength: 0)
            Button(timer.isRunning ? "Beenden" : "Streichen") { Task { message = await center.cancel(timer) } }.buttonStyle(.themed)
        }
        .themedPanel()
    }

    private func times(_ timer: RecordingTimer) -> String? {
        timer.start.map { "\(LiveTVView.day($0)), \($0.clock)\(timer.end.map { " – \($0.clock)" } ?? "")" }
    }

    private func recording(_ item: JellyfinItem) -> some View {
        HStack(spacing: isNarrow ? 10 : 14) {
            RemoteImage(url: client.imageURL(for: item, shape: .landscape, width: 300))
                .frame(width: (isNarrow ? 72 : 104) * Metrics.controlScale, height: (isNarrow ? 48 : 62) * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.system(.headline, weight: .heavy)).lineLimit(2)
                if let text = item.overview.flatMap({ $0.isEmpty ? nil : $0 }) ?? item.runtimeSeconds.map(\.shortDuration) { Text(text).font(.caption).opacity(0.85).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { app.play(item) } label: { Image(systemName: "play.fill") }.buttonStyle(.themedProminent).accessibilityLabel("\(item.title) ansehen")
            Button { asksDelete = item } label: { Image(systemName: "trash") }.buttonStyle(.themed).accessibilityLabel("\(item.title) löschen")
        }
        .themedPanel()
    }
}
