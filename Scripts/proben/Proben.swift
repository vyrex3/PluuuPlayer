import Foundation
import FoundationNetworking
import JellyfinKit

/// Fehlerfälle, die mit einem echten Server nicht planbar sind: verspätete Antworten, Ausfälle, zwei Konten. Läuft auf Linux mit künstlichen Antworten.
/// Die Nummern gehören zum Fehlerbericht vom 29.12.2026.
final class FakeServer: URLProtocol, @unchecked Sendable {
    struct Answer {
        var text = "{}"
        var status = 200
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var holding: Set<String> = []
    nonisolated(unsafe) private static var held: [(key: String, send: () -> Void)] = []
    nonisolated(unsafe) private static var log: [String] = []
    nonisolated(unsafe) private static var later: [String: (key: String, answer: Answer)] = [:]

    static func reset() { lock.withLock { (answers, holding, held, log, later) = ([:], [], [], [], [:]) } }
    static func answer(_ key: String, _ text: String, status: Int = 200) { lock.withLock { answers[key] = Answer(text: text, status: status) } }
    /// Antwort, die erst gilt, nachdem `trigger` gefragt wurde.
    static func answer(_ key: String, after trigger: String, _ text: String) { lock.withLock { later[trigger] = (key, Answer(text: text)) } }
    /// Anfragen kommen an, die Antwort von jetzt geht aber erst mit `release` hinaus.
    static func hold(_ key: String) { lock.withLock { _ = holding.insert(key) } }
    static func release(_ key: String) {
        let waiting = lock.withLock {
            holding.remove(key)
            defer { held.removeAll { $0.key == key } }
            return held.filter { $0.key == key }.map(\.send)
        }
        waiting.forEach { $0() }
    }
    /// Anfragen, zu denen alle Teile passen. Darin stehen Weg, Angaben, Konto und Inhalt.
    static func count(_ parts: String...) -> Int { lock.withLock { log.filter { line in parts.allSatisfy(line.contains) }.count } }

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return URLSession(configuration: configuration)
    }()

    static func client(_ user: String = "nela", server: String = "server") -> JellyfinClient {
        JellyfinClient(
            baseURL: URL(string: "http://\(server).invalid")!, info: ClientInfo(client: "Probe", device: "Probe", deviceId: "probe", version: "0"),
            credentials: Credentials(userId: user, userName: user, accessToken: "token-\(user)"), session: session
        )
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, key = "\(request.httpMethod ?? "GET") \(url.path)"
        let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let line = "\(key) ?\(url.query ?? "") \(request.value(forHTTPHeaderField: "Authorization") ?? "") \(url.host ?? "") \(body)"
        let (answer, waits) = Self.lock.withLock {
            Self.log.append(line)
            if let next = Self.later.removeValue(forKey: key) { Self.answers[next.key] = next.answer }
            return (Self.answers[key] ?? Answer(), Self.holding.contains(key))
        }
        let send = { [self] in
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        if waits { Self.lock.withLock { Self.held.append((key, send)) } } else { send() }
    }
}

@MainActor
final class StillPlayer: PartyPlayer {
    var itemId: String?
    var position = 0.0
    var isPaused = true
    var isFinished = false
    var isReady = true
    var hasFailed = false
    var wishes: ((PlayerWish) -> Bool)?
    var startsPaused = false
    func applyPause(_ isPaused: Bool) { self.isPaused = isPaused }
    func applySeek(_ seconds: Double) { position = seconds }
    func applySpeed(_: Double) {}
}

@main
@MainActor
struct Proben {
    private static var failures: [String] = []

    private static func check(_ what: String, _ isTrue: Bool) {
        print("\(isTrue ? "OK     " : "FEHLER ") \(what)")
        if !isTrue { failures.append(what) }
    }

