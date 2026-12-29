import Foundation
import FoundationNetworking
import JellyfinKit

/// Prüft Fernsteuerung, Watch Party und Aufnahmen der App gegen einen echten Jellyfin-Server, auf Linux und ohne Bild.
/// Die anderen Geräte spielt `Windows/Scripts/cloud/echter_server.py`. Statt der Player-Engine läuft hier nur eine Uhr.
@MainActor
final class ClockPlayer: PartyPlayer {
    var item: JellyfinItem?
    var itemId: String? { item?.id }
    var isPaused = true
    var isFinished = false
    var isReady: Bool { item != nil && Date.now > readyAt }
    var wishes: ((PlayerWish) -> Bool)?
    var startsPaused = false
    private(set) var speed = 1.0
    private var readyAt = Date.distantPast
    private var base = (seconds: 0.0, at: Date.now)

    var position: Double { base.seconds + (isPaused ? 0 : max(Date.now.timeIntervalSince(base.at), 0) * speed) }

    private func settle(at seconds: Double) { base = (seconds, .now) }

    func load(_ item: JellyfinItem, at seconds: Double) {
        self.item = item
        isPaused = startsPaused
        readyAt = .now.addingTimeInterval(1)
        settle(at: seconds)
    }

    func applyPause(_ isPaused: Bool) {
        settle(at: position)
        self.isPaused = isPaused
    }

    func applySeek(_ seconds: Double) {
        settle(at: seconds)
        readyAt = .now.addingTimeInterval(0.4)
    }

    func applySpeed(_ speed: Double) {
        settle(at: position)
        self.speed = speed
    }
}

extension Optional {
    func asyncMap<Result>(_ change: (Wrapped) async throws -> Result) async rethrows -> Result? {
        guard let self else { return nil }
        return try await change(self)
    }
}

