import Foundation
import XCTest
@testable import JellyfinKit

/// Watch Party, Fernsteuerung und Aufnahmen. Dieselben Prüfungen gibt es in C# und Kotlin.
final class TogetherTests: XCTestCase {
    private let noon = LiveProgram.date("2026-12-29T12:00:00Z")!

    private func json(_ text: String) throws -> RawJSON { try XCTUnwrap(RawJSON(text: text)) }

    func testCodesAreEasyToRead() {
        let code = PartyCode.new()
        XCTAssertEqual(code.count, PartyCode.length)
        XCTAssertFalse(code.contains { "01IO".contains($0) })
        XCTAssertEqual(PartyCode.clean(" ab3-o1 "), "AB3QL")
        let groups = [PartyGroup(groupId: "a", groupName: "Filmabend"), PartyGroup(groupId: "b", groupName: "Pluuu K7M2P", participants: ["Nela"]), PartyGroup(groupId: "c", groupName: "Pluuu zu lang")]
        XCTAssertEqual(PartyCode.find("k7m 2p", in: groups)?.groupId, "b")
        XCTAssertNil(PartyCode.find("Filmabend", in: groups))
        XCTAssertNil(PartyCode.of(groups[0]))
        XCTAssertEqual(PartyCode.of(groups[1]), "K7M2P")
    }

    func testClockTrustsTheShortestWay() {
        var clock = PartyClock()
        XCTAssertEqual(clock.toLocal(noon), noon)
        func at(_ milliseconds: Double) -> Date { noon.addingTimeInterval(milliseconds / 1000) }
        // Der Server geht genau zehn Sekunden vor. Die zweite Messung hing auf dem Rückweg fest.
        clock.add(sent: at(0), serverReceived: at(10020), serverSent: at(10021), received: at(41))
        clock.add(sent: at(100), serverReceived: at(10120), serverSent: at(10121), received: at(941))
        XCTAssertEqual(clock.offset, 10, accuracy: 0.0001)
        XCTAssertEqual(clock.ping, 0.02, accuracy: 0.0001)
        XCTAssertEqual(clock.toLocal(noon.addingTimeInterval(10)).timeIntervalSince(noon), 0, accuracy: 0.0001)
        XCTAssertEqual(clock.toServer(noon).timeIntervalSince(noon), 10, accuracy: 0.0001)
        for _ in 0 ..< 8 { clock.add(sent: at(0), serverReceived: at(5050), serverSent: at(5050), received: at(100)) }
        XCTAssertEqual(clock.offset, 5, accuracy: 0.0001)
    }

    func testStaysTogether() {
        func speed(_ position: Double, _ wanted: Double, isPaced: Bool = false) -> Double? {
            if case .pace(let speed) = PartyStep.next(position: position, wanted: wanted, isPaced: isPaced) { return speed }
            return nil
        }
        XCTAssertEqual(PartyStep.next(position: 100, wanted: 100.1, isPaced: false), .stay)
        XCTAssertEqual(speed(100, 100.3) ?? 0, 1.06, accuracy: 0.001)
        XCTAssertEqual(speed(101, 100) ?? 0, 0.92, accuracy: 0.001)
        // Läuft er schon schneller, gleicht er es ganz aus.
        XCTAssertNotNil(speed(100, 100.1, isPaced: true))
        XCTAssertEqual(PartyStep.next(position: 100, wanted: 100.03, isPaced: true), .stay)
        XCTAssertEqual(PartyStep.next(position: 100, wanted: 103, isPaced: false), .jump(103))
    }