    private static func wait(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Zeit für alles, was noch unterwegs ist.
    private static func settle(_ seconds: Double = 0.4) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static func item(_ json: String) -> JellyfinItem { try! JSONDecoder().decode(JellyfinItem.self, from: Data(json.utf8)) }
    private static let film = item(#"{"id":"b1","name":"Film","type":"Movie"}"#)
    private static let episode = item(#"{"id":"a1","name":"Folge","type":"Episode","seriesId":"s1"}"#)
    private static let channel = item(#"{"id":"c1","name":"Eins","type":"TvChannel"}"#)

    static func main() async {
        setvbuf(stdout, nil, _IONBF, 0)
        for (name, test) in [
            ("01 Fortschritt je Konto", accounts), ("33 Alte Bestätigung", lateConfirmation), ("02 Zielgerät", targets), ("19 Späte Auswahl", latePick),
            ("32 Fehlermeldung", failureStays), ("10 Wiedereinstieg", comeBack), ("11 Später Wunsch", lateWish), ("12 Abgebrochener Beitritt", abandonedJoin),
            ("16 Abgebrochenes Neuladen", cancelledReload), ("17 Gestrichene Aufnahme", removedTimer), ("18 Doppelter Druck", doublePress),
            ("20 Umschalten ohne Liste", earlyZap), ("31 Viele Sendungen", manyPrograms), ("27 Reihenfolge der Meldungen", reportsInOrder), ("Alle Quellen", everySource),
            ("Hochskalieren hängt", startWatch), ("Titel lädt in der Party nicht", titleFails), ("Titel läuft in der Party nicht", playerFails),
            ("Anmeldung abgelaufen", signedOut), ("Downloads je Konto", downloadOwners), ("Filter, Listen und Favoriten", filters), ("Dateien eines Doppelgängers", otherFiles), ("Erweiterte Suche & Entdecken", discovering),
        ] as [(String, () async -> Void)] {
            print("\n== \(name)")
            FakeServer.reset()
            await test()
        }
        print("\n\(failures.isEmpty ? "Alles bestanden" : "\(failures.count) Fehler:\n" + failures.joined(separator: "\n"))")
        exit(failures.isEmpty ? 0 : 1)
    }

    // MARK: - Ohne Verbindung geschaut

    @MainActor
    private final class Shelf {
        var marks: [String: [String: OfflineMark]] = ["f1": [:], "f2": [:]]
        var client: JellyfinClient?
        lazy var progress = OfflineProgress(
            all: { [unowned self] in marks.sorted { $0.key < $1.key }.map { .init(id: $0.key, sourceID: nil, marks: $0.value) } },
            change: { [unowned self] id, change in change(&marks[id]!) },
            client: { [unowned self] in client }
        )
    }

    private static let stopped = "POST /Sessions/Playing/Stopped"

    private static func accounts() async {
        let shelf = Shelf(), nela = FakeServer.client("nela"), theo = FakeServer.client("theo")
        shelf.client = nela
        _ = shelf.progress.remember(45, of: 600, id: "f1", client: nela)
        _ = shelf.progress.remember(590, of: 600, id: "f2", client: nela)
        shelf.client = nil
        await shelf.progress.sync()
        for other in [theo, FakeServer.client("nela", server: "anderer")] {
            shelf.client = other
            await shelf.progress.sync()
            check("Beim anderen Konto kommt nichts an", FakeServer.count("POST ") == 0)
            check("Und es beginnt nicht mitten im Film", shelf.progress.position("f1") == nil)
        }
        // Neustart der App
        let saved = try! JSONEncoder().encode(shelf.marks), again = Shelf()
        again.marks = try! JSONDecoder().decode([String: [String: OfflineMark]].self, from: saved)
        again.client = theo
        _ = again.progress.remember(120, of: 600, id: "f1", client: theo)
        check("Beide Konten haben ihre eigene Stelle", again.progress.position("f1") == 120)
        again.client = nela
        check("Auch nach dem Wechsel zurück", again.progress.position("f1") == 45)
        await again.progress.sync()
        check("Fortschritt und „gesehen“ gehen an das richtige Konto", FakeServer.count(stopped, "token-nela") == 1 && FakeServer.count("POST /UserPlayedItems/f2", "token-nela") == 1)
        check("Das andere Konto hat noch nichts gemeldet", FakeServer.count("token-theo") == 0)
        again.client = theo
        await again.progress.sync()
        check("Jetzt meldet auch das andere seine Stelle", FakeServer.count(stopped, "token-theo", "1200000000") == 1)
        check("Danach ist alles übergeben", again.marks.values.allSatisfy(\.isEmpty))
    }

    private static func lateConfirmation() async {
        let shelf = Shelf(), client = FakeServer.client()
        shelf.client = client
        for (label, next, watched) in [("weitergeschaut", 90.0, false), ("zurückgespult", 10.0, false), ("zu Ende geschaut", 590.0, true)] {
            FakeServer.reset()
            shelf.marks["f1"] = [:]
            _ = shelf.progress.remember(45, of: 600, id: "f1", client: client)
            FakeServer.hold(stopped)
            let sync = Task { await shelf.progress.sync() }
            _ = await wait { FakeServer.count(stopped) == 1 }
            _ = shelf.progress.remember(next, of: 600, id: "f1", client: client)
            FakeServer.release(stopped)
            await sync.value
            check("Der neuere Stand bleibt (\(label))", shelf.progress.position("f1") == (watched ? 0 : next))
            await shelf.progress.sync()
            check("Er kommt genau einmal nach (\(label))", watched ? FakeServer.count("POST /UserPlayedItems/f1") == 1 : FakeServer.count(stopped) == 2)
            await shelf.progress.sync()
            check("Danach ist er übergeben (\(label))", shelf.marks["f1"]!.isEmpty)
        }
    }

    // MARK: - Fernbedienung

    private static func device(_ id: String, _ deviceId: String? = nil) -> String {
        #"{"Id":"\#(id)","DeviceName":"\#(id)","SupportsRemoteControl":true\#(deviceId.map { #","DeviceId":"\#($0)""# } ?? "")}"#
    }

    private static func connected(_ devices: String...) async -> ConnectCenter {
        FakeServer.answer("GET /Sessions", "[\(devices.joined(separator: ","))]")
        let connect = ConnectCenter(party: PartyCenter(player: nil))
        connect.open(FakeServer.client(), allowsControl: false)
        await connect.look()
        if let first = connect.devices?.first { connect.choose(first) }
        return connect
    }

    private static func targets() async {
        var connect = await connected(device("a"))
        check("Verbunden", connect.target?.id == "a")
        FakeServer.answer("GET /Sessions", "[\(device("b"))]")
        await connect.look()
        check("Ohne Kennung springt sie nicht auf ein fremdes Gerät", connect.target?.id == "a")
        for _ in 0 ..< 3 { await connect.look() }
        check("Sie trennt, wenn das Gerät weg bleibt", connect.target == nil)

        connect = await connected(device("a", "tv"))
        FakeServer.answer("GET /Sessions", "[\(device("neu", "tv"))]")
        await connect.look()
        check("Nach einem Neustart findet sie dasselbe Gerät wieder", connect.target?.id == "neu")

        FakeServer.hold("GET /Sessions")
        let look = Task { await connect.look() }
        let before = FakeServer.count("GET /Sessions")
        _ = await wait { FakeServer.count("GET /Sessions") > before }
        connect.open(nil, allowsControl: false)
        FakeServer.release("GET /Sessions")
        await look.value
        await settle(0.2)
        check("Nach dem Abmelden bleibt die Liste leer", connect.devices == nil && connect.target == nil)
        connect.open(nil, allowsControl: false)
    }

    private static func latePick() async {
        let connect = await connected(device("a", "a"), device("b", "b"))
        let series = item(#"{"id":"s1","name":"Serie","type":"Series"}"#), client = FakeServer.client()
        FakeServer.answer("GET /Items/s1", #"{"Id":"a1","Name":"Folge","Type":"Episode"}"#)
        var results: [String] = []
        func pick(_ find: @escaping @MainActor () async throws -> JellyfinItem?) {
            connect.pick(find) { found in
                switch found {
                case .success(let title): results.append(title?.id ?? "nichts")
                case .failure: results.append("Fehler")
                }
            }
        }
        FakeServer.hold("GET /Items/s1")
        pick { try await client.item(series.id) }
        _ = await wait { FakeServer.count("GET /Items/s1") == 1 }
        if let other = connect.devices?.first(where: { $0.id == "b" }) { connect.choose(other) }
        FakeServer.release("GET /Items/s1")
        await settle()
        check("Nach dem Wechsel startet die alte Auswahl nirgends", FakeServer.count("POST /Sessions/", "/Playing") == 0 && results.isEmpty)

        FakeServer.hold("GET /Items/s1")
        pick { try await client.item(series.id) }
        _ = await wait { FakeServer.count("GET /Items/s1") == 2 }
        pick { film }
        _ = await wait { FakeServer.count("POST /Sessions/b/Playing", "itemIds=b1") == 1 }
        FakeServer.release("GET /Items/s1")
        await settle()
        check("Die jüngste Auswahl gewinnt", results == ["b1"] && FakeServer.count("POST /Sessions/", "/Playing") == 1)

        FakeServer.answer("GET /Items/s1", "", status: 503)
        pick { try await client.item(series.id) }
        _ = await wait { results.count == 2 }
        pick { nil }
        _ = await wait { results.count == 3 }
        check("Ein Netzfehler ist etwas anderes als „keine Folgen“", results == ["b1", "Fehler", "nichts"])
        connect.open(nil, allowsControl: false)
    }

    private static func failureStays() async {
        let connect = await connected(device("a", "a"), device("b", "b"))
        FakeServer.answer("POST /Sessions/a/Command", "", status: 500)
        connect.press("SetVolume", ["Volume": "20"])
        check("Der Fehler erscheint", await wait { connect.failure != nil })
        await settle(0.8)
        await connect.look()
        check("Eine gelungene Abfrage löscht ihn nicht gleich", connect.failure != nil)
        if let other = connect.devices?.first(where: { $0.id == "b" }) { connect.choose(other) }
        check("Beim Wechsel des Geräts verschwindet er", connect.failure == nil)
        connect.open(nil, allowsControl: false)
    }

    // MARK: - Watch Party

    private static func groups(_ codes: String...) { FakeServer.answer("GET /SyncPlay/List", "[" + codes.map { #"{"GroupId":"g\#($0)","GroupName":"\#(PartyCode.groupName($0))","Participants":["Theo"]}"# }.joined(separator: ",") + "]") }
    private static func news(_ type: String, _ data: String) -> RawJSON { RawJSON(text: #"{"Type":"\#(type)","GroupId":"g","Data":\#(data)}"#)! }
    private static func queue(_ item: String, _ entry: String, at time: String) -> RawJSON {
        news("PlayQueue", #"{"Reason":"NewPlaylist","LastUpdate":"\#(time)","Playlist":[{"ItemId":"\#(item)","PlaylistItemId":"\#(entry)"}],"PlayingItemIndex":0,"StartPositionTicks":0,"IsPlaying":true}"#)
    }

    private static func joined(_ said: @escaping (String) -> Void = { _ in }) async -> (PartyCenter, StillPlayer) {
        groups("ABCDE")
        let player = StillPlayer(), party = PartyCenter(player: player)
        party.said = said
        party.opened = { item, _ in
            player.itemId = item.id
            party.playerOpened()
        }
        await party.join(FakeServer.client(), "ABCDE")
        check("Beigetreten", party.isActive)
        return (party, player)
    }

    private static func comeBack() async {
        var said: [String] = []
        let (party, player) = await joined { said.append($0) }
        FakeServer.answer("GET /Items/f1", #"{"Id":"f1","Name":"Salzwind","Type":"Movie"}"#)
        FakeServer.answer("GET /Items/f9", #"{"Id":"f9","Name":"Neonregen","Type":"Movie"}"#)
        party.receive("SyncPlayGroupUpdate", queue("f1", "e1", at: "2026-12-29T12:00:00Z"))
        _ = await wait { party.isPlayerOpen }
        party.playerClosed()
        player.itemId = nil
        check("Der Player ist zu, die anderen schauen", party.canReturn)
        FakeServer.answer("GET /SyncPlay/List", "", status: 503)
        party.comeBack()
        _ = await wait { FakeServer.count("GET /SyncPlay/List") == 2 }
        await settle()
        check("Nach einem Fehler geht Wiedereinsteigen weiterhin", party.canReturn)
        check("Und man erfährt, warum es nicht ging", said.count == 1)
        groups("ABCDE")
        party.comeBack()
        check("Danach klappt es", await wait { FakeServer.count("POST /SyncPlay/Join") == 2 })
        await settle()

        // Kommt während eines gescheiterten Versuchs ein neuer Film, gilt der neue.
        FakeServer.answer("GET /SyncPlay/List", "", status: 503)
        FakeServer.hold("GET /SyncPlay/List")
        party.comeBack()
        _ = await wait { FakeServer.count("GET /SyncPlay/List") == 4 }
        party.receive("SyncPlayGroupUpdate", queue("f9", "e9", at: "2026-12-29T12:00:05Z"))
        _ = await wait { player.itemId == "f9" }
        FakeServer.release("GET /SyncPlay/List")
        await settle()
        party.receive("SyncPlayCommand", RawJSON(text: #"{"Command":"Unpause","PlaylistItemId":"e9","When":"2026-12-29T12:00:06Z","PositionTicks":0,"EmittedAt":"2026-12-29T12:00:06Z"}"#)!)
        await settle(0.1)
        check("Ein neuerer Film wird dabei nicht zurückgedreht", !player.isPaused)
        await party.leave()
        check("Nach dem Verlassen gibt es nichts mehr zum Einsteigen", !party.canReturn)
    }

    private static func lateWish() async {
        var said: [String] = []
        let (party, _) = await joined { said.append($0) }
        let shows = "GET /Shows/s1/Episodes", order = "POST /SyncPlay/SetNewQueue"
        FakeServer.answer(shows, #"{"Items":[{"Id":"a2","Name":"Zwei","Type":"Episode"}]}"#)
        FakeServer.hold(shows)
        party.play(episode, from: 0)
        _ = await wait { FakeServer.count(shows) == 1 }
        party.play(film, from: 0)
        _ = await wait { FakeServer.count(order) == 1 }
        FakeServer.release(shows)
        await settle()
        check("Der zuletzt gewählte Film gewinnt", FakeServer.count(order) == 1 && FakeServer.count(order, "b1") == 1)
        FakeServer.hold(shows)
        party.play(episode, from: 0)
        _ = await wait { FakeServer.count(shows) == 2 }
        await party.leave()
        FakeServer.release(shows)
        await settle()
        check("Nach dem Verlassen geht kein Auftrag mehr ab", FakeServer.count(order) == 1)
        check("Und keine Meldung", said.isEmpty)
    }

    private static func abandonedJoin() async {
        let join = "POST /SyncPlay/Join"
        for step in ["GET /Users/Me", "GET /GetUtcTime", "GET /SyncPlay/List"] {
            FakeServer.reset()
            groups("ABCDE", "ZZZZZ")
            let party = PartyCenter(player: StillPlayer())
            FakeServer.hold(step)
            let first = Task { await party.join(FakeServer.client(), "ZZZZZ") }
            _ = await wait { FakeServer.count(step) == 1 }
            let leaving = Task { await party.leave() }
            await settle(0.1)
            FakeServer.release(step)
            await leaving.value
            await first.value
            await settle(0.2)
            check("Abgebrochen bei \(step): Die App tritt nicht mehr bei", party.phase == .none && FakeServer.count(join) == 0)

            FakeServer.hold(step)
            let second = Task { await party.join(FakeServer.client(), "ZZZZZ") }
            let before = FakeServer.count(step)
            _ = await wait { FakeServer.count(step) > before }
            let away = Task { await party.leave() }
            await settle(0.1)
            let third = Task { await party.join(FakeServer.client(), "ABCDE") }
            await settle(0.1)
            FakeServer.release(step)
            for task in [second, away, third] { await task.value }
            await settle(0.2)
            check("Danach gilt nur die neue Party", party.isActive && party.code == "ABCDE" && party.failure == nil && FakeServer.count(join, "gzzzzz") == 0)
            await party.leave()
        }
        // Wiedereinsteigen und gleich verlassen
        FakeServer.reset()
        let (party, _) = await joined()
        FakeServer.hold("GET /SyncPlay/List")
        party.comeBack()
        _ = await wait { FakeServer.count("GET /SyncPlay/List") == 2 }
        let leaving = Task { await party.leave() }
        await settle(0.1)
        FakeServer.release("GET /SyncPlay/List")
        await leaving.value
        await settle(0.2)
        check("Wer beim Wiedereinsteigen verlässt, ist draußen", !party.isActive && FakeServer.count(join) == 1 && FakeServer.count("POST /SyncPlay/Leave") == 1)
    }

    private static let ignore = "POST /SyncPlay/SetIgnoreWait", ready = "POST /SyncPlay/Ready"

    /// Fehler 3 vom 31.12.2026
    private static func titleFails() async {
        var said: [String] = []
        let (party, player) = await joined { said.append($0) }
        // Der vorige Film läuft hier noch und wäre bereit.
        (player.itemId, player.isPaused) = ("alt", false)
        FakeServer.answer("GET /Items/f1", "", status: 404)
        party.receive("SyncPlayGroupUpdate", queue("f1", "e1", at: "2026-12-29T12:00:00Z"))
        check("Die Gruppe wartet nicht auf dieses Gerät", await wait { FakeServer.count(ignore, "true") == 1 })
        await settle(1)
        check("Der vorige Film meldet kein „bereit“ für den neuen", FakeServer.count(ready) == 0 && player.isPaused)
        check("Und man erfährt den Grund", said.count == 1)
        FakeServer.answer("GET /Items/f2", #"{"Id":"f2","Name":"Neonregen","Type":"Movie"}"#)
        party.receive("SyncPlayGroupUpdate", queue("f2", "e2", at: "2026-12-29T12:00:05Z"))
        check("Beim nächsten Titel ist das Gerät wieder dabei", await wait { FakeServer.count(ignore, "false") == 1 && FakeServer.count(ready, "e2") == 1 })
        await party.leave()
    }

    private static func playerFails() async {
        let (party, player) = await joined()
        (player.isReady, player.hasFailed) = (false, true)
        FakeServer.answer("GET /Items/f1", #"{"Id":"f1","Name":"Salzwind","Type":"Movie"}"#)
        party.receive("SyncPlayGroupUpdate", queue("f1", "e1", at: "2026-12-29T12:00:00Z"))
        check("Scheitert der Player, wartet die Gruppe auch nicht", await wait { FakeServer.count(ignore, "true") == 1 })
        await settle(0.6)
        check("Das geht nur einmal hinaus, ohne „bereit“", FakeServer.count(ignore) == 1 && FakeServer.count(ready) == 0)
        (player.isReady, player.hasFailed) = (true, false)
        check("Läuft er nach einem neuen Versuch, macht das Gerät wieder mit", await wait { FakeServer.count(ignore, "false") == 1 && FakeServer.count(ready, "e1") == 1 })
        await party.leave()
    }

    // MARK: - Hochskalieren

    /// Fehler 1 und 2 vom 31.12.2026
    private static func startWatch() async {
        func ask(_ watch: StartWatch, _ look: (Int) -> StartWatch.Look) -> (answer: StartWatch.Answer, seconds: Int) {
            var watch = watch
            for second in 1 ... 100 {
                let answer = watch.next(look(second))
                if answer != .wait { return (answer, second) }
            }
            return (.wait, 100)
        }
        let switching = StartWatch(loadingPatience: StartWatch.patience)
        var found = ask(switching) { _ in .init(isLoaded: true) }
        check("Ohne Bild ist nach 15 Sekunden Schluss", found == (.giveUp, 15))
        found = ask(switching) { .init(isLoaded: true, hasPicture: true, isPlaying: true, time: $0 < 4 ? Double($0) * 0.1 : 0.4) }
        check("Ein stehendes Bild zählt nicht als Film", found == (.giveUp, 15))
        found = ask(switching) { .init(isLoaded: true, hasPicture: $0 > 10, isPlaying: $0 > 10, time: Double($0)) }
        check("Kommt der Film spät, aber richtig in Gang, bleibt es dabei", found == (.fine, 13))
        found = ask(switching) { _ in .init(isLoaded: true, hasPicture: true, isPaused: true) }
        check("Angehalten mit Bild ist in Ordnung", found == (.fine, 3))
        found = ask(switching) { .init(isLoaded: true, hasFailed: $0 >= 2) }
        check("Bricht die Engine ab, geht es sofort ohne weiter", found == (.giveUp, 2))
        found = ask(StartWatch(loadingPatience: 30)) { .init(isLoaded: $0 > 20) }
        check("Nach einer langsamen Quelle beginnen die 15 Sekunden erst mit dem Öffnen", found == (.giveUp, 35))
        found = ask(StartWatch(loadingPatience: 30)) { _ in .init() }
        check("Hängt schon das Öffnen, ist nach 30 Sekunden Schluss", found == (.giveUp, 30))
        found = ask(StartWatch(loadingPatience: nil)) { _ in .init() }
        check("Bei „Bis 720p“ darf eine Quelle so langsam sein, wie sie will", found == (.wait, 100))
        found = ask(StartWatch(loadingPatience: 30)) { _ in .init(hasFailed: true) }
        check("Geht der Film gar nicht auf, zählt der Fehler und nicht das Hochskalieren", found == (.fine, 1))
    }

    // MARK: - Konten

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var number = 0
        func add() { lock.withLock { number += 1 } }
        var value: Int { lock.withLock { number } }
    }

    /// Fehler 4 vom 31.12.2026
    private static func signedOut() async {
        let refusals = Counter()
        var client = FakeServer.client()
        client.refused = { refusals.add() }
        FakeServer.answer("GET /Items/f1", "", status: 401)
        FakeServer.answer("GET /Users/Me", #"{"Id":"nela"}"#)
        _ = try? await client.item("f1")
        check("Ein abgelehntes Token wird gemeldet", refusals.value == 1)
        check("Lehnt nur eine Adresse ab, gilt die Anmeldung noch", await !client.isSignedOut())
        FakeServer.answer("GET /Users/Me", "", status: 503)
        check("Ein kranker Server meldet niemanden ab", await !client.isSignedOut())
        FakeServer.answer("GET /Users/Me", "", status: 401)
        check("Lehnt er das Token überall ab, ist sie vorbei", await client.isSignedOut())
        check("Die Nachfrage selbst löst keine neue aus", refusals.value == 1)
        var guest = JellyfinClient(baseURL: client.baseURL, info: client.info, session: FakeServer.session)
        guest.refused = { refusals.add() }
        FakeServer.answer("POST /Users/AuthenticateByName", "", status: 401)
        _ = try? await guest.signIn(userName: "nela", password: "falsch")
        check("Ein falsches Passwort ist keine abgelaufene Anmeldung", refusals.value == 1)
    }

    /// Fehler 6 vom 31.12.2026
    private static func downloadOwners() async {
        let nela = FakeServer.client("nela"), theo = FakeServer.client("theo"), owner = Account.of(nela)
        check("Jeder Download hat ein Konto", owner != nil && owner != Account.of(theo))
        check("Das eigene sieht ihn", Account.owns(owner, nela))
        check("Ein anderes nicht, auch nicht derselbe Name an einem anderen Server", !Account.owns(owner, theo) && !Account.owns(owner, FakeServer.client("nela", server: "anderer")))
        check("Abgemeldet sieht ihn niemand", !Account.owns(owner, nil))
        check("Alte Downloads ohne Angabe verschwinden nicht", Account.owns(nil, theo))
    }

    // MARK: - Quellen

    private static func everySource() async {
        let page = "GET /Items/a1", play = "POST /Items/a1/PlaybackInfo", client = FakeServer.client()
        func found() async -> [String] { ((try? await client.versions(of: "a1")) ?? []).compactMap(\.id) }
        FakeServer.answer(page, #"{"Id":"a1","Name":"Folge","Type":"Episode","MediaSources":[{"Id":"a1"},{"Id":"b"},{"Id":"c"}]}"#)
        FakeServer.answer(play, #"{"MediaSources":[{"Id":"a1"}]}"#)
        check("Nennt der Server beim Abspielen nur eine, stehen trotzdem alle zur Wahl", await found() == ["a1", "b", "c"])
        check("Und er bereitet vorher keine vor", FakeServer.count(play) == 0)
        FakeServer.answer(page, #"{"Id":"a1","Name":"Folge","Type":"Episode","MediaSources":[{"Id":"a1"}]}"#)
        FakeServer.answer(play, #"{"MediaSources":[{"Id":"x"},{"Id":"y"}]}"#)
        check("Andere Plugins nennen ihre Quellen erst beim Abspielen", await found() == ["x", "y"])
        FakeServer.answer(page, "", status: 500)
        check("Fällt die Seite des Titels aus, geht es trotzdem", await found() == ["x", "y"])

        // So war es bei manchen Anime: Die Suche des Servers klappt erst beim Abspielen, dort nennt er aber nur eine Quelle.
        FakeServer.answer(page, #"{"Id":"a1","Name":"Folge","Type":"Episode","MediaSources":[{"Id":"a1","Protocol":"Http"}]}"#)
        FakeServer.answer(play, #"{"MediaSources":[{"Id":"a1","Protocol":"Http"}]}"#)
        FakeServer.answer(page, after: play, #"{"Id":"a1","Name":"Folge","Type":"Episode","MediaSources":[{"Id":"a1"},{"Id":"b"}]}"#)
        check("Findet der Server die Quellen erst beim Abspielen, fragt die App noch einmal", await found() == ["a1", "b"])
        let asked = FakeServer.count(page)
        FakeServer.answer(page, #"{"Id":"a1","Name":"Folge","Type":"Episode","MediaSources":[{"Id":"a1","Protocol":"File"}]}"#)
        FakeServer.answer(play, #"{"MediaSources":[{"Id":"a1","Protocol":"File"}]}"#)
        check("Eine Datei auf dem Server ist nur eine, da reicht eine Frage", await found() == ["a1"] && FakeServer.count(page) == asked + 1)
    }

    // MARK: - Meldungen über die Wiedergabe

    private static func reportsInOrder() async {
        let line = ReportLine()
        var arrived: [String] = [], state = "läuft", isStuck = true
        line.send { arrived.append("Start") }
        // Diese Meldung hängt unterwegs. Der Server bekommt sie erst, wenn sie durch ist.
        line.update {
            let sent = state
            while isStuck { try await Task.sleep(for: .milliseconds(10)) }
            arrived.append(sent)
        }
        await settle(0.1)
        state = "pausiert"
        for _ in 0 ..< 5 { line.update { arrived.append(state) } }
        let end = line.send { arrived.append("Ende") }, failed = line.send { throw PartyError("Server weg") }
        await settle(0.1)
        isStuck = false
        let isKnown = await end.value, hasFailed = await !failed.value, goesOn = await line.send {}.value
        check("Ein altes „läuft“ überholt kein neues „pausiert“", arrived == ["Start", "läuft", "pausiert", "Ende"])
        check("Das Ergebnis stimmt, und ein Fehler hält nichts auf", isKnown && hasFailed && goesOn)
    }

    // MARK: - Live-TV und Aufnahmen

    private static let list = "GET /LiveTv/Channels"

    private static func cancelledReload() async {
        FakeServer.answer(list, #"{"Items":[{"Id":"c1","Name":"Eins","Type":"TvChannel"}],"TotalRecordCount":1}"#)
        FakeServer.hold(list)
        let model = LiveModel(client: FakeServer.client(server: "s16"))
        var isDone = false
        let reload = Task {
            await model.reload()
            isDone = true
        }
        _ = await wait { FakeServer.count(list) == 1 }
        reload.cancel()
        check("Wer die Geste abbricht, wartet nicht weiter", await wait(1) { isDone })
        check("Geladen wird trotzdem", model.isLoading)
        FakeServer.release(list)
        check("Und die Liste kommt an", await wait { model.channels?.count == 1 && !model.isLoading })
    }

    private static let timers = "GET /LiveTv/Timers"
    private static let running = #"{"Items":[{"Id":"t1","Name":"Eins","ChannelId":"c1","Status":"InProgress"}]}"#

    private static func recordings() -> RecordingCenter {
        FakeServer.answer(timers, running)
        FakeServer.answer("GET /LiveTv/Recordings", #"{"Items":[]}"#)
        return RecordingCenter(client: FakeServer.client())
    }

    private static func removedTimer() async {
        var center = recordings()
        await center.open()
        let timer = center.timers![0]
        FakeServer.hold(timers)
        let slow = Task { await center.open(isForced: true) }
        _ = await wait { FakeServer.count(timers) == 2 }
        // Die unterwegs hängende Antwort kennt die Aufnahme noch.
        FakeServer.answer(timers, #"{"Items":[]}"#)
        let cancel = Task { await center.cancel(timer) }
        await settle(0.6)
        FakeServer.release(timers)
        check("Streichen klappt", await cancel.value == nil)
        await slow.value
        await settle()
        check("Eine alte Antwort bringt sie nicht zurück", center.timers?.isEmpty == true)

        FakeServer.reset()
        center = recordings()
        await center.open()
        FakeServer.answer(timers, "", status: 503)
        _ = await center.cancel(timer)
        check("Auch ohne neue Liste ist sie weg", center.timers?.isEmpty == true)
        FakeServer.answer(timers, #"{"Items":[]}"#)
        let before = FakeServer.count(timers)
        await center.open()
        check("Beim nächsten Öffnen fragt die App noch einmal", FakeServer.count(timers) == before + 1)
    }

    private static func doublePress() async {
        let center = recordings()
        FakeServer.answer(timers, "", status: 503)
        let answer = await center.toggle(channel)
        check("Ohne bekannte Liste beginnt keine zweite Aufnahme", FakeServer.count("POST /LiveTv/Timers") == 0 && answer != nil)
        FakeServer.answer(timers, #"{"Items":[]}"#)
        FakeServer.hold("POST /LiveTv/Timers")
        let first = Task { await center.toggle(channel) }
        _ = await wait { FakeServer.count("POST /LiveTv/Timers") == 1 }
        let second = Task { await center.toggle(channel) }
        await settle()
        FakeServer.answer(timers, running)
        FakeServer.release("POST /LiveTv/Timers")
        _ = await (first.value, second.value)
        check("Zweimal schnell gedrückt ist ein Auftrag", FakeServer.count("POST /LiveTv/Timers") == 1 && FakeServer.count("DELETE ") == 0)
        _ = await center.toggle(channel)
        check("Danach beendet der Knopf die Aufnahme", FakeServer.count("DELETE /LiveTv/Timers/t1") == 1)
    }

    /// Auswahl in Listen, Sammlungen und Wiedergabelisten (0.17.0).
    private static func filters() async {
        FakeServer.answer("GET /Shows/NextUp", #"{"Items":[{"Id":"e1","Type":"Episode","SeriesId":"s1"},{"Id":"e2","Type":"Episode","SeriesId":"s2"}]}"#)
        FakeServer.answer("GET /UserItems/Resume", #"{"Items":[{"Id":"e9","Type":"Episode","SeriesId":"s2"}]}"#)
        FakeServer.answer("GET /Items", #"{"Items":[{"Id":"s2","Name":"Zwei","Type":"Series"}],"TotalRecordCount":1}"#)
        let series = CategoryModel(category: .series, client: FakeServer.client(server: "s30"))
        series.filter.watched = .started
        _ = await wait { series.isFinished }
        check("Angefangene Serien fragt die App über ihre Folgen ab", FakeServer.count("GET /Items ", "ids=s2,s1", "includeItemTypes=Series") == 1 && FakeServer.count("IsResumable") == 0)
        check("Und zeigt sie", series.items.map(\.id) == ["s2"])
        series.filter = TitleFilter(watched: .unplayed, era: Era(1990, 1999), rating: "FSK-12")
        series.isReversed = true
        _ = await wait { series.isFinished && FakeServer.count("sortOrder=Descending") > 0 }
        check("Filter gehen an den Server", FakeServer.count("filters=IsUnplayed", "years=1990", "years=1999", "officialRatings=FSK-12", "sortOrder=Descending") > 0)

        FakeServer.answer("GET /Items", #"{"Items":[{"Id":"a","Type":"Movie","UserData":{"Played":true}},{"Id":"b","Type":"Movie","UserData":{"Played":false,"IsFavorite":true}},{"Id":"c","Type":"Movie"}]}"#)
        let folder = FolderModel(client: FakeServer.client(server: "s31"), parent: item("f1", type: "CollectionFolder"))
        await folder.open()
        _ = await wait { folder.isFinished }
        check("Ein Ordner zeigt alles", folder.items.map(\.id) == ["a", "b", "c"])
        folder.filter.watched = .unplayed
        _ = await wait { folder.isFinished }
        check("Ordner ohne Art filtert die App selbst", folder.items.map(\.id) == ["b", "c"] && FakeServer.count("s31", "filters=") == 0)
        folder.filter.onlyFavorites = true
        _ = await wait { folder.isFinished }
        check("Auch nach Favoriten", folder.items.map(\.id) == ["b"])

        FakeServer.answer("GET /Playlists/p1/Items", #"{"Items":[{"Id":"z","Type":"Movie"},{"Id":"x","Type":"Audio"},{"Id":"a","Type":"Episode"}]}"#)
        let playlist = FolderModel(client: FakeServer.client(server: "s32"), parent: item("p1", type: "Playlist"))
        await playlist.open()
        _ = await wait { playlist.isFinished }
        check("Eine Playlist behält ihre Reihenfolge, Musik fehlt", playlist.items.map(\.id) == ["z", "a"])

        FakeServer.answer("GET /Items", "{}", status: 500)
        let favorites = FavoritesModel(client: FakeServer.client(server: "s33"))
        await favorites.load()
        check("Favoriten ohne Antwort sagen Bescheid", favorites.shelves == nil && favorites.failure != nil)
        FakeServer.answer("GET /Items", #"{"Items":[{"Id":"b","Type":"Movie"}]}"#)
        await favorites.load()
        check("Und erscheinen beim nächsten Mal", favorites.failure == nil && favorites.shelves?.first?.items.map(\.id) == ["b"])
    }

    /// Dateien zu einem Titel, der selbst keine hat, und die Suche nach einer bestimmten Folge.
    private static func otherFiles() async {
        let client = FakeServer.client(server: "s40"), wanted = item(#"{"id":"e3","name":"Drei","type":"Episode","seriesId":"n1","parentIndexNumber":2,"indexNumber":1}"#)
        func episode(_ id: String, _ season: Int, _ number: Int) -> String { #"{"Id":"\#(id)","Name":"\#(id)","Type":"Episode","ParentIndexNumber":\#(season),"IndexNumber":\#(number)}"# }
        FakeServer.answer("GET /Items/e3", #"{"Id":"e3","Type":"Episode","SeriesId":"n1"}"#)
        FakeServer.answer("POST /Items/e3/PlaybackInfo", #"{"MediaSources":[]}"#)
        FakeServer.answer("GET /Items/n1", #"{"Id":"n1","Name":"Naruto","Type":"Series","Genres":["Anime"],"ProviderIds":{"Tvdb":"78857"}}"#)
        // Beide Serien antworten hier gleich: zwei Folgen in Staffel 1, eine in Staffel 2, dazu dieselbe Folge mit eigener Kennung.
        FakeServer.answer("GET /Items", #"{"Items":[\#(episode("e1", 1, 1)),\#(episode("e2", 1, 2)),\#(episode("e3", 2, 1)),\#(episode("z3", 2, 1))]}"#)
        FakeServer.answer("GET /Items/z3", #"{"Id":"z3","Type":"Episode","MediaSources":[{"Id":"q1","Name":"1080p","Protocol":"File"},{"Id":"q2","Name":"720p","Protocol":"File"}]}"#)
        let files = (try? await client.files(of: wanted)) ?? []
        check("Eine Folge ohne Datei bekommt die ihres Doppelgängers", files.map(\.id) == ["q1", "q2"] && files.allSatisfy { $0.owner?.id == "z3" })
        FakeServer.answer("GET /Items/z3", "{}")
        FakeServer.answer("POST /Items/z3/PlaybackInfo", #"{"MediaSources":[]}"#)
        do {
            _ = try await client.files(of: wanted)
            check("Gibt es nirgends eine, sagt die App das", false)
        } catch { check("Gibt es nirgends eine, sagt die App das", error is JellyfinError) }
    }

    /// „Erweiterte Suche & Entdecken“ (0.18.0) mit nachgespielter Servererweiterung.
    private static func discovering() async {
        let base = "/api/v1/"
        FakeServer.answer("GET \(base)capabilities", #"{"name":"pluuu-entdecken"}"#)
        FakeServer.answer("GET \(base)discover", #"{"rows":[{"id":"beliebt","title":"Aktuell beliebt"},{"id":"leer","title":"Leer"}]}"#)
        FakeServer.answer("GET \(base)discover/beliebt", #"{"items":[{"type":"tv","tmdbId":1399,"title":"Game of Thrones"}],"hasMore":true}"#)
        FakeServer.answer("GET \(base)discover/leer", #"{"items":[],"hasMore":false}"#)
        var user = "nela-\(UUID().uuidString)"
        let server = "s50", nela = user
        func center() -> CatalogCenter {
            let center = CatalogCenter()
            center.client = { FakeServer.client(user, server: server) }
            center.connect = { try CatalogClient(client: $0, address: $1, session: FakeServer.session) }
            center.restart()
            return center
        }
        let catalog = center(), thrones = CatalogItem(type: "tv", tmdbId: 1399, tvdbId: 121361, title: "Game of Thrones")
        await catalog.load()
        catalog.play(thrones, season: 1, episode: 1)
        check("Aus: keine einzige Anfrage", !catalog.isOn && catalog.current == nil && FakeServer.count(base) == 0)
        catalog.set(true)
        _ = await wait { catalog.shelves.count == 1 }
        check("Eingeschaltet stehen die Reihen da, leere fehlen", catalog.shelves.map(\.id) == ["beliebt"] && catalog.isReachable == true)
        check("Die Einstellung übersteht einen Neustart", center().isOn)
        user = "theo-\(UUID().uuidString)"
        catalog.restart()
        check("Ein anderer Benutzer übernimmt sie nicht", !catalog.isOn && catalog.shelves.isEmpty)
        user = nela
        catalog.restart()

        FakeServer.answer("POST \(base)resolve", #"{"requestId":"r1","status":"searching","retryAfter":1}"#)
        FakeServer.answer("GET \(base)resolve/r1", #"{"requestId":"r1","status":"ready","itemId":"f25","isChecked":true}"#)
        FakeServer.answer("GET /Items/f25", #"{"Id":"f25","Name":"Folge 5","Type":"Episode"}"#)
        var found: [String] = []
        catalog.found = { item, isChecked in found.append("\(item.id) \(isChecked)") }
        catalog.play(thrones, season: 2, episode: 5)
        let first = catalog.current
        catalog.play(thrones, season: 2, episode: 5)
        check("Ein Doppelklick ist ein Auftrag", first === catalog.current)
        await catalog.current?.finished()
        check("Gefunden startet die Folge von selbst", found == ["f25 true"] && FakeServer.count("POST \(base)resolve") == 1)
        check("Gesucht wird genau diese Folge", FakeServer.count("POST \(base)resolve", #""season":2"#, #""episode":5"#, #""tvdbId":121361"#) == 1)
        FakeServer.answer("GET \(base)tv/1399/season/2", #"{"episodes":[{"season":2,"episode":5},{"season":2,"episode":6}]}"#)
        let next = await catalog.episode(after: "f25")
        check("Danach kommt die nächste Folge", next?.next.episode == 6)

        FakeServer.answer("POST \(base)resolve", #"{"status":"failed","code":"noSource","retryAfter":3500}"#)
        catalog.play(thrones, season: 1, episode: 1)
        await catalog.current?.finished()
        check("Ohne Quelle steht der Grund da", catalog.current?.failure?.contains("keine passende deutsche Quelle") == true && found.count == 1)

        FakeServer.answer("POST \(base)resolve", #"{"requestId":"r9","status":"searching","retryAfter":60}"#)
        catalog.play(thrones, season: 1, episode: 2)
        let search = catalog.current
        _ = await wait { search?.text.hasPrefix("Suche") == true }
        catalog.set(false)
        await search?.finished()
        _ = await wait { FakeServer.count("DELETE \(base)resolve/r9") == 1 }
        check("Ausschalten beendet die Suche, auch auf dem Server", search?.isOver == true && search?.failure == nil && found.count == 1 && FakeServer.count("DELETE \(base)resolve/r9") == 1)
        check("Danach sind die Reihen weg", catalog.shelves.isEmpty && !catalog.isOn)
    }

    private static func item(_ id: String, type: String) -> JellyfinItem {
        try! JSONDecoder().decode(JellyfinItem.self, from: Data(#"{"id":"\#(id)","name":"\#(id)","type":"\#(type)"}"#.utf8))
    }

    private static func earlyZap() async {
        FakeServer.answer(list, #"{"Items":[{"Id":"c1","Name":"Eins","ChannelNumber":"1","Type":"TvChannel"},{"Id":"c2","Name":"Zwei","ChannelNumber":"2","Type":"TvChannel"}],"TotalRecordCount":2}"#)
        FakeServer.hold(list)
        let model = LiveModel(client: FakeServer.client(server: "s20"))
        var next: String?
        let waiting = Task {
            await model.waitForList(with: "c1")
            next = model.neighbor(of: "c1", 1)?.id
        }
        _ = await wait { FakeServer.count(list) == 1 }
        await settle(0.2)
        check("Noch ist kein Nachbar bekannt", next == nil)
        FakeServer.release(list)
        await waiting.value
        check("Sobald die Liste da ist, gilt der Tastendruck", next == "c2" && FakeServer.count(list) == 1)

        FakeServer.answer(list, #"{"Items":[],"TotalRecordCount":0}"#)
        let empty = LiveModel(client: FakeServer.client(server: "s20b"))
        await empty.waitForList(with: "c1")
        check("Eine leere Liste hält nicht auf", empty.neighbor(of: "c1", 1) == nil)
    }

    private static func manyPrograms() async {
        let client = FakeServer.client(), start = Date(timeIntervalSince1970: 1_770_000_000)
        for count in [599, 600, 601, 672] {
            FakeServer.reset()
            ProgramServer.count = count
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [ProgramServer.self]
            let paged = JellyfinClient(baseURL: client.baseURL, info: client.info, credentials: client.credentials, session: URLSession(configuration: configuration))
            let found = (try? await paged.programs(on: "c1", from: start)) ?? []
            check("\(count) Sendungen: alle da, keine doppelt", found.count == count && Set(found.map(\.id)).count == count)
        }
        FakeServer.answer("GET /LiveTv/Programs", #"{"Items":[{"Id":"p0"}]}"#)
        _ = try? await client.programs(on: "c1", from: start, limit: 1)
        check("Wer nur eine will, fragt einmal", FakeServer.count("GET /LiveTv/Programs") == 1)
    }
}

/// Server mit einer bestimmten Zahl von Sendungen, der höchstens 600 auf einmal schickt.
final class ProgramServer: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var count = 0

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let from = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name.lowercased() == "startindex" }?.value.flatMap(Int.init) ?? 0
        let items = (from ..< max(min(from + 600, Self.count), from)).map { #"{"Id":"p\#($0)"}"# }.joined(separator: ",")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"Items\":[\(items)]}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
