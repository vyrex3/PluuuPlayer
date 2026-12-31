import Foundation
import JellyfinKit
import Observation

/// Was die Watch Party vom Player braucht.
@MainActor
protocol PartyPlayer: AnyObject {
    var itemId: String? { get }
    var position: Double { get }
    var isPaused: Bool { get }
    var isFinished: Bool { get }
    /// Genug geladen, um sofort loszulaufen.
    var isReady: Bool { get }
    /// Der Titel ließ sich nicht abspielen.
    var hasFailed: Bool { get }
    /// Bekommt Pause und Spulen, bevor sie wirken. true: Die Watch Party kümmert sich darum.
    var wishes: ((PlayerWish) -> Bool)? { get set }
    /// Der nächste Titel startet angehalten und wartet auf die anderen.
    var startsPaused: Bool { get set }
    func applyPause(_ isPaused: Bool)
    func applySeek(_ seconds: Double)
    func applySpeed(_ speed: Double)
}

enum PlayerWish { case pause(Bool), seek(Double), speed }

/// Watch Party: Mehrere Geräte am selben Server schauen gemeinsam. Einer eröffnet sie, die anderen treten mit dem Code bei. Pause, Weiter und Spulen gelten für alle.
@MainActor
@Observable
final class PartyCenter {
    enum Phase { case none, joining, active }

    private(set) var phase = Phase.none
    private(set) var code: String?
    private(set) var members: [String] = []
    private(set) var failure: String?
    /// Die Gruppe wartet, bis bei allen genug geladen ist.
    private(set) var isWaiting = false
    private var entry: PartyQueue.Entry?
    private(set) var isPlayerOpen = false

    /// Die Gruppe schaut ab jetzt diesen Titel, von dieser Stelle an.
    @ObservationIgnored var opened: ((JellyfinItem, Double) -> Void)?
    /// Kurze Meldung, zum Beispiel „Theo ist dabei".
    @ObservationIgnored var said: ((String) -> Void)?

    @ObservationIgnored private weak var player: (any PartyPlayer)?
    @ObservationIgnored private var client: JellyfinClient?
    @ObservationIgnored private var clock = PartyClock()
    @ObservationIgnored private var groupId: String?
    @ObservationIgnored private var queue: PartyQueue?
    @ObservationIgnored private var last: PartyCommand?
    /// Ab wann und von welcher Stelle an der Film bei allen läuft. nil: angehalten.
    @ObservationIgnored private var running: (seconds: Double, at: Date)?
    /// Wohin der Player springen sollte. Kleine Abweichungen beim Springen zählen nicht.
    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var owesReady = false
    @ObservationIgnored private var readyAfter = Date.distantPast
    @ObservationIgnored private var stuckSince: Date?
    @ObservationIgnored private var jumpedAt = Date.distantPast
    @ObservationIgnored private var measuredAt: Date?
    @ObservationIgnored private var isPaced = false
    @ObservationIgnored private var isReturning = false
    /// Die Gruppe wartet nicht auf dieses Gerät, weil der Player zu ist oder der Titel hier nicht läuft.
    @ObservationIgnored private var isAside = false
    /// Zählt Befehle und Beitritte mit. So erkennt Verspätetes, dass es überholt ist.
    @ObservationIgnored private var order = 0
    @ObservationIgnored private var run = 0
    /// Zählt die Titelwünsche. Der letzte gewinnt, egal in welcher Reihenfolge die Antworten kommen.
    @ObservationIgnored private var plays = 0
    /// Beitreten, Wiedereinsteigen und Verlassen dürfen sich auf dem Server nicht überholen.
    @ObservationIgnored private var membership: Task<Void, Never>?
    @ObservationIgnored private var beat: Task<Void, Never>?

    init(player: (any PartyPlayer)?) { self.player = player }

    var isActive: Bool { phase == .active }
    /// Die Gruppe schaut etwas, aber der Player ist hier zu.
    var canReturn: Bool { isActive && entry != nil && !isPlayerOpen }
    private var isFollowing: Bool {
        guard isActive, !isAside, let entry, let id = player?.itemId else { return false }
        return plainID(id) == entry.itemId
    }

    // MARK: - Beitreten und gehen

    func start(_ client: JellyfinClient) async { await enter(client, PartyCode.new(), isNew: true) }
    func join(_ client: JellyfinClient, _ code: String) async { await enter(client, PartyCode.clean(code), isNew: false) }