    func testReadsCommands() throws {
        let command = PartyCommand.read(try json("""
        {"GroupId":"1","PlaylistItemId":"AB-12","When":"2026-12-29T12:00:01.5000000Z","PositionTicks":620000000,"Command":"Unpause","EmittedAt":"2026-12-29T12:00:00.0000000Z"}
        """))
        XCTAssertEqual(command, PartyCommand(action: .unpause, playlistItemId: "ab12", at: noon.addingTimeInterval(1.5), seconds: 62, emittedAt: noon))
        XCTAssertNil(PartyCommand.read(try json(#"{"Command":"Tanzen","When":"2026-12-29T12:00:01Z"}"#)))
        XCTAssertNil(PartyCommand.read(RawJSON(nil)))
    }

    func testReadsNews() throws {
        func read(_ text: String) throws -> PartyNews? { PartyNews.read(try json(text)) }
        guard case .joined(let group) = try read(#"{"GroupId":"A-1","Type":"GroupJoined","Data":{"GroupId":"A-1","GroupName":"Pluuu K7M2P","State":"Idle","Participants":["Nela","Theo"]}}"#) else { return XCTFail("nicht beigetreten") }
        XCTAssertEqual(group, PartyGroup(groupId: "a1", groupName: "Pluuu K7M2P", participants: ["Nela", "Theo"]))
        XCTAssertEqual(try read(#"{"GroupId":"a","Type":"UserJoined","Data":"Theo"}"#), .userJoined("Theo"))
        XCTAssertEqual(try read(#"{"Type":"StateUpdate","Data":{"State":"Waiting","Reason":"Buffer"}}"#), .stateChanged("Waiting", reason: "Buffer"))
        guard case .gone(_, endsParty: true) = try read(#"{"Type":"GroupDoesNotExist","Data":""}"#) else { return XCTFail("Party müsste vorbei sein") }
        guard case .gone(_, endsParty: false) = try read(#"{"Type":"LibraryAccessDenied","Data":""}"#) else { return XCTFail("Party müsste weitergehen") }
        XCTAssertEqual(try read(#"{"Type":"NotInGroup","Data":""}"#), .left)
        XCTAssertNil(try read(#"{"Type":"Unbekannt"}"#))

        guard case .queueChanged(var queue) = try read("""
        {"Type":"PlayQueue","Data":{"Reason":"NewPlaylist","LastUpdate":"2026-12-29T12:00:00Z","Playlist":[{"ItemId":"E-1","PlaylistItemId":"P1"},{"ItemId":"e2","PlaylistItemId":"p2"}],
         "PlayingItemIndex":1,"StartPositionTicks":50000000,"IsPlaying":true}}
        """) else { return XCTFail("keine Liste") }
        XCTAssertEqual(queue.current, PartyQueue.Entry(itemId: "e2", playlistItemId: "p2"))
        XCTAssertEqual(queue.startSeconds, 5)
        XCTAssertTrue(queue.isPlaying)
        queue.index = -1
        XCTAssertNil(queue.current)
    }

    func testReadsOrders() throws {
        func read(_ type: String, _ text: String) throws -> RemoteOrder? { RemoteOrder.read(type, try json(text)) }
        XCTAssertEqual(
            try read("Play", #"{"ItemIds":["m1","m2"],"StartPositionTicks":300000000,"PlayCommand":"PlayNow","ControllingUserId":"x"}"#),
            .play(itemIds: ["m1", "m2"], startSeconds: 30, mediaSourceId: nil, startIndex: 0)
        )
        XCTAssertEqual(try read("Playstate", #"{"Command":"Seek","SeekPositionTicks":120000000}"#), .playstate(command: "Seek", seconds: 12))
        XCTAssertEqual(try read("Playstate", #"{"Command":"PlayPause"}"#), .playstate(command: "PlayPause", seconds: nil))
        XCTAssertEqual(try read("GeneralCommand", #"{"Name":"SetVolume","Arguments":{"Volume":"40"}}"#), .general(name: "SetVolume", arguments: ["volume": "40"]))
        XCTAssertEqual(try read("GeneralCommand", #"{"Name":"MoveUp"}"#), .general(name: "MoveUp", arguments: [:]))
        XCTAssertNil(try read("Play", #"{"ItemIds":[]}"#))
        XCTAssertNil(try read("LibraryChanged", "{}"))
    }

    func testReadsDevices() throws {
        let device = try JellyfinJSON.decoder().decode(RemoteDevice.self, from: Data("""
        {"Id":"s1","DeviceId":"d","DeviceName":"Wohnzimmer","Client":"Pluuu Player","SupportsRemoteControl":true,"SupportedCommands":["SetVolume"],
         "NowPlayingItem":{"Id":"m1","Name":"Salzwind","Type":"Movie"},"PlayState":{"PositionTicks":900000000,"IsPaused":true,"VolumeLevel":40,"CanSeek":true,"MediaSourceId":"q2"}}
        """.utf8))
        XCTAssertEqual(device.name, "Wohnzimmer")
        XCTAssertEqual(device.seconds, 90)
        XCTAssertTrue(device.isPaused)
        XCTAssertEqual(device.nowPlayingItem?.title, "Salzwind")
        XCTAssertTrue(device.can("SetVolume"))
        XCTAssertFalse(device.can("MoveUp"))
        XCTAssertEqual(device.playState?.mediaSourceId, "q2")
        // Nach einem Neustart hat dasselbe Gerät eine andere Sitzung. Ohne Kennung zählt nur die Sitzung.
        func other(_ json: String) throws -> RemoteDevice { try JellyfinJSON.decoder().decode(RemoteDevice.self, from: Data(json.utf8)) }
        XCTAssertTrue(device.isSame(as: try other(#"{"Id":"s2","DeviceId":"d"}"#)))
        XCTAssertFalse(device.isSame(as: try other(#"{"Id":"s2"}"#)))
        XCTAssertFalse(try other(#"{"Id":"s2"}"#).isSame(as: try other(#"{"Id":"s3"}"#)))
    }

    /// Punkt 02 aus dem Fehlerbericht: Zwei Geräte ohne Kennung sind nicht dasselbe.
    func testDeviceWithoutIdNeverSwitches() throws {
        func device(_ json: String) throws -> RemoteDevice { try JellyfinJSON.decoder().decode(RemoteDevice.self, from: Data(json.utf8)) }
        let target = try device(#"{"Id":"alt"}"#), foreign = try device(#"{"Id":"fremd"}"#), screen = try device(#"{"Id":"alt","DeviceId":"tv"}"#)
        XCTAssertNil(target.find(in: [foreign]))
        XCTAssertNil(try device(#"{"Id":"alt","DeviceId":""}"#).find(in: [try device(#"{"Id":"fremd","DeviceId":""}"#)]))
        XCTAssertEqual(target.find(in: [foreign, target])?.id, "alt")
        let again = try device(#"{"Id":"neu","DeviceId":"tv"}"#)
        XCTAssertEqual(screen.find(in: [again])?.id, "neu")
        // Zwei Sitzungen desselben Geräts: Welche gemeint ist, weiß niemand.
        XCTAssertNil(screen.find(in: [again, try device(#"{"Id":"neu2","DeviceId":"tv"}"#)]))
    }

    /// Punkt 04
    func testRefusesAnAmbiguousOrder() throws {
        XCTAssertNil(RemoteOrder.read("GeneralCommand", try json(#"{"Name":"SetVolume","Arguments":{"Volume":"30","volume":"35"}}"#)))
        XCTAssertEqual(RemoteOrder.read("GeneralCommand", try json(#"{"Name":"SetVolume","Arguments":{"Volume":"30"}}"#)), .general(name: "SetVolume", arguments: ["volume": "30"]))
    }

    /// Punkt 13: Wer sich während der Prüfung der Leitung abmeldet, bekommt keine neue.
    @MainActor
    func testClosedSocketStaysClosed() async throws {
        func socket() async -> ServerSocket {
            let socket = ServerSocket(client: JellyfinClient(baseURL: URL(string: "http://127.0.0.1:9")!, info: ClientInfo(client: "a", device: "b", deviceId: "c", version: "1")), connected: {}, received: { _, _ in })
            while socket.socket == nil { await Task.yield() }
            socket.isAlive = { _ in
                try? await Task.sleep(for: .milliseconds(150))
                return false
            }
            return socket
        }
        let closed = await socket()
        closed.check()
        try await Task.sleep(for: .milliseconds(30))
        closed.close()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(closed.starts, 1, "Die alte Leitung ist wieder angelaufen")
        // Ohne Abmelden baut sie sich weiterhin neu auf.
        let torn = await socket()
        torn.check()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(torn.starts, 2)
        torn.close()
    }

    @MainActor
    func testReadsSocketMessages() {
        XCTAssertEqual(ServerSocket.read(#"{"MessageType":"ForceKeepAlive","Data":60}"#)?.type, "ForceKeepAlive")
        XCTAssertNil(ServerSocket.read("Hallo"))
        XCTAssertNil(ServerSocket.read("[1]"))
        XCTAssertEqual([0, 1, 2, 5, 40].map(ServerSocket.pause), [2, 4, 8, 60, 60])
        func socket(_ server: String) -> String {
            JellyfinClient(baseURL: URL(string: server)!, info: ClientInfo(client: "Pluuu", device: "iPhone", deviceId: "d 1", version: "1")).socketURL.absoluteString
        }
        XCTAssertEqual(socket("https://tv.example/jelly"), "wss://tv.example/jelly/socket?deviceId=d%201")
        XCTAssertEqual(socket("http://192.168.1.5:8096"), "ws://192.168.1.5:8096/socket?deviceId=d%201")
    }

    func testReadsTimers() throws {
        func timer(_ status: String) throws -> RecordingTimer {
            try JellyfinJSON.decoder().decode(RecordingTimer.self, from: Data("""
            {"Id":"t1","Name":"Salzwind","ProgramId":"g1","ChannelId":"c1","Status":"\(status)","StartDate":"2026-12-29T12:00:00.0000000Z","EndDate":"2026-12-29T13:30:00.0000000Z"}
            """.utf8))
        }
        let running = try timer("InProgress")
        XCTAssertEqual(running.start, noon)
        XCTAssertEqual(running.end, noon.addingTimeInterval(5400))
        XCTAssertTrue(running.isRunning && running.isOpen)
        XCTAssertFalse(try timer("Completed").isOpen)
        XCTAssertEqual(Moments.write(noon), "2026-12-29T12:00:00.000000Z")
        XCTAssertEqual(Moments.read("2026-12-29T12:00:01.5000000Z"), noon.addingTimeInterval(1.5))
        XCTAssertNil(Moments.read("morgen"))
    }
}
