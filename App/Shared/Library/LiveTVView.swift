import JellyfinKit
import Observation
import SwiftUI

/// Senderliste mit den laufenden Sendungen.
@MainActor
@Observable
final class LiveModel {
    private(set) var channels: [JellyfinItem]?
    private(set) var failure: String?

    private let client: JellyfinClient
    private var loadedAt = Date.distantPast

    init(client: JellyfinClient) {
        self.client = client
    }

    private var cacheKey: String { client.cacheKey("sender") }

    func open() async {
        if channels == nil, let saved: [JellyfinItem] = await DiskCache.load(cacheKey), channels == nil { channels = saved }
        // Das Programm ändert sich laufend, öfter als einmal in der Minute aber nicht.
        if -loadedAt.timeIntervalSinceNow > 60 { await reload() }
    }

    func reload() async {
        do {
            let found = try await client.channels()
            channels = found
            failure = nil
            loadedAt = .now
            DiskCache.save(found, cacheKey)
        } catch {
            if !error.isCancellation, channels == nil { failure = error.localizedDescription }
        }
    }
}

struct LiveTVView: View {
    let client: JellyfinClient
    let model: LiveModel

    #if os(tvOS)
    private static let width: CGFloat = 560
    #else
    private static let width: CGFloat = 320
    #endif

    var body: some View {
        ScrollView {
            // Einmal pro Minute rücken die Balken der laufenden Sendungen weiter.
            TimelineView(.everyMinute) { timeline in
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: Self.width), spacing: 14 * Metrics.gapScale)],
                    spacing: 14 * Metrics.gapScale
                ) {
                    ForEach(model.channels ?? []) { ChannelRow(client: client, channel: $0, now: timeline.date) }
                }
            }
            .padding()
        }
        .themedPage()
        .overlay {
            if let failure = model.failure {
                FailureView(message: failure) { Task { await model.reload() } }
            } else if model.channels == nil {
                ProgressView().controlSize(.large)
            } else if model.channels?.isEmpty == true {
                MascotMessage(
                    title: "Keine Sender",
                    message: "Auf deinem Server ist noch kein Live-TV eingerichtet. Das geht in Jellyfin im Dashboard unter „Live-TV“."
                )
            }
        }
        .task {
            while !Task.isCancelled {
                await model.open()
                try? await Task.sleep(for: .seconds(120))
            }
        }
        #if os(iOS)
        .refreshable { await model.reload() }
        #endif
    }
}

/// Antippen schaltet ein, das Info-Zeichen zeigt, was danach kommt.
private struct ChannelRow: View {
    let client: JellyfinClient
    let channel: JellyfinItem
    let now: Date

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Button { app.play(channel) } label: {
                HStack(spacing: 14) {
                    ChannelLogo(client: client, channel: channel).frame(width: 72, height: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text([channel.channelNumber, channel.title].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(.caption, weight: .bold)).opacity(0.75).lineLimit(1)
                        Text(channel.currentProgram?.title ?? "Keine Programmdaten")
                            .font(.system(.subheadline, weight: .heavy)).lineLimit(2)
                        if let program = channel.currentProgram, let progress = program.progress(at: now) {
                            HStack(spacing: 8) {
                                ProgressView(value: progress).tint(theme.palette.accent.color)
                                if let end = program.end {
                                    Text("bis \(end.formatted(date: .omitted, time: .shortened))").font(.caption2.weight(.semibold))
                                }
                            }
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(channel.title) einschalten")
            NavigationLink(value: channel) {
                Image(systemName: "info.circle").font(.title3.weight(.bold))
                    .frame(minWidth: 40, minHeight: 54).contentShape(Rectangle())
            }
            .accessibilityLabel("Programm von \(channel.title)")
        }
        .buttonStyle(SquishButtonStyle())
        .foregroundStyle(theme.palette.surface.text)
        .padding(10)
        .background(theme.palette.surface.color)
        .themedFrame(cornerRadius: 14)
    }
}

/// Senderlogos sind verschieden breit und oft durchsichtig. Ein heller Grund macht jedes davon sichtbar.
struct ChannelLogo: View {
    let client: JellyfinClient
    let channel: JellyfinItem

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.93))
            if let url = client.imageURL(for: channel, shape: .poster, width: 240) {
                RemoteImage(url: url, fits: true).padding(6)
            } else {
                Text(channel.title.prefix(3).uppercased()).font(.system(.callout, weight: .black)).foregroundStyle(.black.opacity(0.7))
            }
        }
    }
}

/// Programm eines Senders: jetzt und danach.
struct ChannelView: View {
    let client: JellyfinClient
    let channel: JellyfinItem

    @Environment(AppModel.self) private var app
    @State private var programs: [LiveProgram]?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    ChannelLogo(client: client, channel: channel).frame(width: 110, height: 80)
                    Button { app.play(channel) } label: { Label("Einschalten", systemImage: "play.fill") }
                        .buttonStyle(.themedProminent)
                    Spacer(minLength: 0)
                }
                ForEach(programs ?? []) { ProgramRow(program: $0) }
                if programs == nil, failure == nil { ProgressView().frame(maxWidth: .infinity).padding() }
                if programs?.isEmpty == true {
                    Text("Für diesen Sender gibt es keine Programmdaten.").frame(maxWidth: .infinity, alignment: .leading).themedPanel()
                }
                if let failure { Label(failure, systemImage: "exclamationmark.triangle.fill").themedPanel() }
            }
            .padding()
        }
        .themedPage()
        .navigationTitle(channel.title)
        .task { await load() }
    }

    private func load() async {
        do {
            programs = try await client.programs(on: channel.id)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

private struct ProgramRow: View {
    let program: LiveProgram
    @Environment(\.theme) private var theme

    var body: some View {
        let progress = program.progress(at: .now) ?? 0
        HStack(alignment: .top, spacing: 14) {
            Text(program.start?.formatted(date: .omitted, time: .shortened) ?? "–")
                .font(.system(.subheadline, weight: .black).monospacedDigit())
                .frame(minWidth: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(program.title).font(.system(.subheadline, weight: .heavy))
                if let episode = program.episodeTitle { Text(episode).font(.caption.weight(.semibold)).opacity(0.8) }
                if let overview = program.overview, !overview.isEmpty { Text(overview).font(.caption).opacity(0.85).lineLimit(3) }
                if progress > 0, progress < 1 { ProgressView(value: progress).tint(theme.palette.accent.color) }
            }
            Spacer(minLength: 0)
        }
        .themedPanel()
        #if os(tvOS)
        .focusable()
        #endif
    }
}