    private func enter(_ client: JellyfinClient, _ code: String, isNew: Bool) async {
        guard phase != .joining else { return }
        if isActive { await leave() }
        run += 1
        let current = run
        (phase, self.code, failure, members, self.client) = (.joining, code, nil, [], client)
        do {
            guard code.count == PartyCode.length else { throw PartyError("Der Code hat \(PartyCode.length) Zeichen.") }
            let allowed = try await client.permissions()
            guard current == run else { return }
            guard allowed.parties, !isNew || allowed.startsParties else {
                throw PartyError("Dein Benutzer darf auf diesem Server keine Watch Party machen. Der Verwalter kann es in Jellyfin bei deinem Benutzer unter „SyncPlay“ erlauben.")
            }
            let measured = try await client.measured(PartyClock())
            guard current == run else { return }
            clock = measured
            try await inOrder { [self] in
                guard current == run else { return }
                if isNew { try await client.startParty(code) }
                guard let group = PartyCode.find(code, in: try await client.parties()) else {
                    throw PartyError("Zu diesem Code gibt es keine Watch Party. Prüfe den Code, und ob die App bei dem, der eingeladen hat, offen und am selben Server angemeldet ist.")
                }
                guard current == run else { return }
                groupId = group.groupId
                if !isNew { try await client.joinParty(group.groupId) }
                // Meist war die Meldung vom Server schon da. Sie kennt auch dieses Gerät, die Liste von vorhin noch nicht.
                if current == run, phase != .active { begin(group) }
            }
        } catch {
            if current == run { end(error.localizedDescription) }
        }
    }

    private func inOrder(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let before = membership
        let task = Task {
            await before?.value
            try await work()
        }
        membership = Task { _ = try? await task.value }
        try await task.value
    }

