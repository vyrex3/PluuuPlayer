import JellyfinKit
import Observation
import SwiftUI

/// Live-TV. „Jetzt" zeigt zu jedem Sender, was läuft und was danach kommt, „Programm" alle Sender auf einer Zeitachse.
struct LiveTVView: View {
    let client: JellyfinClient
    let model: LiveModel

    @Environment(AppModel.self) private var app
    @State private var choice = Preferences.load(LiveChoice.key, default: LiveChoice())
    @State private var term = ""
    @State private var from = Guide.halfHour(.now)
    @State private var followsClock = true
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView {
            // Einmal pro Minute rücken die Balken der laufenden Sendungen weiter.
            TimelineView(.everyMinute) { timeline in
                let now = timeline.date
                let start = followsClock ? Guide.halfHour(now) : from
                LazyVStack(alignment: .leading, spacing: 8 * Metrics.gapScale, pinnedViews: .sectionHeaders) {
                    tools(now, start)
                    if model.failure != nil || model.channels?.isEmpty != false { status }
                    if model.channels?.isEmpty != false {
                        // Ohne Sender gibt es auch keine Zeitachse.
                    } else if choice.showsGuide {
                        Section {
                            ForEach(shown(now)) { GuideRow(client: client, model: model, channel: $0, window: window(start), now: now) }
                        } header: {
                            TimeRuler(window: window(start), now: now)
                        }
                    } else {
                        list(now)
                    }
                }
            }
            .padding()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .themedPage()
        #if DEBUG
        .onAppear { if Demo.screen == .guide { choice.showsGuide = true } }
        #endif
        .task { await app.recordings(for: client).open() }
        .onChange(of: choice) { Preferences.save(choice, LiveChoice.key) }
        .task {
            while !Task.isCancelled {
                model.open()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        #if os(iOS)
        .refreshable { await model.reload() }
        #endif
    }

    /// Steht unter den Knöpfen und nicht darüber, sonst verdeckt die Figur auf dem iPhone die Tage.
    @ViewBuilder
    private var status: some View {
        Group {
            if let failure = model.failure {
                FailureView(message: failure) { model.open(isForced: true) }
            } else if model.channels == nil {
                BusyMascot()
            } else if model.channels?.isEmpty == true, !model.isLoading {
                MascotMessage(
                    title: "Keine Sender",
                    message: "Auf deinem Server ist noch kein Live-TV eingerichtet. Das geht in Jellyfin im Dashboard unter „Live-TV“."
                )
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30)
    }

    private func shown(_ now: Date) -> [JellyfinItem] {
        (model.channels ?? []).filter { channel in
            (!choice.onlyFavorites || channel.userData?.isFavorite == true)
                && Guide.matches(channel, current: term.isEmpty ? nil : model.current(on: channel.id, at: now), term: term)
        }
    }

    // MARK: - Jetzt

    private func list(_ now: Date) -> some View {
        let smallest: CGFloat = Metrics.showsFocusRing ? 560 : 320
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: smallest), spacing: 14 * Metrics.gapScale)], spacing: 14 * Metrics.gapScale) {
            ForEach(shown(now)) { ChannelRow(client: client, model: model, channel: $0, now: now) }
        }
    }

    // MARK: - Leiste

    /// Eine halbe Stunde bekommt so viel Platz, dass in jedes Feld ein Titel passt.
    private var halfHours: Int {
        let isNarrow = width < 600
        let part: CGFloat = Metrics.showsFocusRing ? 300 : isNarrow ? 96 : 165
        return min(max(Int((width - GuideWindow.nameWidth(isNarrow: isNarrow)) / part), 2), 8)
    }

    private func window(_ start: Date) -> GuideWindow { GuideWindow(from: start, halfHours: halfHours, isNarrow: width < 600) }

    private func move(_ start: Date, by steps: Int) {
        let next = start.addingTimeInterval(Double(steps * max(halfHours - 1, 1)) * 1800)
        // Weiter zurück als einen Tag und weiter vor, als der Server das Programm kennt, wäre alles leer.
        guard next > .now.addingTimeInterval(-86400), next < model.guideEnd else { return }
        from = next
        followsClock = false
    }

    /// Ein Knopf für jeden Tag, den der Server schon kennt. Die Uhrzeit bleibt beim Wechsel gleich.
    private func days(_ now: Date, _ start: Date) -> some View {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let count = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: model.guideEnd)).day ?? 0
        return ScrollView(.horizontal) {
            HStack(spacing: 8 * Metrics.gapScale) {
                ForEach(0 ... min(max(count, 0), 14), id: \.self) { number in
                    let day = calendar.date(byAdding: .day, value: number, to: today) ?? today
                    chip(Self.shortDay(day), nil, isOn: calendar.isDate(start, inSameDayAs: day)) {
                        followsClock = number == 0
                        let time = calendar.dateComponents([.hour, .minute], from: start)
                        from = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? day
                    }
                }
            }
            .padding(.vertical, 4 + Metrics.ringInset)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    static func shortDay(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Heute" }
        if calendar.isDateInTomorrow(day) { return "Morgen" }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.defaultDigits))
    }

    @ViewBuilder
    private func tools(_ now: Date, _ start: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 10 * Metrics.gapScale) {
                chip("Jetzt", "dot.radiowaves.left.and.right", isOn: !choice.showsGuide) { choice.showsGuide = false }
                chip("Programm", "calendar", isOn: choice.showsGuide) { choice.showsGuide = true }
                NavigationLink(value: AppRoute.recordings) { Label("Aufnahmen", systemImage: "record.circle") }.buttonStyle(.themed)
                if choice.onlyFavorites || model.channels?.contains(where: { $0.userData?.isFavorite == true }) == true {
                    chip("Lieblingssender", "star.fill", isOn: choice.onlyFavorites) { choice.onlyFavorites.toggle() }
                }
            }
            TextField("Sender suchen", text: $term)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                #if os(iOS)
                .padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                #endif
                .frame(maxWidth: 460 * Metrics.controlScale)
            if choice.showsGuide {
                let evening = Guide.halfHour(Guide.evening(now))
                FlowLayout(spacing: 10 * Metrics.gapScale) {
                    chip("Früher", "chevron.left", isOn: false, showsTitle: false) { move(start, by: -1) }
                    chip("Jetzt läuft", nil, isOn: followsClock) { followsClock = true }
                    chip("20:15", nil, isOn: !followsClock && start == evening) {
                        from = evening
                        followsClock = false
                    }
                    chip("Später", "chevron.right", isOn: false, showsTitle: false) { move(start, by: 1) }
                    Text(Self.day(start)).font(.headline.weight(.heavy)).padding(.vertical, 10)
                }
                days(now, start)
            }
            if let failure = model.programFailure { Text("Das Programm lädt gerade nicht: \(failure)").font(.caption.weight(.semibold)).opacity(0.85) }
            if model.channels?.isEmpty == false, !model.isLoading, shown(now).isEmpty {
                Text(choice.onlyFavorites ? "Lieblingssender legst du in Jellyfin mit dem Herz fest." : "So heißt kein Sender und keine laufende Sendung.").font(.callout.bold())
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func chip(_ title: String, _ symbol: String?, isOn: Bool, showsTitle: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let symbol, showsTitle { Label(title, systemImage: symbol) } else if let symbol { Image(systemName: symbol) } else { Text(title) }
        }
        .buttonStyle(ThemedButtonStyle(isProminent: isOn))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Heute" }
        if calendar.isDateInTomorrow(date) { return "Morgen" }
        if calendar.isDateInYesterday(date) { return "Gestern" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

extension Date {
    /// Uhrzeit mit Stunde und Minute.
    var clock: String { formatted(date: .omitted, time: .shortened) }
}

/// Ein Sender mit der laufenden und der nächsten Sendung. Antippen schaltet ein, das Info-Zeichen zeigt das ganze Programm.
private struct ChannelRow: View {
    let client: JellyfinClient
    let model: LiveModel
    let channel: JellyfinItem
    let now: Date

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let program = model.current(on: channel.id, at: now), next = model.next(on: channel.id, after: now)
        HStack(spacing: 6) {
            Button { app.play(model.withProgram(channel)) } label: {
                HStack(spacing: 14) {
                    ChannelLogo(client: client, channel: channel).frame(width: 72, height: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if app.recordings(for: client).running(on: channel.id, at: now) != nil {
                                Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityLabel("Nimmt auf")
                            }
                            Text([channel.channelNumber, channel.title].compactMap { $0 }.joined(separator: " · ")).opacity(0.75)
                        }
                        .font(.system(.caption, weight: .bold))
                        Text(program?.title ?? (model.programs(on: channel.id) == nil ? "Programm lädt …" : "Keine Programmdaten"))
                            .font(.system(.subheadline, weight: .heavy))
                        if let program, let progress = program.progress(at: now) {
                            HStack(spacing: 8) {
                                ProgressView(value: progress).tint(theme.palette.accent.color)
                                if let end = program.end { Text("bis \(end.clock)").font(.caption2.weight(.semibold)) }
                            }
                        }
                        if let next, let start = next.start { Text("\(start.clock)  \(next.title)").font(.caption.weight(.semibold)).opacity(0.8) }
                    }
                    .lineLimit(1)
                    // Alle Kästen sind gleich hoch, auch ohne Programm. Sonst springt die Liste, während es lädt.
                    .frame(minHeight: 78 * Metrics.controlScale)
                    Spacer(minLength: 0)
                    if let program, let cover = client.imageURL(for: program, width: 200) {
                        RemoteImage(url: cover).frame(width: 52 * Metrics.controlScale, height: 74 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 8))
                    }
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
        .onAppear { model.need([channel.id], from: .now, to: .now.addingTimeInterval(14400)) }
        .onChange(of: now) { model.need([channel.id], from: .now, to: .now.addingTimeInterval(7200)) }
    }
}

// MARK: - Programmübersicht

/// Der Ausschnitt, den die Programmübersicht zeigt.
struct GuideWindow: Equatable {
    let from: Date
    let halfHours: Int
    let isNarrow: Bool

    var span: TimeInterval { Double(halfHours) * 1800 }
    var nameWidth: CGFloat { Self.nameWidth(isNarrow: isNarrow) }
    static func nameWidth(isNarrow: Bool) -> CGFloat { Metrics.showsFocusRing ? 330 : isNarrow ? 88 : 190 }

    /// Stelle eines Zeitpunkts von 0 bis 1. nil außerhalb des Ausschnitts.
    func part(of time: Date) -> Double? {
        let part = time.timeIntervalSince(from) / span
        return part > 0 && part < 1 ? part : nil
    }
}

/// Setzt jedes Kind nach seinem Anteil an der Breite. Breite 0 heißt: so breit wie nötig.
private struct TimeRow: Layout {
    let places: [(start: Double, width: Double)]
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 300, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (place, view) in zip(places, subviews) {
            let size = ProposedViewSize(width: place.width > 0 ? place.width * bounds.width : nil, height: bounds.height)
            view.place(at: CGPoint(x: bounds.minX + place.start * bounds.width, y: bounds.minY), proposal: size)
        }
    }
}

/// Uhrzeiten über der Übersicht, zu jeder halben Stunde eine. Bleibt beim Scrollen oben stehen.
private struct TimeRuler: View {
    let window: GuideWindow
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        let count = window.halfHours, part = window.part(of: now)
        TimeRow(places: (0 ..< count).map { (Double($0) / Double(count), 1 / Double(count)) } + (part.map { [($0, 0)] } ?? []), height: 26 * Metrics.controlScale) {
            ForEach(0 ..< count, id: \.self) { index in
                // Wo die aktuelle Uhrzeit steht, ist für die halbe Stunde daneben kein Platz mehr.
                let isCovered = part.map { abs($0 * Double(count) - Double(index)) < 0.4 } ?? false
                Text(window.from.addingTimeInterval(Double(index) * 1800).clock).font(.footnote.bold()).opacity(isCovered ? 0 : 0.85)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            if part != nil {
                Text(now.clock).font(.footnote.weight(.black)).fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(theme.palette.accent.color, in: Capsule()).foregroundStyle(theme.palette.accent.text)
            }
        }
        .padding(.leading, window.nameWidth)
        .padding(.vertical, 4)
        .background(theme.palette.background.color.opacity(0.92))
    }
}

/// Ein Sender: links Logo und Name, rechts die Sendungen so breit, wie sie dauern.
private struct GuideRow: View {
    let client: JellyfinClient
    let model: LiveModel
    let channel: JellyfinItem
    let window: GuideWindow
    let now: Date

    @Environment(\.theme) private var theme

    var body: some View {
        let programs = model.programs(on: channel.id)
        let cells = Guide.cells(programs ?? [], from: window.from, span: window.span)
        let part = window.part(of: now)
        HStack(spacing: 0) {
            NavigationLink(value: channel) { name }
                .buttonStyle(SquishButtonStyle())
                .accessibilityLabel("Programm von \(channel.title)")
                .frame(width: window.nameWidth, alignment: .leading)
            // Der Strich für „jetzt“ liegt hinter den Feldern, sonst ginge er mitten durch die Titel.
            TimeRow(places: (part.map { [($0, 0)] } ?? []) + cells.map { ($0.start, $0.width) }, height: 62 * Metrics.controlScale) {
                if part != nil { theme.palette.accent.color.frame(width: 3).allowsHitTesting(false) }
                ForEach(cells, id: \.self) { GuideCellView(client: client, model: model, channel: channel, cell: $0, isLoading: programs == nil, isNarrow: window.isNarrow, now: now) }
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
        .onAppear(perform: need)
        .onChange(of: window) { need() }
    }

    /// Etwas mehr als nötig, dann ist beim Weiterblättern schon alles da.
    private func need() {
        model.need([channel.id], from: min(window.from, .now), to: window.from.addingTimeInterval(window.span + 3600))
    }

    @ViewBuilder
    private var name: some View {
        if window.isNarrow {
            VStack(spacing: 2) {
                ChannelLogo(client: client, channel: channel).frame(width: 56, height: 38)
                Text(channel.title).font(.caption2.weight(.heavy)).lineLimit(1)
            }
            .frame(width: window.nameWidth - 8)
        } else {
            HStack(spacing: 10) {
                ChannelLogo(client: client, channel: channel).frame(width: 62 * Metrics.controlScale, height: 46 * Metrics.controlScale)
                VStack(alignment: .leading, spacing: 1) {
                    if let number = channel.channelNumber { Text(number).font(.caption2.bold()).opacity(0.7) }
                    Text(channel.title).font(.footnote.weight(.heavy)).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
        }
    }
}

private struct GuideCellView: View {
    let client: JellyfinClient
    let model: LiveModel
    let channel: JellyfinItem
    let cell: GuideCell
    let isLoading: Bool
    let isNarrow: Bool
    let now: Date

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        // Was läuft, schaltet ein Druck ein. Alles andere zeigt die Sendung mit Beschreibung und dem Knopf zum Aufnehmen.
        Group {
            if isRunning {
                Button { app.play(model.withProgram(channel)) } label: { label }
            } else if let program = cell.program {
                Button { app.programRequest = ProgramRequest(channel: channel, program: program) } label: { label }
            } else {
                NavigationLink(value: channel) { label }
            }
        }
        .buttonStyle(SquishButtonStyle())
        .padding(.trailing, 4)
        .accessibilityLabel([channel.title, cell.program?.start?.clock, text].compactMap { $0 }.joined(separator: ", "))
    }

    private var isRunning: Bool {
        guard let start = cell.program?.start, let end = cell.program?.end else { return false }
        return start <= now && end > now
    }

    private var text: String { cell.program?.title ?? (isLoading ? "Programm lädt …" : "Keine Angaben") }

    private var label: some View {
        let isEmpty = cell.program == nil
        let colors = isRunning ? theme.palette.accent : theme.palette.surface
        let shape = RoundedRectangle(cornerRadius: 9)
        // In einem schmalen Feld würde der Umbruch mitten im Wort trennen. Eine Zeile mit Auslassung liest sich besser.
        let lines = isEmpty || cell.width < (isNarrow ? 0.34 : 0.12) ? 1 : 2
        let isRecorded = cell.program.map { app.recordings(for: client).timer(for: $0) != nil } ?? false
        let cover = isNarrow || cell.width < 0.24 ? nil : cell.program.flatMap { client.imageURL(for: $0, width: 120) }
        let texts = VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if isRecorded { Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityLabel("Wird aufgenommen") }
                Text(text).lineLimit(lines).minimumScaleFactor(0.8)
            }
            .font(.system(.footnote, weight: .heavy))
            if let start = cell.program?.start, let end = cell.program?.end, cell.width > (isNarrow ? 0.14 : 0.07) {
                // In schmalen Feldern steht nur der Anfang, denn das Ende wäre abgeschnitten.
                Text(cell.width > (isNarrow ? 0.35 : 0.2) ? "\(start.clock) – \(end.clock)" : start.clock).font(.caption2.weight(.semibold)).opacity(0.8).lineLimit(1)
            }
        }
        .multilineTextAlignment(.leading)
        return HStack(spacing: 8) {
            if let cover { RemoteImage(url: cover).frame(width: 36 * Metrics.controlScale, height: 52 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 6)) }
            texts
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(colors.text)
        .background(colors.color.opacity(isEmpty ? 0.35 : 1), in: shape)
        .overlay { shape.strokeBorder(theme.outline.opacity(isEmpty ? 0.25 : 1), lineWidth: 1.5) }
        .contentShape(shape)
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
                Text(channel.title.prefix(3).uppercased()).font(.system(.callout, weight: .black)).foregroundStyle(.black.opacity(0.7)).lineLimit(1)
            }
        }
    }
}

