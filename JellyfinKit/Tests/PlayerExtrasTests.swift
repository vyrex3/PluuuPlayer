import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import JellyfinKit
@testable import TrackerKit

/// Intro überspringen, Formatangaben, Trakt-Bibliothek und Anmeldeseite. Dieselben Prüfungen gibt es in Kotlin und C#.
final class PlayerExtrasTests: XCTestCase {
    private func read(_ text: String) throws -> [SkipPart] { try SkipParts.read(XCTUnwrap(RawJSON(text: text))) }

    func testReadsSkipParts() throws {
        XCTAssertEqual(try read("""
        {"Items":[{"Type":"Outro","StartTicks":13000000000,"EndTicks":14000000000},{"Type":"Intro","StartTicks":600000000,"EndTicks":1500000000},
        {"Type":"Unknown","StartTicks":0,"EndTicks":900000000},{"Type":"Recap","StartTicks":0,"EndTicks":10000000},{"Type":"Intro"}]}
        """), [SkipPart(.intro, 60, 150), SkipPart(.outro, 1300, 1400)])
        XCTAssertEqual(try read(#"{"Introduction":{"Start":12.5,"End":100},"Credits":{"IntroStart":1200,"IntroEnd":1290}}"#), [SkipPart(.intro, 12.5, 100), SkipPart(.outro, 1200, 1290)])
        XCTAssertEqual(try read("[]") + read("{}") + read(#"{"Items":[1,null]}"#), [])
    }

    func testFindsPartsInChapterNames() {
        func parts(_ chapters: (Double, String)...) -> [SkipPart] { SkipParts.from(chapters: chapters.map { Chapter(start: $0.0, title: $0.1) }, duration: 1440) }
        XCTAssertEqual(
            parts((0, "Rückblick"), (30, "Teil A"), (90, "Opening"), (180, "Teil B"), (1300, "Ending"), (1390, "Vorschau")),
            [SkipPart(.recap, 0, 30), SkipPart(.intro, 90, 180), SkipPart(.outro, 1300, 1390), SkipPart(.preview, 1390, 1440)]
        )
        XCTAssertEqual(parts((0, "OP"), (90, "Kapitel 2"), (1350, "Abspann")).map(\.kind), [.intro, .outro])
        // „Edda“ oder „Operation“ sind Namen, kein Abspann und kein Intro.
        XCTAssertEqual(parts((0, "Edda"), (300, "Operation Nordlicht"), (600, "Das Ende der Reise")), [])
    }

    func testOffersThePartThatIsPlaying() {
        let parts = [SkipPart(.intro, 60, 150)]
        XCTAssertEqual([59, 60, 148.5].map { SkipParts.current(parts, at: $0) }, [nil, parts[0], nil])
    }

    func testAudioShape() {
        XCTAssertFalse(AudioShape().isActive || AudioShape(layout: .atmos).isActive)
        XCTAssertTrue(AudioShape(layout: .stereo).isActive && AudioShape(isNight: true).isActive && AudioShape(dialogDecibels: 3).isActive)
        XCTAssertEqual(AudioLayout.allCases.map { AudioShape(layout: $0).maxChannels }, [nil, 2, 6, 8, nil])
        XCTAssertEqual(PluuuOrder.read("ton=Surround51"), .layout(.surround51))
        XCTAssertNil(PluuuOrder.read("Hallo"))
    }

    private func source(_ json: String) throws -> JellyfinMediaSource { try JellyfinJSON.decoder().decode(JellyfinMediaSource.self, from: Data(json.utf8)) }

    func testNamesTheRelease() throws {
        func release(_ name: String, _ path: String = "", _ container: String = "mkv") throws -> String? { try VersionInfo(source(#"{"Name":"\#(name)","Path":"\#(path)","Container":"\#(container)"}"#)).release }
        XCTAssertEqual(try release("Film 2160p UHD BluRay REMUX HDR HEVC TrueHD 7.1 Atmos"), "Blu-ray Remux")
        XCTAssertEqual(try release("2160p", "/filme/Film (2020)/Film.2020.BDRemux.mkv"), "Blu-ray Remux")
        XCTAssertEqual(
            try ["Film.1080p.BluRay.x264", "BDRip", "Film WEB-DL 1080p", "Film.2160p.WEB.H265", "WEBRip", "HDTV 720p", "DVDRip", "Spiderweb und Webster"].map { try release($0) },
            ["Blu-ray", "Blu-ray", "WEB-DL", "WEB-DL", "WEBRip", "HDTV", "DVD", nil]
        )
        XCTAssertEqual(try [release("Original", "D:/Filme/00800.m2ts"), release("Original", "", "m2ts")], ["Blu-ray", "Blu-ray"])
    }

    func testSaysEverythingInOneLine() throws {
        let film = try source("""
        {"Name":"Film BluRay REMUX","Bitrate":62400000,"MediaStreams":[{"Type":"Video","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10"},
        {"Index":1,"Type":"Audio","Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8,"IsDefault":true},{"Index":2,"Type":"Audio","Codec":"ac3","Channels":6}]}
        """)
        XCTAssertEqual(MediaBadges.line(for: film), ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"])
        XCTAssertEqual(MediaBadges.line(for: film, audioIndex: 2)[3], "Dolby Digital 5.1")
        XCTAssertEqual([4_800_000, 9_990_000, 0, nil].map { MediaBadges.megabits($0) }, ["4,8 MBit/s", "10 MBit/s", nil, nil])
        XCTAssertEqual(try XCTUnwrap(source(#"{"Size":1000000000,"RunTimeTicks":10000000000}"#).totalBitrate), 8_000_000, accuracy: 1)
    }

    func testCollectionRequest() throws {
        let client = TrackerClient(service: .trakt, clientID: "id", appVersion: "1"), item = DiscoverItem(service: .trakt, number: "7", kind: .show, title: "Serie")
        let request = try client.collectionRequest(item, true, token: TrackerToken(accessToken: "abc"))
        XCTAssertEqual(request.url?.absoluteString, "https://api.trakt.tv/sync/collection")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary, ["shows": [["ids": ["trakt": 7]]]])
        XCTAssertEqual(DiscoverRow.library(for: .trakt).count, 7)
        XCTAssertTrue(DiscoverRow.library(for: .simkl).isEmpty)
    }

    func testFindsTheTokenInPastedText() {
        XCTAssertEqual(SignInPage.token(in: " eyJ0.ab-c_\n1234 "), "eyJ0.ab-c_1234")
        XCTAssertEqual(SignInPage.token(in: "https://anilist.co/api/v2/oauth/pin#access_token=eyJ0.abc123&token_type=Bearer"), "eyJ0.abc123")
        for wrong in ["", "kurz", "Das ist kein Token!"] { XCTAssertNil(SignInPage.token(in: wrong), wrong) }
    }

    func testSignInPage() async {
        let taken = Taken()
        let page = SignInPage(service: "AniList", deviceName: "Apple TV <1>", authorize: "https://anilist.co/x?y=1&z=2", signIn: "https://anilist.co/a?b=1&c=2", appLink: "pluuuplayer://tv?x", code: "0427") { text in
            await taken.keep(text)
            return text == "falsch.falsch" ? "AniList nimmt diesen Text nicht an." : nil
        }
        func ask(_ target: String, _ body: String? = nil) async -> String {
            let head = "\(body == nil ? "GET" : "POST") \(target) HTTP/1.1\r\nHost: a\r\nContent-Length: \(body?.utf8.count ?? 0)\r\n\r\n"
            return await String(decoding: page.respond(to: Data((head + (body ?? "")).utf8)), as: UTF8.self)
        }
        let start = await ask("/")
        XCTAssertTrue(start.contains("Gib den Code ein") && start.contains("Apple TV &lt;1&gt;") && !start.contains("0427"))
        let steps = await ask("/?code=0427")
        XCTAssertTrue(steps.contains("https://anilist.co/a?b=1&amp;c=2") && steps.contains("pluuuplayer://tv?x"))
        let short = await ask("/", "code=0427&text=kurz")
        XCTAssertTrue(short.contains("nicht der ganze Text"))
        let wrong = await ask("/", "code=0427&text=falsch.falsch")
        XCTAssertTrue(wrong.contains("nimmt diesen Text nicht an"))
        let done = await ask("/", "code=0427&text=https%3A%2F%2Fx%23access_token%3Dabc.def-ghi%26token_type%3DBearer")
        XCTAssertTrue(done.contains("Fertig"))
        let last = await taken.last
        XCTAssertEqual(last, "abc.def-ghi")
        // Aus dem QR-Code geht es gleich zum Dienst, und dessen Antwort kommt als gewöhnlicher Aufruf zurück.
        let early = await ask("/?code=0427&los=1")
        XCTAssertFalse(early.contains("Location:"))
        await page.opened(at: "192.168.1.20:8765")
        let next = await ask("/?code=0427&los=1")
        XCTAssertTrue(next.contains("Location: https://vyrex3.github.io/PluuuPlayer/anmelden/#an=192.168.1.20:8765&code=0427&weiter=https%3A%2F%2Fanilist%2Eco%2Fx%3Fy%3D1%26z%3D2\r\n"), next)
        let back = await ask("/?code=0427&text=code%3Dab%252Bc%26state%3Ds")
        XCTAssertTrue(back.contains("Fertig"))
        let answer = await taken.last
        XCTAssertEqual(answer, "code=ab%2Bc&state=s")
        let missing = await ask("/andere")
        XCTAssertTrue(missing.hasPrefix("HTTP/1.1 404"))
        // Nach acht falschen Codes ist Schluss, auch mit dem richtigen.
        for _ in 0 ..< 8 { _ = await ask("/?code=1111") }
        let locked = await ask("/?code=0427")
        XCTAssertTrue(locked.contains("Zu viele Versuche"))
        XCTAssertFalse(SignInPage.isComplete(Data("POST / HTTP/1.1\r\ncontent-length: 5\r\n\r\nabc".utf8)))
        XCTAssertTrue(SignInPage.isComplete(Data("POST / HTTP/1.1\r\nContent-Length: 3\r\n\r\nabc".utf8)))
    }

    private actor Taken {
        var last: String?
        func keep(_ text: String) { last = text }
    }
}
