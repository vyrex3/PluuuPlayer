import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TrackerKit

/// Kataloge der Tracker für „Erkunden“. Dieselben Prüfungen gibt es in C# und Kotlin.
final class DiscoverTests: XCTestCase {
    private let token = TrackerToken(accessToken: "abc")

    private func client(_ service: TrackerService) -> TrackerClient { TrackerClient(service: service, clientID: "id", appVersion: "1") }
    private func json(_ text: String) throws -> JSONNode { try JSONNode(data: Data(text.utf8)) }

    private func item(
        _ service: TrackerService, _ kind: DiscoverKind = .movie, _ title: String = "Nordlicht", _ year: Int? = 2025, ids: [String: String] = [:]
    ) -> DiscoverItem {
        DiscoverItem(service: service, number: "7", kind: kind, title: title, year: year, ids: ids)
    }

    private func check(_ request: URLRequest, _ expected: String, line: UInt = #line) throws {
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary
        XCTAssertEqual(body, try JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary, line: line)
    }

    func testTraktEntry() throws {
        let item = try XCTUnwrap(TrackerClient.trakt(json("""
        {"watchers":2172,"show":{"ids":{"imdb":"tt9","slug":"orbit-neun","tmdb":12,"trakt":7,"tvdb":3},"year":2025,"title":"Orbit Neun",
        "original_title":"Orbit Neun","rating":8.7654,"runtime":55,"aired_episodes":8,"genres":["science-fiction","slice-of-life","dark-comedy"],
        "trailer":"https://youtube.com/watch?v=x","images":{"poster":["media.trakt.tv/p.webp"],"fanart":[]},"overview":"Text"}}
        """)))
        XCTAssertEqual(item.kind, .show)
        XCTAssertEqual(item.number, "7")
        XCTAssertEqual([item.year, item.minutes, item.episodes], [2025, 55, 8])
        XCTAssertEqual(item.rating, 8.8)
        XCTAssertEqual(item.poster, "https://media.trakt.tv/p.webp")
        XCTAssertNil(item.backdrop)
        XCTAssertNil(item.otherTitle)
        XCTAssertEqual(item.link, "https://trakt.tv/shows/orbit-neun")
        XCTAssertEqual(item.genres, ["Science-Fiction", "Alltag", "Dark comedy"])
        XCTAssertEqual(item.ids["tvdb"], "3")
        XCTAssertEqual(item.note, "2.172 schauen gerade")
        XCTAssertEqual(item.id, "trakt-serie-7")
    }