// MARK: - Ein Sender

/// Programm eines Senders: jetzt und danach.
struct ChannelView: View {
    let client: JellyfinClient
    let channel: JellyfinItem

    @Environment(AppModel.self) private var app
    @State private var programs: [LiveProgram]?
    @State private var failure: String?
    @State private var message: String?
    /// Gewählter Tag. nil: ab jetzt.
    @State private var day: Date?

    private var days: [Date] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        return Set((programs ?? []).compactMap { $0.start.map(calendar.startOfDay) }).filter { $0 >= today }.sorted()
    }

    /// Das ganze Programm auf einmal wären über tausend Zeilen. Die Nacht gehört noch zum Abend davor.
    private var shown: [LiveProgram] {
        let start = day ?? Calendar.current.startOfDay(for: .now), end = start.addingTimeInterval(29 * 3600)
        return (programs ?? []).filter { program in program.start.map { $0 < end && ($0 >= start || day == nil) } ?? false }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    ChannelLogo(client: client, channel: channel).frame(width: 110, height: 80)
                    Button(action: play) { Label("Einschalten", systemImage: "play.fill") }.buttonStyle(.themedProminent)
                    Spacer(minLength: 0)
                }
                if let message { Label(message, systemImage: "exclamationmark.triangle.fill").themedPanel() }
                if days.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8 * Metrics.gapScale) {
                            ForEach(days, id: \.self) { date in
                                let isOn = Calendar.current.isDate(date, inSameDayAs: day ?? .now)
                                Button(LiveTVView.shortDay(date)) { day = Calendar.current.isDateInToday(date) ? nil : date }.buttonStyle(ThemedButtonStyle(isProminent: isOn))
                                    .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 4 + Metrics.ringInset)
                    }
                    .scrollIndicators(.hidden).scrollClipDisabled()
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, program in
                    // Beginnt mit dieser Sendung ein neuer Tag, steht er darüber.
                    if index > 0, let start = program.start, let before = shown[index - 1].start, !Calendar.current.isDate(start, inSameDayAs: before) {
                        SectionTitle(LiveTVView.day(start))
                    }
                    ProgramRow(client: client, channel: channel, program: program) { message = $0 }
                }
                if programs == nil, failure == nil { ProgressView().frame(maxWidth: .infinity).padding() }
                if programs?.isEmpty == true {
                    Text("Für diesen Sender gibt es keine Programmdaten.").frame(maxWidth: .infinity, alignment: .leading).themedPanel()
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").themedPanel()
                    Button("Erneut versuchen") { Task { await load() } }.buttonStyle(.themedProminent)
                }
            }
            .padding()
        }
        .themedPage()
        .navigationTitle(channel.title)
        .task { await load() }
        .task { await app.recordings(for: client).open() }
    }

    private func play() {
        var channel = channel
        channel.currentProgram = Guide.current(programs ?? [], at: .now) ?? app.program(on: channel)
        app.play(channel)
    }

    private func load() async {
        failure = nil
        do {
            programs = try await client.programs(on: channel.id)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }
}

