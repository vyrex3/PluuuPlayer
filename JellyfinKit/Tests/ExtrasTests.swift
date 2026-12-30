import Foundation
import XCTest
@testable import JellyfinKit

/// Vorschaubilder, Mischung, Rückfrage und Einschlaf-Timer. Dieselben Prüfungen gibt es in Kotlin und C#.
final class ExtrasTests: XCTestCase {
    private let info = TrickplayInfo(width: 320, height: 180, tileWidth: 10, tileHeight: 10, thumbnailCount: 250, interval: 10_000)

    private func item(_ id: String) throws -> JellyfinItem { try JellyfinJSON.decoder().decode(JellyfinItem.self, from: Data(#"{"Id":"\#(id)"}"#.utf8)) }

    func testFindsThePreviewInTheSheets() {
        XCTAssertEqual(info.place(at: 9.9), .init(0, 0, 0))
        XCTAssertEqual(info.place(at: 10), .init(0, 1, 0))
        XCTAssertEqual(info.place(at: 999), .init(0, 9, 9))
        XCTAssertEqual(info.place(at: 1000), .init(1, 0, 0))
        XCTAssertEqual(info.place(at: 99_999), .init(2, 9, 4))
        XCTAssertNil(info.place(at: -1))
        XCTAssertNil(info.place(at: .nan))
        XCTAssertEqual(info.place(at: .infinity), .init(2, 9, 4))
        var broken = info
        broken.interval = 0
        XCTAssertNil(broken.place(at: 5))
    }

    func testTakesTheRightSize() {
        func sized(_ width: Int) -> TrickplayInfo {
            var other = info
            other.width = width
            return other
        }
        let sizes = ["160": sized(160), "320": info, "1280": sized(1280)]
        let all = ["ab-cd": sizes, "ef": ["240": sized(240)]]
        XCTAssertEqual(TrickplayInfo.best(all, sourceId: "ABCD")?.width, 320)
        XCTAssertEqual(TrickplayInfo.best(all, sourceId: "ef")?.width, 240)
        XCTAssertNil(TrickplayInfo.best(all, sourceId: "andere"))
        XCTAssertEqual(TrickplayInfo.best(["ab": sizes], sourceId: "andere")?.width, 320)
        XCTAssertNil(TrickplayInfo.best(nil, sourceId: "ab"))
    }

    func testReadsTheServer() throws {
        let item = try JellyfinJSON.decoder().decode(JellyfinItem.self, from: Data("""
        {"Id":"m","Trickplay":{"ABCD":{"320":{"Width":320,"Height":180,"TileWidth":10,"TileHeight":10,"ThumbnailCount":250,"Interval":10000,"Bandwidth":1}}},
        "RemoteTrailers":[{"Url":"https://example.org/t","Name":"Trailer"}]}
        """.utf8))
        XCTAssertEqual(TrickplayInfo.best(item.trickplay, sourceId: "ab-cd"), info)
        XCTAssertEqual(item.remoteTrailers?.first?.url, "https://example.org/t")
    }

    func testMixesUntilTheEnd() throws {
        let mix = Mix(try ["a", "b", "c"].map(item))
        XCTAssertEqual(mix.item(after: "a")?.id, "b")
        XCTAssertNil(mix.item(after: "c"))
        XCTAssertNil(mix.item(after: "fremd"))
        XCTAssertTrue(mix.contains("c"))
        XCTAssertFalse(mix.contains(nil))
    }

    func testAsksOnlyWhenNobodyMoves() {
        var there = StillThere(limit: 3)
        XCTAssertEqual((0 ..< 4).map { _ in there.asksBeforeNext() }, [false, false, true, true])
        there.seen()
        XCTAssertFalse(there.asksBeforeNext())
        var never = StillThere(limit: 0)
        XCTAssertFalse((0 ..< 20).contains { _ in never.asksBeforeNext() })
    }

    func testSleepsInTime() {
        let now = Date(timeIntervalSince1970: 0)
        let timer = SleepTimer.after(30, now: now)
        XCTAssertEqual(timer.title(now), "Noch 30 Min.")
        XCTAssertEqual(timer.title(now.addingTimeInterval(1788)), "Noch 1 Min.")
        XCTAssertFalse(timer.isOver(now.addingTimeInterval(1799)))
        XCTAssertTrue(timer.isOver(now.addingTimeInterval(1800)))
        XCTAssertFalse(SleepTimer(until: nil).isOver(.distantFuture))
        XCTAssertEqual(SleepTimer(until: nil).title(now), "Am Ende des Titels")
    }
}