    func testSimklEntries() throws {
        let trending = try XCTUnwrap(TrackerClient.simkl(json("""
        {"title":"Salzwind","poster":"19/abc","fanart":null,"ids":{"simkl_id":21,"slug":"salzwind","tmdb":"5"},"release_date":"12/26/2023",
        "runtime":"1h 38m","ratings":{"simkl":{"rating":null},"imdb":{"rating":7.4}},"trailer":"xyz"}
        """), .movie))
        XCTAssertEqual([trending.year, trending.minutes], [2023, 98])
        XCTAssertEqual(trending.rating, 7.4)
        XCTAssertEqual(trending.link, "https://simkl.com/movies/21/salzwind")
        XCTAssertEqual(trending.poster, "https://wsrv.nl/?url=https://simkl.in/posters/19/abc_m.webp&q=90")
        XCTAssertEqual(trending.trailer, "https://www.youtube.com/watch?v=xyz")

        let found = try XCTUnwrap(TrackerClient.simkl(json(#"{"title":"Fuchsfeuer","year":2025,"endpoint_type":"anime","ids":{"simkl":4},"ep_count":12}"#), nil))
        XCTAssertEqual(found.kind, .anime)
        XCTAssertEqual(found.number, "4")
        XCTAssertEqual(found.episodes, 12)
        XCTAssertNil(TrackerClient.simkl(try json(#"{"title":"X","ids":{"simkl":4},"genres":["Hentai"]}"#), .anime))
    }

    func testWeTrakrEntry() throws {
        let item = try XCTUnwrap(TrackerClient.weTrakr(json("""
        {"type":"show","id":55,"title":"Hafenviertel","ids":{"tmdb":4,"imdb":"tt4"},"poster_path":"/p.jpg","first_air_date":"2024-12-26T00:00:00.000Z",
        "rating":0,"episode_run_time":[48],"number_of_episodes":8,"genres":["Sci-Fi & Fantasy"],"videos":[
        {"site":"YouTube","type":"Trailer","key":"en","iso_639_1":"en"},{"site":"YouTube","type":"Trailer","key":"de","iso_639_1":"de"}]}
        """)))
        XCTAssertEqual([item.year, item.minutes, item.episodes], [2024, 48, 8])
        XCTAssertEqual(item.poster, "https://image.tmdb.org/t/p/w342/p.jpg")
        XCTAssertEqual(item.trailer, "https://www.youtube.com/watch?v=de")
        XCTAssertNil(item.rating)
        XCTAssertNil(TrackerClient.weTrakr(try json(#"{"type":"movie","id":1,"title":"X","adult":true}"#)))
    }

    func testAniListEntry() throws {
        let item = try XCTUnwrap(TrackerClient.aniList(json(#"""
        {"id":9,"idMal":8,"title":{"romaji":"Kitsunebi","english":"Fuchsfeuer"},"coverImage":{"extraLarge":"https://a/b.jpg"},"averageScore":88,
        "episodes":12,"duration":24,"seasonYear":2026,"format":"TV","genres":["Slice of Life"],
        "description":"Eins.\n<br><br>\nZwei &amp; <i>drei</i> &#8211; vier.","trailer":{"id":"t","site":"youtube"},"siteUrl":"https://anilist.co/anime/9"}
        """#)))
        XCTAssertEqual(item.kind, .anime)
        XCTAssertEqual(item.title, "Fuchsfeuer")
        XCTAssertEqual(item.otherTitle, "Kitsunebi")
        XCTAssertEqual(item.rating, 8.8)
        XCTAssertEqual(item.overview, "Eins.\n\nZwei & drei – vier.")
        XCTAssertEqual(item.ids, ["anilist": "9", "mal": "8"])
    }

    func testWatchlistBodies() throws {
        let movie = item(.trakt, ids: ["tmdb": "5"])
        let trakt = try client(.trakt).watchlistRequest(movie, true, token: token)
        XCTAssertEqual(trakt.url?.absoluteString, "https://api.trakt.tv/sync/watchlist")
        XCTAssertEqual(trakt.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        try check(trakt, #"{"movies":[{"ids":{"trakt":7}}]}"#)
        XCTAssertEqual(try client(.trakt).watchlistRequest(movie, false, token: token).url?.absoluteString, "https://api.trakt.tv/sync/watchlist/remove")

        let anime = item(.simkl, .anime)
        try check(client(.simkl).watchlistRequest(anime, true, token: token), #"{"anime":[{"ids":{"simkl":7},"to":"plantowatch"}]}"#)
        let removal = try client(.simkl).watchlistRequest(anime, false, token: token)
        XCTAssertTrue(removal.url!.absoluteString.hasPrefix("https://api.simkl.com/sync/history/remove?client_id=id"))
        try check(removal, #"{"anime":[{"ids":{"simkl":7}}]}"#)

        let show = item(.weTrakr, .show, ids: ["tmdb": "5", "imdb": "tt5"])
        try check(client(.weTrakr).watchlistRequest(show, true, token: token), #"{"shows":[{"ids":{"imdb":"tt5","tmdb":5},"status":"planning"}]}"#)
        try check(client(.weTrakr).rateRequest(show, stars: 9, token: token), #"{"shows":[{"ids":{"imdb":"tt5","tmdb":5},"rating":9}]}"#)
    }

    func testSeasons() throws {
        let format = ISO8601DateFormatter()
        for (day, season, year, next, nextYear) in [
            ("2026-12-28", "WINTER", 2027, "SPRING", 2027), ("2027-01-05", "WINTER", 2027, "SPRING", 2027),
            ("2027-08-01", "SUMMER", 2027, "FALL", 2027), ("2027-11-30", "FALL", 2027, "WINTER", 2028),
        ] {
            let seasons = try TrackerClient.seasons(on: XCTUnwrap(format.date(from: day + "T12:00:00Z")))
            XCTAssertEqual([seasons.now.name, seasons.next.name], [season, next], day)
            XCTAssertEqual([seasons.now.year, seasons.next.year], [year, nextYear], day)
        }
    }

    func testNumbers() {
        XCTAssertEqual(["1h 45m", "55m", "2h", "", nil].map(TrackerClient.minutes), [105, 55, 120, nil, nil])
        XCTAssertEqual([7, 999, 1000, 1_234_567].map(TrackerClient.grouped), ["7", "999", "1.000", "1.234.567"])
    }

    func testSeriesTitles() {
        XCTAssertEqual(
            ["Mecha Garten Season 2", "Black Clover 2nd Season", "Fuchsfeuer: The Final Season Part 2", "Klingen II", "Season 2", "Orbit Neun"].map(discoverSeriesTitle),
            ["Mecha Garten", "Black Clover", "Fuchsfeuer", "Klingen", "Season 2", "Orbit Neun"]
        )
    }

    func testServerTitles() {
        var server = TitleMatcher<String>()
        server.add("film", title: "Nordlicht", year: 2025, isMovie: true, ids: ["Tmdb": "5", "Imdb": ""])
        server.add("alt", title: "Salzwind", year: 1990, isMovie: true, ids: [:])
        server.add("serie", title: "Mecha Garten", year: 2024, isMovie: false, ids: ["Tmdb": "5"])

        XCTAssertEqual(server.find(item(.trakt, .movie, "Northern Light", ids: ["tmdb": "5"])), "film")
        // Dieselbe Nummer meint bei TMDB als Serie etwas anderes.
        XCTAssertEqual(server.find(item(.trakt, .show, "Anders", ids: ["tmdb": "5"])), "serie")
        XCTAssertEqual(server.find(item(.trakt, .movie, "nordlicht!", 2026)), "film")
        XCTAssertNil(server.find(item(.trakt, .movie, "Salzwind", 2023)))
        XCTAssertEqual(server.find(item(.aniList, .anime, "Mecha Garten Season 2", 2026)), "serie")
        XCTAssertNil(server.find(item(.aniList, .movie, "Mecha Garten", 2024)))
    }

    func testRows() {
        for service in DiscoverRow.services {
            let rows = DiscoverRow.all(for: service)
            XCTAssertEqual(rows.count, Set(rows.map(\.id)).count)
            XCTAssertTrue(rows.contains { $0.id == DiscoverRow.watchlist && $0.needsLogin })
            XCTAssertGreaterThanOrEqual(rows.filter { !$0.needsLogin }.count, 5)
        }
        // Simkl verlangt seinen Namen über den eigenen Listen.
        let own = DiscoverRow.all(for: .simkl).filter { $0.id.hasPrefix("heute") || $0.id.hasPrefix("monat") }
        XCTAssertTrue(own.allSatisfy { $0.title.hasPrefix("Simkl") })
    }
}
