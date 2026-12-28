import Foundation
import XCTest
@testable import TrackerKit

/// Weiterschauen und Liederkennung. Dieselben Prüfungen gibt es in C# und Kotlin.
final class ResumeAndSongTests: XCTestCase {
    private func json(_ text: String) throws -> JSONNode { try JSONNode(data: Data(text.utf8)) }

    // MARK: - Weiterschauen

    func testTraktPositions() throws {
        let movie = try XCTUnwrap(TrackerClient.pausedTrakt(json("""
        {"progress":45.32,"paused_at":"2026-12-27T20:15:00.000Z","id":1,"type":"movie",
         "movie":{"title":"Salzwind","year":2024,"ids":{"trakt":5,"imdb":"tt5","tmdb":55}}}
        """)))
        XCTAssertEqual(movie.item.title, "Salzwind")
        XCTAssertTrue(movie.item.isMovie)
        XCTAssertEqual(movie.progress, 45.32)
        XCTAssertEqual(movie.item.ids["tmdb"], "55")
        XCTAssertNil(movie.number)
        let episode = try XCTUnwrap(TrackerClient.pausedTrakt(json("""
        {"progress":10,"paused_at":"2026-12-28T20:15:00.000Z","id":2,"type":"episode","episode":{"season":2,"number":7,"title":"Ebbe","ids":{"trakt":9}},
         "show":{"title":"Hafenviertel","year":2025,"ids":{"trakt":6,"tvdb":66}}}
        """)))
        XCTAssertEqual(episode.item.title, "Hafenviertel")
        XCTAssertEqual([episode.season, episode.number], [2, 7])
        XCTAssertGreaterThan(episode.at, movie.at)
        XCTAssertNil(TrackerClient.pausedTrakt(try json(#"{"progress":10,"type":"movie","movie":{"title":"Ohne Zeit","ids":{"trakt":5}}}"#)))
    }

    func testSimklCountsAnimeLikeTvdb() throws {
        let anime = try XCTUnwrap(TrackerClient.pausedSimkl(json("""
        {"id":3,"progress":42.2,"paused_at":"2026-12-28T10:00:00Z","type":"episode","episode":{"season":1,"number":27,"tvdb_season":2,"tvdb_number":3},
         "anime":{"title":"Sternenpostamt","year":2024,"ids":{"simkl":8,"tvdb":88}}}
        """)))
        XCTAssertEqual(anime.item.kind, .anime)
        XCTAssertEqual([anime.season, anime.number], [2, 3])
        let movie = TrackerClient.pausedSimkl(try json("""
        {"progress":75,"paused_at":"2026-12-28T10:00:00Z","type":"movie","movie":{"title":"Neonregen","year":2023,"ids":{"simkl":4}}}
        """))
        XCTAssertEqual(movie?.item.isMovie, true)
    }

    func testWeTrakrPositions() throws {
        let movie = try XCTUnwrap(TrackerClient.pausedWeTrakr(json("""
        {"type":"movie","id":126,"title":"Salzwind","release_date":"2024-05-01T00:00:00.000Z","ids":{"tmdb":55},
         "playback":{"status":"paused","progress_percent":7,"runtime_seconds":5880,"tracked_at":"2026-08-15T21:31:34.956Z"}}
        """)))
        XCTAssertTrue(movie.item.isMovie)
        XCTAssertEqual(movie.progress, 7)
        let episode = try XCTUnwrap(TrackerClient.pausedWeTrakr(json("""
        {"type":"episode","id":174658,"season_number":1,"number":4,"title":"Ebbe","show":{"id":77,"title":"Hafenviertel","ids":{"tvdb":66}},
         "playback":{"status":"playing","progress_percent":61,"tracked_at":"2026-08-16T21:31:34.956Z"}}
        """)))
        XCTAssertEqual(episode.item.title, "Hafenviertel")
        XCTAssertEqual([episode.season, episode.number], [1, 4])
        XCTAssertEqual(episode.item.ids["tvdb"], "66")
        XCTAssertNil(TrackerClient.pausedWeTrakr(try json(#"{"type":"movie","id":1,"title":"Ohne Stelle","ids":{}}"#)))
    }

    func testPositionInSeconds() {
        XCTAssertEqual(PausedTitle.seconds(50, of: 3600), 1800)
        XCTAssertNil(PausedTitle.seconds(0.2, of: 3600))
        XCTAssertNil(PausedTitle.seconds(99, of: 3600))
        XCTAssertNil(PausedTitle.seconds(50, of: nil))
    }

    // MARK: - Liederkennung

    private func read(_ text: String) throws -> Song { try SongFinder.read(Data(text.utf8)) }

    func testSongIsSentAsFile() throws {
        let sound = SongFinder.wav((0 ..< 8000).map { Int16(8000 * sin(Double($0) * 0.2)) }, rate: 16000)
        XCTAssertTrue(SongFinder.hasSound(sound))
        let request = try SongFinder(key: " ").request(sound, boundary: "grenze")
        XCTAssertEqual(request.url?.absoluteString, "https://api.audd.io/")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=grenze")
        let body = try XCTUnwrap(request.httpBody), text = String(decoding: body, as: UTF8.self)
        // Ohne eigenen Schlüssel gilt der öffentliche zum Ausprobieren.
        XCTAssertTrue(text.contains("name=\"api_token\"\r\n\r\ntest\r\n"))
        XCTAssertTrue(text.contains("filename=\"ton.wav\""))
        XCTAssertNotNil(body.range(of: sound))
        XCTAssertTrue(text.hasSuffix("\r\n--grenze--\r\n"))
    }

    func testSongAnswer() throws {
        let song = try read("""
        {"status":"success","result":{"artist":"Imagine Dragons","title":"Warriors","album":"Warriors","release_date":"2014-09-18",
         "song_link":"https://lis.tn/Warriors","apple_music":{"artwork":{"url":"https://is2-ssl.mzstatic.com/a/{w}x{h}bb.jpeg"}}}}
        """)
        XCTAssertEqual(song, Song(
            title: "Warriors", artist: "Imagine Dragons", album: "Warriors", year: 2014,
            artwork: URL(string: "https://is2-ssl.mzstatic.com/a/300x300bb.jpeg"), link: URL(string: "https://lis.tn/Warriors")
        ))
        // Nur sichere Adressen kommen durch.
        XCTAssertEqual(try read("""
        {"status":"success","result":{"title":"A","artist":"B","release_date":"0000-00-00","song_link":"javascript:alert(1)",
         "spotify":{"album":{"images":[{"url":"http://i.example/a.jpg"}]}}}}
        """), Song(title: "A", artist: "B"))
    }

    func testSongFailures() {
        let cases: [(String, SongError)] = [
            (#"{"status":"success","result":null}"#, .unknown), (#"{"status":"error","error":{"error_code":900}}"#, .invalidKey),
            (#"{"status":"error","error":{"error_code":901}}"#, .limitReached), (#"{"status":"error","error":{"error_code":300}}"#, .noSound),
            ("<html>", .failed), ("[]", .failed),
        ]
        for (text, expected) in cases { XCTAssertThrowsError(try read(text)) { XCTAssertEqual($0 as? SongError, expected, text) } }
    }

    func testWavHeaderAndSilence() {
        XCTAssertFalse(SongFinder.hasSound(SongFinder.wav([Int16](repeating: 0, count: 20000), rate: 16000)))
        XCTAssertEqual(
            SongFinder.wav([1, -2], rate: 16000).map { ($0 < 16 ? "0" : "") + String($0, radix: 16, uppercase: true) }.joined(),
            "524946462800000057415645666D74201000000001000100803E0000007D00000200100064617461040000000100FEFF"
        )
    }
}