private struct ProgramRow: View {
    let client: JellyfinClient
    let channel: JellyfinItem
    let program: LiveProgram
    let say: (String?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button { app.programRequest = ProgramRequest(channel: channel, program: program) } label: { info }.buttonStyle(SquishButtonStyle())
            RecordButton(client: client, program: program, isCompact: true, say: say)
        }
        .themedPanel()
    }

    private var info: some View {
        let progress = program.progress(at: .now) ?? 0
        return HStack(alignment: .top, spacing: 14) {
            Text(program.start?.clock ?? "–")
                .font(.system(.subheadline, weight: .black).monospacedDigit())
                .frame(minWidth: 52, alignment: .leading)
            if let cover = client.imageURL(for: program, width: 200) {
                RemoteImage(url: cover).frame(width: 56 * Metrics.controlScale, height: 80 * Metrics.controlScale).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(program.title).font(.system(.subheadline, weight: .heavy))
                if let episode = program.episodeTitle { Text(episode).font(.caption.weight(.semibold)).opacity(0.8) }
                if let overview = program.overview, !overview.isEmpty { Text(overview).font(.caption).opacity(0.85).lineLimit(3) }
                if progress > 0, progress < 1 { ProgressView(value: progress).tint(theme.palette.accent.color) }
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }
}