    private func begin(_ group: PartyGroup) {
        if phase != .active {
            phase = .active
            player?.wishes = { [weak self] in self?.wish($0) ?? false }
            beat = Task { [weak self] in
                while !Task.isCancelled {
                    self?.tick()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        members = group.participants ?? members
    }

    func leave() async {
        let client = client, wasIn = phase != .none
        end(nil)
        guard wasIn, let client else { return }
        try? await inOrder { try await client.leaveParty() }
    }

    private func end(_ failure: String?) {
        run += 1
        order += 1
        beat?.cancel()
        beat = nil
        if isPaced { player?.applySpeed(1) }
        player?.wishes = nil
        player?.startsPaused = false
        (phase, code, self.failure, members, isWaiting) = (.none, nil, failure, [], false)
        (groupId, queue, entry, last, running, wanted, stuckSince) = (nil, nil, nil, nil, nil, nil, nil)
        (owesReady, isPaced, isReturning, isAside, client) = (false, false, false, false, nil)
        (jumpedAt, measuredAt) = (.distantPast, nil)
    }

    /// Steigt nach dem Schließen des Players oder einem Abriss der Leitung wieder ein. War man allein, hat der Server die Gruppe inzwischen gelöscht. Dann
    /// entsteht sie mit demselben Code neu, denn vielleicht hat ihn gerade jemand bekommen.
    func comeBack() {
        guard let code, let client, isActive, !isReturning else { return }
        let before = entry, current = run
        entry = nil
        isReturning = true
        Task {
            do {
                try await inOrder { [self] in
                    guard current == run else { return }
                    var group = PartyCode.find(code, in: try await client.parties())
                    guard current == run else { return }
                    if let group { try await client.joinParty(group.groupId) } else {
                        try await client.startParty(code)
                        group = PartyCode.find(code, in: try await client.parties())
                    }
                    guard current == run else { return }
                    if let group { groupId = group.groupId }
                    try await client.partyIgnoresMe(false)
                    isAside = false
                }
            } catch {
                guard current == run else { return }
                // Der Weg zurück bleibt offen. Kam inzwischen etwas Neues, gilt das.
                if entry == nil { entry = before }
                said?(error.localizedDescription)
            }
            if current == run { isReturning = false }
        }
    }

    /// Nach einem Abriss kennt der Server dieses Gerät nicht mehr als Teil der Gruppe.
    func reconnected() { if isActive { comeBack() } }

    func playerOpened() { isPlayerOpen = true }

    /// Wer den Player schließt, bleibt in der Party, hält die anderen aber nicht auf.
    func playerClosed() {
        isPlayerOpen = false
        standAside(true)
    }

    /// Hält die Gruppe nicht länger auf, oder macht wieder mit. Der Reihe nach, sonst könnte beim Server das Falsche übrig bleiben.
    private func standAside(_ aside: Bool) {
        guard isActive, aside != isAside, let client else { return }
        isAside = aside
        if aside { (owesReady, running, wanted, stuckSince) = (false, nil, nil, nil) }
        order += 1
        membership = Task { [before = membership] in
            await before?.value
            try? await client.partyIgnoresMe(aside)
        }
    }

    /// Im Hintergrund hält das System den Film oft an. Zurück in der App geht es dort weiter, wo die anderen sind.
    func woke() {
        guard isFollowing, let running, let player, player.isPaused, !owesReady else { return }
        jumpedAt = .now
        player.applySeek(running.seconds + max(clock.toServer(.now).timeIntervalSince(running.at), 0))
        player.applyPause(false)
    }

    #if DEBUG
    /// Beispiel für Screenshots.
    func showDemo(code: String, members: [String]) { (phase, self.code, self.members) = (.active, code, members) }
    #endif

    // MARK: - Abspielen

    /// Schlägt der ganzen Gruppe einen Titel vor. Bei Serien folgen die nächsten Folgen von selbst.
    func play(_ item: JellyfinItem, from seconds: Double) {
        guard let client, isActive else { return }
        plays += 1
        let before = queue?.lastUpdate, current = run, wish = plays
        func isWanted() -> Bool { current == run && wish == plays && isActive }
        Task {
            do {
                let following = item.kind == .episode ? try await client.episodes(after: item, limit: 25).map(\.id) : []
                guard isWanted() else { return }
                try await client.setPartyQueue([item.id] + following, startSeconds: seconds)
            } catch {
                if isWanted() { said?(error.localizedDescription) }
                return
            }
            // Der Server lehnt still ab, wenn jemand in der Gruppe den Titel nicht sehen darf.
            try? await Task.sleep(for: .seconds(6))
            if isWanted(), queue?.lastUpdate == before { said?("Das ging nicht. Vielleicht darf jemand in der Party diesen Titel auf dem Server nicht sehen.") }
        }
    }

    /// true: Die Gruppe macht von selbst mit der nächsten Folge weiter.
    func next() -> Bool {
        guard isFollowing, let entry, let queue, queue.index + 1 < queue.playlist.count else { return false }
        send { try await $0.partyNext(entry.playlistItemId) }
        return true
    }

    private func wish(_ wish: PlayerWish) -> Bool {
        guard isFollowing else { return false }
        send { client in
            switch wish {
            case .pause(let isPaused): try await isPaused ? client.partyPause() : client.partyUnpause()
            case .seek(let seconds): try await client.partySeek(seconds)
            case .speed: break
            }
        }
        return true
    }

    // MARK: - Nachrichten vom Server

    func receive(_ type: String, _ data: RawJSON) {
        guard phase != .none else { return }
        if type == "SyncPlayCommand", let command = PartyCommand.read(data) { follow(command) }
        if type == "SyncPlayGroupUpdate", let news = PartyNews.read(data) { hear(news) }
    }

    private func hear(_ news: PartyNews) {
        switch news {
        case .joined(let group):
            // Nach dem Wiedereinstieg kann die Gruppe eine neue Kennung haben, der Code bleibt.
            guard group.groupId == groupId || code != nil && PartyCode.of(group) == code else { return }
            groupId = group.groupId
            begin(group)
        case .userJoined(let name):
            if !members.contains(name) { members.append(name) }
            said?("\(name) ist dabei")
        case .userLeft(let name):
            said?("\(name) ist gegangen")
            // Derselbe Benutzer kann mit zwei Geräten dabei sein. Wer noch da ist, weiß nur der Server.
            send { [weak self] client in
                let groups = try await client.parties()
                if let members = groups.first(where: { $0.groupId == self?.groupId })?.participants { self?.members = members }
            }
        case .stateChanged(let state, _): isWaiting = state == "Waiting"
        case .queueChanged(let queue): open(queue)
        case .gone(let reason, let endsParty): if endsParty { end(reason) } else { said?(reason) }
        case .left: if isActive { comeBack() }
        }
    }

    private func open(_ new: PartyQueue) {
        if let known = queue?.lastUpdate, let update = new.lastUpdate, update < known { return }
        queue = new
        guard let next = new.current, let player else { return }
        // Umsortieren und Anhängen ändert nichts an dem, was gerade läuft.
        let isKnown = next == entry && player.itemId != nil, isSame = isKnown && !isAside
        if isKnown, !["NewPlaylist", "SetCurrentItem", "NextItem", "PreviousItem"].contains(new.reason) { return }
        order += 1
        entry = next
        (running, last, wanted, owesReady, readyAfter) = (nil, nil, new.startSeconds, true, .now.addingTimeInterval(0.4))
        if isSame {
            player.applyPause(true)
            player.applySeek(new.startSeconds)
            return
        }
        guard let client else { return }
        Task {
            do {
                let item = try await client.item(next.itemId)
                guard entry == next else { return }
                standAside(false)
                (owesReady, wanted) = (true, new.startSeconds)
                player.startsPaused = true
                opened?(item, new.startSeconds)
            } catch {
                guard entry == next else { return }
                // Sonst warten die anderen endlos auf dieses Gerät.
                player.applyPause(true)
                standAside(true)
                said?("Dieser Titel lässt sich hier nicht laden, die anderen schauen ohne dich weiter. \(error.localizedDescription)")
            }
        }
    }

    private func follow(_ command: PartyCommand) {
        guard isFollowing, let entry, let player, command.playlistItemId == entry.playlistItemId, command != last else { return }
        if let last, command.emittedAt < last.emittedAt { return }
        last = command
        order += 1
        let delay = clock.toLocal(command.at).timeIntervalSinceNow
        switch command.action {
        case .unpause:
            running = (command.seconds, command.at)
            (owesReady, wanted, isWaiting) = (false, nil, false)
            // Zu spät dran? Dann gleich dorthin, wo die anderen schon sind.
            let target = command.seconds + max(-delay, 0)
            if abs(player.position - target) > (delay > 0 ? 0.3 : 0.6) { player.applySeek(target) }
            after(delay) { player.applyPause(false) }
        case .pause:
            running = nil
            after(delay) {
                player.applyPause(true)
                if abs(player.position - command.seconds) > 0.2 { player.applySeek(command.seconds) }
            }
        case .seek:
            (running, wanted, owesReady, readyAfter) = (nil, command.seconds, true, .now.addingTimeInterval(0.3))
            player.applyPause(true)
            player.applySeek(command.seconds)
        case .stop:
            running = nil
            player.applyPause(true)
        }
    }

    private func after(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        guard delay > 0.005 else { return action() }
        let current = order
        Task {
            try? await Task.sleep(for: .seconds(min(delay, 30)), tolerance: .zero)
            if current == order { action() }
        }
    }

    // MARK: - Takt

    private func tick() {
        let now = Date.now
        if now.timeIntervalSince(measuredAt ?? .distantPast) > (clock.isSet && measuredAt != nil ? 20 : 2) {
            measuredAt = now
            send { [weak self] client in
                guard let clock = self?.clock else { return }
                self?.clock = try await client.measured(clock)
            }
        }
        // Nach „Erneut versuchen“ läuft der Titel hier doch noch.
        if isAside, isPlayerOpen, !isReturning, let entry, let player, player.isReady, let id = player.itemId, plainID(id) == entry.itemId {
            standAside(false)
            (owesReady, readyAfter) = (true, .now)
        }
        guard isFollowing, let entry, let player else { return }
        if player.hasFailed {
            standAside(true)
            said?("Dieser Titel läuft hier nicht. Die anderen schauen ohne dich weiter.")
            return
        }
        if owesReady {
            guard player.isReady, now > readyAfter else { return }
            owesReady = false
            stuckSince = nil
            player.startsPaused = false
            let position = player.position
            report(isReady: true, at: wanted.flatMap { abs(position - $0) < 3 ? $0 : nil } ?? position, isPlaying: !player.isPaused, entry)
            return
        }
        guard let running, !player.isFinished else { return }
        guard player.isReady else {
            // Ein kurzer Ruckler ist kein Grund, alle anzuhalten.
            if let stuckSince {
                guard now.timeIntervalSince(stuckSince) > 1.5, now.timeIntervalSince(jumpedAt) > 4 else { return }
                (owesReady, wanted) = (true, nil)
                report(isReady: false, at: player.position, isPlaying: true, entry)
            } else { stuckSince = now }
            return
        }
        stuckSince = nil
        let since = clock.toServer(now).timeIntervalSince(running.at)
        guard !player.isPaused, since > 1.5, now.timeIntervalSince(jumpedAt) > 3 else { return }
        switch PartyStep.next(position: player.position, wanted: running.seconds + since, isPaced: isPaced) {
        case .pace(let speed):
            isPaced = true
            player.applySpeed(speed)
        case .jump(let seconds):
            jumpedAt = now
            player.applySeek(seconds)
        case .stay:
            if isPaced { player.applySpeed(1) }
            isPaced = false
        }
    }

    private func report(isReady: Bool, at seconds: Double, isPlaying: Bool, _ entry: PartyQueue.Entry) {
        let time = clock.toServer(.now)
        send { try await $0.reportParty(isReady: isReady, serverTime: time, seconds: seconds, isPlaying: isPlaying, playlistItemId: entry.playlistItemId) }
    }

    /// Schickt etwas an den Server. Klappt es nicht, gleicht der nächste Takt es aus.
    private func send(_ request: @escaping @MainActor (JellyfinClient) async throws -> Void) {
        guard let client else { return }
        Task { try? await request(client) }
    }
}

struct PartyError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
