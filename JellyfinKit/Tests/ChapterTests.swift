import Foundation
import XCTest
@testable import JellyfinKit

/// Dieselben Prüfungen gibt es in C# und Kotlin.
final class ChapterTests: XCTestCase {
    func testTidiesChapters() {
        let picture = URL(string: "http://a")
        let found = Chapters.tidy([
            (600, "Chapter 2", nil), (0, "Der Anfang", picture), (600.4, "Doppelt", nil), (1200, "00:20:00.000", nil), (1800, " Finale ", nil), (3599.5, "Zu spät", nil), (-1, "Zu früh", nil),
        ], duration: 3600)
        XCTAssertEqual(found, [Chapter(start: 0, title: "Der Anfang", image: picture), Chapter(start: 600, title: "Kapitel 2"), Chapter(start: 1200, title: "Kapitel 3"), Chapter(start: 1800, title: "Finale")])
        XCTAssertTrue(Chapters.tidy([(0, "Film", nil)], duration: 3600).isEmpty)
        XCTAssertEqual(Chapters.tidy([(0, nil, nil), (10, "", nil)], duration: 0).first?.title, "Kapitel 1")
        XCTAssertEqual(Chapters.tidy([(0, "7 Tage", nil), (10, "2", nil)], duration: 0).first?.title, "7 Tage")
    }

    func testSplitsWithoutChapters() {
        XCTAssertTrue(Chapters.sections(duration: 500).isEmpty)
        XCTAssertEqual(Chapters.sections(duration: 1440).map(\.start), [0, 300, 600, 900, 1200])
        XCTAssertEqual(Chapters.sections(duration: 7200).count, 12)
        XCTAssertEqual(Chapters.sections(duration: 7200).last, Chapter(start: 6600, title: "Abschnitt 12"))
    }

    func testStepsLikeADisc() {
        let chapters = [Chapter(start: 10, title: "A"), Chapter(start: 100, title: "B"), Chapter(start: 200, title: "C")]
        XCTAssertEqual([0, 10, 99, 100, 900].map { Chapters.current(chapters, at: $0) }, [-1, 0, 0, 1, 2])
        XCTAssertEqual([0, 50, 150, 250].map { Chapters.step(chapters, from: $0, direction: 1) }, [10, 100, 200, nil])
        // Kurz nach dem Anfang geht es ins vorige, später erst an den Anfang des laufenden.
        XCTAssertEqual([5, 12, 102, 150, 203].map { Chapters.step(chapters, from: $0, direction: -1) }, [0, 0, 10, 100, 100])
        XCTAssertNil(Chapters.step([], from: 5, direction: 1))
    }

    func testReadsServerChapters() throws {
        let item = try JellyfinItem(demoJSON: #"{"Id":"m1","Chapters":[{"StartPositionTicks":0,"Name":"Intro","ImageTag":"x"},{"StartPositionTicks":3000000000,"Name":"Kapitel 02"}]}"#)
        let client = JellyfinClient(baseURL: URL(string: "http://server")!, info: ClientInfo(client: "a", device: "b", deviceId: "c", version: "1"))
        let chapters = client.chapters(of: item, duration: 3600)
        XCTAssertEqual(chapters.map(\.start), [0, 300])
        XCTAssertEqual(chapters.map(\.title), ["Intro", "Kapitel 2"])
        XCTAssertEqual(chapters.first?.image?.absoluteString.hasPrefix("http://server/Items/m1/Images/Chapter/0?tag=x"), true)
        XCTAssertNil(chapters.last?.image)
    }
}