/// Unabhängige Proben mit vorbereiteten Antworten und ohne Nutzerdaten.
final class TestAntwort: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var counts: [String: Int] = [:]
    static func count(_ path: String, increment: Bool = false) -> Int {
        lock.lock()
        defer { lock.unlock() }
        if increment { counts[path, default: 0] += 1 }
        return counts[path] ?? 0
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let n = Self.count(url.path, increment: true)
        var code = 200
        var data = "{}"
        var delay = 0.0
        switch url.path {
        case "/SyncPlay/List":
            if n == 2 { code = 503 }
            else { data = #"[{"GroupId":"g","GroupName":"Pluuu ABCDE"}]"# }
        case "/Items/film": data = #"{"Id":"film","Type":"Movie","Name":"Film"}"#
        case "/Sessions": data = #"[{"Id":"B","SupportsRemoteControl":true}]"#
        case "/LiveTv/Recordings": data = #"{"Items":[]}"#
        case "/LiveTv/Timers":
            delay = n == 1 ? 1.3 : 0
            data = n == 1 ? #"{"Items":[{"Id":"alt","Status":"New"}]}"# : #"{"Items":[]}"#
        case "/Shows/serie/Episodes":
            delay = 1.0
            data = #"{"Items":[]}"#
        default: break
        }
        let bytes = Data(data.utf8)
        let reply = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@main
struct Zusammen {
    @MainActor
    private static func probes(_ base: URL) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TestAntwort.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let info = ClientInfo(client: "Test", device: "Test", deviceId: "Test", version: "0")
        let stub = JellyfinClient(baseURL: base, info: info, session: session)
        let player = ClockPlayer()
        defer { withExtendedLifetime(player) {} }
        let party = PartyCenter(player: player)
        await party.join(stub, "ABCDE")
        if let message = RawJSON(text: #"{"Type":"PlayQueue","Data":{"PlayingItemIndex":0,"Playlist":[{"ItemId":"film","PlaylistItemId":"s"}]}}"#) {
            party.receive("SyncPlayGroupUpdate", message)
        }
        let before = party.canReturn
        party.comeBack()
        try await Task.sleep(for: .milliseconds(500))
        let lists = TestAntwort.count("/SyncPlay/List")
        print("PROBE Apple Wiedereinstieg | Listen=\(lists) vorher=\(before) nach503=\(party.canReturn) aktiv=\(party.isActive) Fehlermeldung=\(party.failure != nil)")
        let episode = try JellyfinItem(demoJSON: #"{"Id":"folge","Type":"Episode","Name":"Folge","SeriesId":"serie"}"#)
        party.play(episode, from: 0)
        let started = await wait(2) { TestAntwort.count("/Shows/serie/Episodes") == 1 }
        await party.leave()
        let early = TestAntwort.count("/SyncPlay/SetNewQueue")
        try await Task.sleep(for: .milliseconds(1400))
        let after = TestAntwort.count("/SyncPlay/SetNewQueue")
        print("PROBE Apple Folgen | angefragt=\(started) aktiv=\(party.isActive) beimVerlassen=\(early) danach=\(after)")

        let center = RecordingCenter(client: stub)
        let list = Task { await center.open() }
        let sent = await wait(2) { TestAntwort.count("/LiveTv/Timers") == 1 }
        let timer = try JSONDecoder().decode(RecordingTimer.self, from: Data(#"{"id":"alt","status":"New"}"#.utf8))
        let error = await center.cancel(timer)
        await list.value
        await center.open()
        let old = center.timers?.first?.id == "alt"
        let loads = TestAntwort.count("/LiveTv/Timers")
        print("PROBE Apple Aufnahme | angefragt=\(sent) gestrichen=\(error == nil) nochInListe=\(old) Abfragen=\(loads)")

        let control = ConnectCenter(party: party)
        control.open(stub, allowsControl: false)
        if let device = try JellyfinClient.demoDevices(#"[{"Id":"A","SupportsRemoteControl":true}]"#).first {
            control.choose(device)
            await control.look()
            let chosen = control.target?.id ?? "keins"
            print("PROBE Apple Fernbedienung | Ziel vorher=A jetzt=\(chosen)")
        }
        control.open(nil, allowsControl: false)
    }
    @MainActor private static var failures: [String] = []

    @MainActor
    private static func check(_ what: String, _ isTrue: Bool) {
        print("\(isTrue ? "OK     " : "FEHLER ") \(what)")
        if !isTrue { failures.append(what) }
    }

    @MainActor
    private static func wait(_ seconds: Double, _ condition: () async throws -> Bool) async rethrows -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if try await condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// Fragt den Helfer.
    private static func ask(_ path: String) async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8099/\(path)")!)
        let answer = try JSONSerialization.jsonObject(with: data)
        if let list = answer as? [Any] { return ["Liste": list] }
        let object = answer as? [String: Any] ?? [:]
        if let failure = object["Fehler"] as? String { throw PartyError("\(path): \(failure)") }
        return object
    }

    private static func friend() async throws -> (seconds: Double, isRunning: Bool) {
        let now = try await ask("stand")
        return ((now["Freund"] as? NSNumber)?.doubleValue ?? -1, now["FreundLaeuft"] as? Bool == true)
    }

    @MainActor
    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let guest = JellyfinClient(baseURL: URL(string: "http://127.0.0.1:8096")!, info: ClientInfo(client: "Pluuu Player", device: "Prüfgerät", deviceId: "linux-1", version: "0"))
        let client = try await guest.signIn(userName: "nela", password: "test")
        let player = ClockPlayer(), party = PartyCenter(player: player), connect = ConnectCenter(party: party)
        var orders: [RemoteOrder] = [], said: [String] = []
        connect.ordered = { orders.append($0) }
        party.said = { said.append($0) }
        party.opened = { player.load($0, at: $1); party.playerOpened() }
        connect.open(client, allowsControl: true)

        print("\n== Steuern lassen und andere Geräte sehen")
        check("Der Server weiß, dass sich die App steuern lässt", try await wait(15) { try await ask("stand")["Steuerbar"] as? Bool == true })
        guard let film = try await client.lookup("Salzwind", isMovie: true).first else { throw PartyError("Salzwind fehlt") }
        _ = try await ask("fern/spiele?name=Salzwind&sekunden=30")
        check("Ein Film kommt mit Kennung und Stelle an", await wait(5) { orders.contains(.play(itemIds: [film.id], startSeconds: 30, mediaSourceId: nil, startIndex: 0)) || orders.contains { if case .play(_, 30, _, _) = $0 { true } else { false } } })
        _ = try await ask("fern/zustand?befehl=Seek&sekunden=70")
        check("Springen kommt an", await wait(5) { orders.contains(.playstate(command: "Seek", seconds: 70)) })
        _ = try await ask("fern/befehl?name=SetVolume&Volume=35")
        check("Die Lautstärke kommt an", await wait(5) { orders.contains(.general(name: "SetVolume", arguments: ["volume": "35"])) })
        await connect.look()
        let screen = connect.devices?.first { $0.name == "Wohnzimmer TV" }
        check("Der Fernseher steht in der Liste", screen != nil)
        if let screen {
            connect.choose(screen)
            connect.play(film, from: 20)
            check("Dort startet der Film, und sein Stand kommt zurück", await wait(12) { connect.target?.nowPlayingItem?.id == film.id })
            connect.steer("PlayPause")
            check("Pause wirkt dort", await wait(8) { connect.target?.isPaused == true })
            connect.seek(to: 55)
            check("Springen wirkt dort", await wait(8) { abs((connect.target?.seconds ?? 0) - 55) < 1 })
            connect.press("SetVolume", ["Volume": "20"])
            check("Lautstärke wirkt dort", await wait(8) { connect.target?.playState?.volumeLevel == 20 })
            connect.steer("Stop")
            // Aus der Auswahl in der Fernbedienung: Bei einer Serie startet die nächste offene Folge.
            let newest = try await client.titles(TitleQuery(types: ["Movie"], sort: .newest), limit: 20)
            check("Die Auswahl zeigt die neuen Filme", newest.count == 3)
            let hits = try await client.items(types: ["Movie", "Series"], searchTerm: "hafen", limit: 24).items
            check("Die Suche findet die Serie", hits.first?.kind == .series)
            let episode = try await hits.first.asyncMap { try await client.episodeToPlay(of: $0.id) } ?? nil
            check("Dazu gibt es die erste Folge", episode?.kind == .episode && episode?.indexNumber == 1)
            if let episode {
                connect.play(episode, from: 0)
                check("Sie läuft auf dem Fernseher", await wait(12) { connect.target?.nowPlayingItem?.id == episode.id })
                connect.steer("Stop")
            }
            connect.release()
        }

        print("\n== Watch Party eröffnen")
        await party.start(client)
        check("Die Party steht: \(party.code ?? party.failure ?? "–")", party.isActive)
        _ = try await ask("party/beitreten?code=\(party.code ?? "")")
        check("Theo ist dabei", await wait(6) { party.members.contains("theo") })
        party.play(film, from: 10)
        check("Der Film startet bei beiden", try await wait(20) { try await friend().isRunning && player.item?.id == film.id && !player.isPaused })
        try await Task.sleep(for: .seconds(6))
        var now = try await friend()
        check("Beide sind an derselben Stelle (hier \(player.position), Theo \(now.seconds))", abs(player.position - now.seconds) < 0.3)
        _ = try await ask("party/pause")
        check("Theos Pause gilt auch hier", await wait(5) { player.isPaused })
        now = try await friend()
        check("Dieselbe Stelle nach der Pause (hier \(player.position), Theo \(now.seconds))", abs(player.position - now.seconds) < 0.3)
        _ = try await ask("party/springe?sekunden=60")
        check("Theos Sprung gilt auch hier", await wait(8) { abs(player.position - 60) < 0.5 })
        _ = try await ask("party/weiter")
        check("Danach läuft es bei beiden", try await wait(12) { try await friend().isRunning && !player.isPaused })
        // Künstlich zurückfallen. Der Takt muss es merken und ausgleichen.
        try await Task.sleep(for: .seconds(4))
        player.applySeek(player.position - 0.8)
        check("Wer zurückfällt, läuft kurz schneller", await wait(6) { player.speed > 1.01 })
        check("Und danach wieder normal an der richtigen Stelle", try await wait(28) { let theo = try await friend().seconds; return player.speed == 1 && abs(player.position - theo) < 0.3 })
        check("Pause von hier geht an die Gruppe", player.wishes?(.pause(true)) == true)
        check("Sie hält Theo an", try await wait(5) { try await !friend().isRunning })
        check("Und auch hier", await wait(5) { player.isPaused })
        _ = player.wishes?(.pause(false))
        check("Weiter von hier gilt für beide", try await wait(8) { try await friend().isRunning && !player.isPaused })

        print("\n== Schließen und wieder einsteigen")
        player.item = nil
        party.playerClosed()
        try await Task.sleep(for: .seconds(2))
        check("Wer den Player schließt, hält die anderen nicht auf", try await friend().isRunning)
        check("Wieder einsteigen steht zur Wahl", party.canReturn)
        party.comeBack()
        check("Der Film öffnet sich wieder und läuft bei beiden", try await wait(20) { try await friend().isRunning && player.item != nil && !player.isPaused })
        now = try await friend()
        check("An der Stelle der anderen (hier \(player.position), Theo \(now.seconds))", abs(player.position - now.seconds) < 1.5)
        await party.leave()
        check("Nach dem Verlassen ist die Party hier vorbei", party.phase == .none && player.wishes == nil)
        _ = try await ask("party/verlassen")

        print("\n== Watch Party beitreten")
        _ = try await ask("party/eroeffnen?code=K7M2P")
        await party.join(client, "zzzzz")
        check("Ein falscher Code sagt, woran es liegt", party.failure?.hasPrefix("Zu diesem Code") == true)
        await party.join(client, "k7m 2p")
        check("Der Code geht auch klein geschrieben und mit Lücke", party.isActive)
        player.item = nil
        _ = try await ask("party/spiele?name=Neonregen&sekunden=20")
        check("Theos Film öffnet sich hier", try await wait(20) { try await friend().isRunning && player.item?.title == "Neonregen" && !player.isPaused })
        await party.leave()
        _ = try await ask("party/verlassen")

        print("\n== Aufnahmen")
        let center = RecordingCenter(client: client)
        let channels = try await client.channels(startIndex: 0).items
        check("Die Sender sind da", channels.count == 3)
        let live = LiveModel(client: client)
        live.open()
        check("Das Programm reicht mehrere Tage voraus", await wait(10) { live.guideEnd > .now.addingTimeInterval(4 * 86400) })
        check("Runter führt zum nächsten Sender", await wait(10) { live.neighbor(of: channels[0].id, 1)?.id == channels[1].id })
        check("Und hoch vom ersten zum letzten", live.neighbor(of: channels[0].id, -1)?.id == channels[2].id)
        let programs = try await client.programs(on: channels[1].id)
        let next = programs.first { ($0.start ?? .distantPast) > .now.addingTimeInterval(3600) }
        check("Zur Sendung gibt es ein Bild", next.flatMap { client.imageURL(for: $0, width: 200) } != nil)
        if let next {
            let failure = await center.record(next)
            check("Aufnehmen klappt \(failure ?? "")", failure == nil)
            check("Die Sendung ist vorgemerkt", center.timer(for: next) != nil)
            check("Beim Server auch", (try await ask("aufnahmen")["Geplant"] as? [Any])?.count == 1)
            if let timer = center.timer(for: next) { check("Streichen klappt", await center.cancel(timer) == nil) }
            check("Danach ist sie weg", (try await ask("aufnahmen")["Geplant"] as? [Any])?.isEmpty == true)
        }
        let failure = await center.record(channels[2])
        check("Ein Sender ohne Angaben nimmt ab sofort auf \(failure ?? "")", failure == nil && center.running(on: channels[2].id) != nil)
        if let timer = center.running(on: channels[2].id) { check("Beenden klappt", await center.cancel(timer) == nil) }

        if !said.isEmpty { print("\nMeldungen: \(said.joined(separator: " | "))") }
        print(failures.isEmpty ? "\nAlles bestanden" : "\n\(failures.count) Fehler:\n - \(failures.joined(separator: "\n - "))")
        try await probes(client.baseURL)
        exit(failures.isEmpty ? 0 : 1)
    }
}
