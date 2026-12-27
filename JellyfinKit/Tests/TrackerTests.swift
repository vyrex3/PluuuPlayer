import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TrackerKit

final class TrackerTests: XCTestCase {
    private let token = TrackerToken(accessToken: "abc")
    private let movie = TrackedItem(
        title: "Nordlicht", year: 2025, ids: ["imdb": "tt1", "tmdb": "7", "tvdb": "x"], episode: nil, isAnime: false
    )
    private let episode = TrackedItem(
        title: "Orbit Neun", year: 2024, ids: ["tvdb": "9"],
        episode: .init(season: 2, number: 3, ids: ["tvdb": "99"]), isAnime: true
    )

    private func client(_ service: TrackerService) -> TrackerClient {
        TrackerClient(service: service, clientID: " id ", appVersion: "1")
    }

    private func body(_ request: URLRequest) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary)
    }

    func testTraktMovie() throws {
        let request = try client(.trakt).scrobbleRequest(.stop, movie, progress: 85.126, token: token)
        XCTAssertEqual(request.url?.absoluteString, "https://api.trakt.tv/scrobble/stop")
        XCTAssertEqual(request.value(forHTTPHeaderField: "trakt-api-key"), "id")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(try body(request), [
            "progress": 85.13, "movie": ["title": "Nordlicht", "year": 2025, "ids": ["imdb": "tt1", "tmdb": 7]],
        ])
    }

    func testEpisodeBodies() throws {
        XCTAssertEqual(try body(client(.trakt).scrobbleRequest(.start, episode, progress: 0, token: token)), [
            "progress": 0, "show": ["title": "Orbit Neun", "year": 2024, "ids": ["tvdb": 9]],
            "episode": ["season": 2, "number": 3, "ids": ["tvdb": 99]],
        ])
        let simkl = try client(.simkl).scrobbleRequest(.start, episode, progress: 0, token: token)
        XCTAssertEqual(
            simkl.url?.absoluteString,
            "https://api.simkl.com/scrobble/start?client_id=id&app-name=pluuu-player&app-version=1"
        )
        XCTAssertEqual(try body(simkl), [
            "progress": 0, "anime": ["title": "Orbit Neun", "year": 2024, "ids": ["tvdb": 9]],
            "episode": ["season": 2, "number": 3],
        ])
    }

    func testWeTrakrEpisode() throws {
        let request = try client(.weTrakr).scrobbleRequest(.pause, episode, progress: 50, token: token)
        XCTAssertEqual(request.url?.absoluteString, "https://api.wetrakr.com/scrobble/pause")
        XCTAssertEqual(request.value(forHTTPHeaderField: "wetrakr-api-key"), "id")
        XCTAssertEqual(request.value(forHTTPHeaderField: "wetrakr-api-version"), "1")
        XCTAssertNil(request.value(forHTTPHeaderField: "trakt-api-key"))
        XCTAssertEqual(try body(request), [
            "progress": 50, "show": ["title": "Orbit Neun", "year": 2024, "ids": ["tvdb": 9]],
            "episode": ["season": 2, "number": 3],
        ])
    }

    func testApprovalStates() {
        func state(_ service: TrackerService, _ status: Int, _ json: String = "") -> TrackerClient.ApprovalState {
            TrackerClient.approvalState(service: service, status: status, data: Data(json.utf8))
        }
        XCTAssertEqual(state(.trakt, 400), .pending)
        XCTAssertEqual(state(.trakt, 429), .slowDown)
        XCTAssertEqual(state(.trakt, 418), .failed(.denied))
        XCTAssertEqual(state(.trakt, 410), .failed(.expired))
        XCTAssertEqual(state(.weTrakr, 400, #"{"error":"authorization_pending"}"#), .pending)
        XCTAssertEqual(state(.weTrakr, 400, #"{"error":"invalid_request"}"#), .failed(.http(400)))
        XCTAssertEqual(state(.weTrakr, 418), .failed(.denied))
        XCTAssertEqual(state(.simkl, 400, #"{"error":"authorization_pending"}"#), .pending)
        XCTAssertEqual(state(.simkl, 400, #"{"error":"slow_down"}"#), .slowDown)
        XCTAssertEqual(state(.simkl, 401, #"{"error":"invalid_client"}"#), .failed(.notRegistered))
        XCTAssertEqual(state(.simkl, 503), .pending)
    }

    func testCallbackValues() {
        let aniList = TrackerClient.callbackValues(URL(string: "pluuuplayer://anilist#access_token=t.k&expires_in=60")!)
        XCTAssertEqual(aniList["access_token"], "t.k")
        let mal = TrackerClient.callbackValues(URL(string: "pluuuplayer://myanimelist?code=c&state=s")!)
        XCTAssertEqual(mal, ["code": "c", "state": "s"])
    }

    func testMyAnimeListAuthorizationUsesPlainChallenge() throws {
        let verifier = TrackerClient.makeVerifier()
        XCTAssertTrue((43 ... 128).contains(verifier.count))
        let url = client(.myAnimeList).authorizationURL(verifier: verifier, state: "s")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "code_challenge" }?.value, verifier)
        XCTAssertEqual(items.first { $0.name == "redirect_uri" }?.value, "pluuuplayer://myanimelist")
    }

    func testFormEncoding() {
        let request = client(.simkl).formRequest("https://example.com", [("scope", "media:read media:write"), ("a", "b+c&d")])
        XCTAssertEqual(request.httpBody.map { String(decoding: $0, as: UTF8.self) }, "scope=media%3Aread%20media%3Awrite&a=b%2Bc%26d")
    }

    func testSeasonNumbers() {
        XCTAssertEqual(AnimeMatcher.seasonNumber(in: "Orbit Neun Season 2"), 2)
        XCTAssertEqual(AnimeMatcher.seasonNumber(in: "Orbit Neun 3rd Season"), 3)
        XCTAssertEqual(AnimeMatcher.seasonNumber(in: "Mob Psycho 100 II"), 2)
        XCTAssertNil(AnimeMatcher.seasonNumber(in: "Mob Psycho 100"))
        XCTAssertNil(AnimeMatcher.seasonNumber(in: "86"))
    }

    func testAnimeMatchIsExact() throws {
        let entries = try JSONDecoder().decode([AnimeEntry].self, from: Data("""
        [{"id":1,"format":"MOVIE","title":{"romaji":"Kimi no Sora"}},
         {"id":2,"format":"TV","title":{"romaji":"Kimi no Sora 2"}},
         {"id":3,"format":"TV","title":{"romaji":"Kimi no Sora","english":"Your Sky!"},"synonyms":["Dein Himmel"],
          "relations":{"edges":[{"relationType":"SEQUEL","node":{"id":9,"type":"ANIME","format":"MOVIE"}},
           {"relationType":"SEQUEL","node":{"id":2,"type":"ANIME","format":"TV"}}]}}]
        """.utf8))
        XCTAssertEqual(AnimeMatcher.exactMatch(for: "your sky", isMovie: false, in: entries)?.id, 3)
        XCTAssertEqual(AnimeMatcher.exactMatch(for: "Kimi no Sora", isMovie: true, in: entries)?.id, 1)
        XCTAssertNil(AnimeMatcher.exactMatch(for: "Kimi", isMovie: false, in: entries))
        XCTAssertEqual(entries[2].sequelID, 2)
    }

    func testTokenRefreshesEarly() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(TrackerToken(accessToken: "a", expiresAt: now.addingTimeInterval(600)).needsRefresh(now: now))
        XCTAssertFalse(TrackerToken(accessToken: "a", expiresAt: now.addingTimeInterval(7200)).needsRefresh(now: now))
        XCTAssertFalse(TrackerToken(accessToken: "a").needsRefresh(now: now))
    }
}
