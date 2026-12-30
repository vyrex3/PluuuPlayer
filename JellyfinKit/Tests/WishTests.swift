import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TrackerKit

/// Seerr, Radarr und Sonarr. Dieselben Prüfungen gibt es in C# und Kotlin.
final class WishTests: XCTestCase {
    /// Antwortet statt des Netzes.
    private final class Fake: URLProtocol {
        struct Reply {
            var status = 200
            var text = "{}"
            var headers: [String: String] = [:]
        }

        nonisolated(unsafe) static var answer: (URLRequest, String?) -> Reply? = { _, _ in nil }
        nonisolated(unsafe) static var asked: [String] = []
        private static let lock = NSLock()

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let body = request.httpBody ?? request.httpBodyStream.map { stream in
                stream.open()
                defer { stream.close() }
                var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
                return data
            }
            let reply: Reply? = Self.lock.withLock {
                Self.asked.append("\(request.httpMethod ?? "") \(request.url?.absoluteString ?? "") \(request.value(forHTTPHeaderField: "X-Api-Key") ?? "-") \(request.value(forHTTPHeaderField: "Cookie") ?? "-")")
                return Self.answer(request, body.flatMap { String(data: $0, encoding: .utf8) })
            }
            guard let reply, let url = request.url, let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func session(_ answer: @escaping (URLRequest, String?) -> Fake.Reply?) -> URLSession {
        Fake.answer = answer
        Fake.asked = []
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [Fake.self]
        return URLSession(configuration: settings)
    }

    private func problem(_ action: () async throws -> Any) async -> String {
        do { return "Kein Fehler: \(try await action())" } catch { return error.localizedDescription }
    }

    private let nas = URL(string: "http://nas")!

    /// Beim Kopieren rutscht leicht ein fremdes Zeichen mit. In einer Anfrage ist es verboten.
    func testRefusesOddKeys() async {
        let session = session { _, _ in Fake.Reply() }
        for key in ["schlüssel", "abc\ndef", "„abc“"] {
            let text = await problem { try await SeerrClient(address: nas, key: key, session: session).account() }
            XCTAssertTrue(text.contains("Zeichen"), "\(key): \(text)")
        }
        XCTAssertTrue(Fake.asked.isEmpty)
    }

    func testSurvivesOddAnswers() async throws {
        func client(_ text: String) -> SeerrClient { SeerrClient(address: nas, key: "k", session: session { _, _ in Fake.Reply(text: text) }) }
        let requests = try await client(#"{"results":[1,null,"x",{"media":3},{"media":{"tmdbId":"a"}}]}"#).requests()
        XCTAssertTrue(requests.isEmpty)
        let page = try await client(#"{"results":[1,[],{"id":"x"}]}"#).trending()
        XCTAssertTrue(page.items.isEmpty)
        let state = try await client("[1]").request(WishItem(tmdbId: 1, isMovie: true, title: "A"))
        XCTAssertEqual(state, .none)
    }

    func testTriesUsualAddresses() {
        func first(_ input: String, _ port: Int) -> String? { WishServer.candidates(input, port: port).first?.absoluteString }
        XCTAssertEqual(first("192.168.1.5", 5055), "http://192.168.1.5:5055")
        XCTAssertEqual(first("nas:5055/requests", 5055), "http://nas:5055")
        XCTAssertEqual(first("https://seerr.example.org/discover/movies?x=1", 5055), "https://seerr.example.org")
        XCTAssertEqual(first("example.org/radarr/settings/general", 7878), "https://example.org/radarr")
        XCTAssertEqual(first("nas.local", 7878), "http://nas.local:7878")
        XCTAssertEqual(first("nas:8989/series/dark", 8989), "http://nas:8989")
        for input in ["mein server", " ", "ftp://a"] { XCTAssertTrue(WishServer.candidates(input, port: 1).isEmpty, input) }
    }

    func testSaysWhatIsWrong() async {
        let silent = session { _, _ in nil }
        let first = await problem { try await SeerrClient.find("nas:1", session: silent) }
        XCTAssertTrue(first.contains("antwortet kein Seerr"), first)
        let page = session { _, _ in .init(text: "<html>") }
        let second = await problem { try await RadarrClient.find("nas:1", key: "k", session: page) }
        XCTAssertTrue(second.contains("aber nicht Radarr"), second)
        let sonarr = session { _, _ in .init(text: #"{"appName":"Sonarr","version":"4"}"#) }
        let third = await problem { try await RadarrClient(address: self.nas, key: "k", session: sonarr).version() }
        XCTAssertTrue(third.contains("läuft Sonarr"), third)
        let radarr = session { _, _ in .init(text: #"{"appName":"Radarr","version":"6"}"#) }
        let fourth = await problem { try await SonarrClient(address: self.nas, key: "k", session: radarr).version() }
        XCTAssertTrue(fourth.contains("läuft Radarr, nicht Sonarr"), fourth)
        let locked = session { _, _ in .init(status: 401) }
        let fifth = await problem { try await SonarrClient(address: self.nas, key: "k", session: locked).profiles() }
        XCTAssertTrue(fifth.contains("in Sonarr unter"), fifth)
    }

    func testFindsWithoutSendingTheKey() async throws {
        let answers = session { request, _ in request.url?.scheme == "https" ? nil : .init(text: #"{"initialized":true}"#) }
        let client = try await SeerrClient.find("seerr.example.org", key: "geheim", session: answers)
        XCTAssertEqual(client.address.absoluteString, "http://seerr.example.org:5055")
        XCTAssertTrue(Fake.asked.allSatisfy { $0.hasSuffix("- -") }, "\(Fake.asked)")
    }

    func testSignsInOverJellyfin() async throws {
        let answers = session { request, body in
            switch request.url?.path {
            case "/api/v1/auth/jellyfin/quickconnect/initiate": .init(text: #"{"code":"123456","secret":"s"}"#)
            case "/api/v1/auth/jellyfin/quickconnect/authenticate": .init(status: body == #"{"secret":"s"}"# ? 200 : 400, headers: ["Set-Cookie": "connect.sid=s%3Aabc; Path=/; HttpOnly"])
            default: .init(text: #"{"id":1,"displayName":"Nela"}"#)
            }
        }
        let client = SeerrClient(address: nas, session: answers)
        let (code, secret) = try await client.startQuickConnect()
        XCTAssertEqual([code, secret], ["123456", "s"])
        let signedIn = try await client.finishQuickConnect(secret)
        let account = try await signedIn.account()
        XCTAssertEqual([signedIn.cookie, account], ["connect.sid=s%3Aabc", "Nela"])
        XCTAssertEqual(WishServer.sessionCookie("a=b; Path=/, connect.sid=x.y; HttpOnly"), "connect.sid=x.y")
        XCTAssertNil(WishServer.sessionCookie("a=b"))
    }

    private let series = """
    {"id":7,"mediaType":"tv","name":"Hafenviertel","originalName":"Harbor","firstAirDate":"2024-03-01","posterPath":"/p.jpg","backdropPath":null,"voteAverage":7.5,
     "seasons":[{"seasonNumber":0,"episodeCount":3},{"seasonNumber":1,"episodeCount":8},{"seasonNumber":2,"episodeCount":6},{"seasonNumber":3,"episodeCount":6}],
     "mediaInfo":{"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":1}],"requests":[{"id":5,"status":1,"seasons":[{"seasonNumber":2,"status":1}]}]}}
    """

    func testReadsTitles() throws {
        func read(_ json: String, isMovie: Bool? = nil) throws -> WishItem? { SeerrClient.read(try JSONNode(data: Data(json.utf8)), isMovie: isMovie) }
        let show = try XCTUnwrap(read(series))
        XCTAssertEqual([show.title, show.otherTitle, show.poster?.absoluteString, show.backdrop?.absoluteString], ["Hafenviertel", "Harbor", "https://image.tmdb.org/t/p/w500/p.jpg", nil])
        XCTAssertEqual([show.tmdbId, show.year, show.requestId], [7, 2024, 5])
        XCTAssertEqual(show.state, .partly)
        XCTAssertTrue(show.isOpen)
        XCTAssertEqual(show.seasons, [WishSeason(number: 1, episodes: 8, state: .available), WishSeason(number: 2, episodes: 6, state: .pending), WishSeason(number: 3, episodes: 6, state: .none)])
        XCTAssertNil(try read(#"{"id":3,"mediaType":"person","name":"Theo"}"#))
        XCTAssertNil(try read(#"{"mediaType":"movie"}"#))
        // Einzelheiten kommen ohne „mediaType“.
        XCTAssertEqual(try read(#"{"id":9,"title":"Nordlicht","releaseDate":""}"#, isMovie: true), WishItem(tmdbId: 9, isMovie: true, title: "Nordlicht"))
    }

    func testKnowsTheState() {
        let cases: [(Int?, Int?, WishState)] = [
            (nil, nil, .none), (1, nil, .none), (2, 1, .pending), (3, 2, .searching), (1, 3, .declined), (3, 4, .failed), (4, 2, .partly), (5, 5, .available), (7, nil, .none),
        ]
        for (media, request, expected) in cases { XCTAssertEqual(SeerrClient.state(media: media, request: request, info: JSONNode(nil)), expected, "\(String(describing: media)) \(String(describing: request))") }
        XCTAssertEqual(["01:00:01", "1.01:03:00", "00:00:00", "bald", nil].map(WishServer.minutes), [61, 1503, 0, nil, nil])
    }

    func testListsRequestsWithProgress() async throws {
        let series = series
        let answers = session { request, _ in
            switch request.url?.path {
            case "/api/v1/request": .init(text: """
                {"results":[{"id":1,"type":"movie","status":2,"requestedBy":{"displayName":"Theo"},"media":{"tmdbId":9,"status":3,"downloadStatus":[{"size":1000,"sizeLeft":250,"timeLeft":"00:09:30"}]}},
                            {"id":2,"type":"tv","status":1,"media":{"tmdbId":7,"status":2}},{"id":3,"type":"movie","status":2,"media":{"tmdbId":404,"status":3}}]}
                """)
            case "/api/v1/movie/9": .init(text: #"{"id":9,"title":"Nordlicht"}"#)
            case "/api/v1/tv/7": .init(text: series)
            default: .init(status: 404)
            }
        }
        let found = try await SeerrClient(address: nas, key: "k", session: answers).requests()
        XCTAssertEqual(found.map(\.title), ["Nordlicht", "Hafenviertel"])
        XCTAssertEqual(found[0].state, .loading)
        XCTAssertEqual(found[0].progress, 0.75)
        XCTAssertEqual([found[0].minutesLeft, found[0].requestId], [10, 1])
        XCTAssertEqual(found[0].by, "Theo")
        XCTAssertEqual(found[1].state, .pending)
    }

    func testWishes() async throws {
        nonisolated(unsafe) var sent: [String?] = []
        nonisolated(unsafe) var reply = Fake.Reply(status: 201, text: #"{"status":2,"media":{"status":3}}"#)
        let client = SeerrClient(address: nas, key: "k", session: session { _, body in
            sent.append(body)
            return reply
        })
        let movie = WishItem(tmdbId: 9, isMovie: true, title: "Nordlicht"), show = WishItem(tmdbId: 7, isMovie: false, title: "Hafenviertel")
        let state = try await client.request(movie)
        XCTAssertEqual(state, .searching)
        _ = try await client.request(show)
        _ = try await client.request(show, seasons: [2, 3])
        XCTAssertEqual(sent, [#"{"mediaId":9,"mediaType":"movie"}"#, #"{"mediaId":7,"mediaType":"tv","seasons":"all"}"#, #"{"mediaId":7,"mediaType":"tv","seasons":[2,3]}"#])
        for (status, text, expected) in [
            (409, "{}", "schon gewünscht"), (202, "{}", "schon alles da"), (403, #"{"message":"Movie Quota exceeded."}"#, "Kontingent"), (403, #"{"message":"invalid csrf token"}"#, "CSRF"),
            (403, #"{"error":"You do not have permission to access this endpoint"}"#, "nicht mehr an"), (403, #"{"message":"You do not have permission to make movie requests."}"#, "nichts wünschen"), (500, "", "500"),
        ] {
            reply = Fake.Reply(status: status, text: text)
            let message = await problem { try await client.request(movie) }
            XCTAssertTrue(message.contains(expected), message)
        }
    }

    func testAddsToRadarr() async throws {
        nonisolated(unsafe) var sent: String?
        let answers = session { request, body in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/radarr/api/v3/movie/lookup/tmdb"): return .init(text: #"{"title":"Nordlicht","tmdbId":9,"year":2025,"titleSlug":"9","images":[]}"#)
            case ("POST", "/radarr/api/v3/movie"):
                sent = body
                return .init(status: 201)
            default: return .init(status: 404)
            }
        }
        try await RadarrClient(address: URL(string: "http://nas/radarr")!, key: "k", session: answers).add(9, profile: 4, folder: "/filme")
        let json = try JSONNode(data: Data(XCTUnwrap(sent).utf8))
        XCTAssertEqual([json["qualityProfileId"].int, json["tmdbId"].int], [4, 9])
        XCTAssertEqual(json["rootFolderPath"].text, "/filme")
        XCTAssertTrue(json["monitored"].isTrue && json["addOptions"]["searchForMovie"].isTrue)
    }

    func testReadsRadarr() async throws {
        let answers = session { request, _ in
            request.url?.path == "/api/v3/queue"
                ? .init(text: #"{"records":[{"size":2000,"sizeleft":500,"timeleft":"01:00:01","status":"downloading","movie":{"id":3,"tmdbId":9,"title":"Nordlicht","images":[{"coverType":"poster","remoteUrl":"https://image.tmdb.org/x.jpg"}]}},{"size":1,"movie":null},{"size":0,"trackedDownloadStatus":"error","movie":{"id":4,"tmdbId":8,"title":"Salzwind"}}]}"#)
                : .init(text: #"[{"tmdbId":9,"title":"Nordlicht","id":3,"hasFile":true,"ratings":{"tmdb":{"value":7.1}}},{"tmdbId":8,"title":"Salzwind","id":0},{"title":"Ohne Nummer"},{"tmdbId":5,"title":"Offen","id":6,"hasFile":false}]"#)
        }
        let client = RadarrClient(address: nas, key: "k", session: answers)
        let queue = try await client.queue()
        XCTAssertEqual(queue.map(\.state), [.loading, .failed])
        XCTAssertEqual(queue.map(\.progress), [0.75, nil])
        XCTAssertEqual(queue.map(\.minutesLeft), [61, nil])
        XCTAssertEqual(queue[0].poster?.absoluteString, "https://image.tmdb.org/x.jpg")
        let found = try await client.search("nord")
        XCTAssertEqual(found.map(\.state), [.available, .none, .searching])
        XCTAssertEqual(Fake.asked.last, "GET http://nas/api/v3/movie/lookup?term=nord k -")
    }

    // MARK: - Sonarr

    private let newShow = #"{"title":"Harbor","tvdbId":70,"tmdbId":7,"year":2024,"monitored":true,"genres":["Drama"],"seasons":[{"seasonNumber":0,"monitored":false},{"seasonNumber":1,"monitored":true},{"seasonNumber":2,"monitored":true}]}"#
    private let oldShow = """
    {"id":3,"title":"Harbor","tvdbId":70,"tmdbId":7,"monitored":true,"path":"/serien/Harbor","qualityProfileId":1,"seasons":[{"seasonNumber":0,"monitored":false},
     {"seasonNumber":1,"monitored":true,"statistics":{"episodeFileCount":8,"totalEpisodeCount":8}},{"seasonNumber":2,"monitored":true,"statistics":{"episodeFileCount":2,"totalEpisodeCount":6}},
     {"seasonNumber":3,"monitored":false,"statistics":{"episodeFileCount":0,"totalEpisodeCount":6}},{"seasonNumber":4,"monitored":true,"statistics":{"episodeFileCount":0,"totalEpisodeCount":0}}]}
    """

    /// Merkt sich, was Sonarr bekommen hat.
    private final class Sent: @unchecked Sendable {
        var all: [(what: String, body: JSONNode)] = []
    }

    private func sonarr(_ answers: [String: String]) -> (SonarrClient, Sent) {
        let sent = Sent()
        let session = session { request, body in
            let path = (request.url?.absoluteString ?? "").replacingOccurrences(of: "http://nas/sonarr/api/v3", with: "")
            if request.httpMethod == "GET" { return .init(text: answers[path] ?? "[]") }
            sent.all.append(("\(request.httpMethod ?? "") \(path)", (try? JSONNode(data: Data((body ?? "").utf8))) ?? JSONNode(nil)))
            return .init(status: 201)
        }
        return (SonarrClient(address: URL(string: "http://nas/sonarr")!, key: "k", session: session), sent)
    }

    private func seasons(_ show: JSONNode) -> String { show["seasons"].list.map { "\($0["seasonNumber"].int ?? -1)\($0["monitored"].isTrue ? "+" : "-")" }.joined(separator: " ") }

    private func show(tmdb: Int = 7, tvdb: Int? = nil, _ title: String = "Hafenviertel") -> WishItem {
        var item = WishItem(tmdbId: tmdb, isMovie: false, title: title)
        item.tvdbId = tvdb
        return item
    }

    func testAddsToSonarr() async throws {
        let (client, sent) = sonarr(["/series/lookup?term=tmdb:7": "[\(newShow)]"])
        try await client.add(show(), seasons: nil, profile: 4, folder: "/serien", animeFolder: "/anime")
        try await client.add(show(), seasons: [2], profile: 4, folder: "/serien", animeFolder: "/anime")
        XCTAssertEqual(sent.all.map(\.what), ["POST /series", "POST /series"])
        let all = sent.all[0].body, one = sent.all[1].body
        XCTAssertEqual([seasons(all), seasons(one), all["monitorNewItems"].text, one["monitorNewItems"].text], ["0- 1+ 2+", "0- 1- 2+", "all", "none"])
        XCTAssertEqual([all["qualityProfileId"].int, all["tvdbId"].int], [4, 70])
        XCTAssertEqual([all["rootFolderPath"].text, all["seriesType"].text], ["/serien", nil])
        XCTAssertTrue(all["monitored"].isTrue && all["addOptions"]["searchForMissingEpisodes"].isTrue)
        let wrong = await problem { try await client.add(self.show(), seasons: [9], profile: 4, folder: "/serien") }
        XCTAssertTrue(wrong.contains("zählt die Staffeln"), wrong)
    }

    func testAnimeGetsItsOwnFolder() async throws {
        let (client, sent) = sonarr(["/series/lookup?term=tvdb:70": "[\(newShow.replacingOccurrences(of: "Drama", with: "Anime"))]"])
        let item = show(tmdb: 0, tvdb: 70)
        try await client.add(item, seasons: nil, profile: 1, folder: "/serien", animeFolder: "/anime")
        try await client.add(item, seasons: nil, profile: 1, folder: "/serien")
        XCTAssertEqual(sent.all.map { $0.body["rootFolderPath"].text }, ["/anime", "/serien"])
        XCTAssertEqual(sent.all.map { $0.body["seriesType"].text }, ["anime", "anime"])
    }

    /// Steht die Serie schon in Sonarr, kommen nur Staffeln dazu. Abgeschaltete Folgen darin gehen wieder an.
    func testAddsSeasonsToAKnownShow() async throws {
        let (client, sent) = sonarr([
            "/series?tvdbId=70": "[\(oldShow)]",
            "/episode?seriesId=3": #"[{"id":21,"seasonNumber":2,"hasFile":true,"monitored":false},{"id":22,"seasonNumber":2,"hasFile":false,"monitored":false},{"id":23,"seasonNumber":2,"hasFile":false,"monitored":true},{"id":11,"seasonNumber":1,"hasFile":false,"monitored":false}]"#,
        ])
        let item = show(tvdb: 70)
        try await client.add(item, seasons: [2], profile: 4, folder: "/serien")
        XCTAssertEqual(sent.all.map(\.what), ["PUT /series/3", "PUT /episode/monitor", "POST /command"])
        XCTAssertEqual([seasons(sent.all[0].body), sent.all[0].body["path"].text, sent.all[2].body["name"].text], ["0- 1+ 2+ 3- 4+", "/serien/Harbor", "MissingEpisodeSearch"])
        XCTAssertEqual([sent.all[0].body["qualityProfileId"].int, sent.all[2].body["seriesId"].int], [1, 3])
        XCTAssertEqual(sent.all[1].body["episodeIds"].list.map(\.int), [22])
        sent.all = []
        try await client.add(item, seasons: nil, profile: 4, folder: "/serien")
        XCTAssertEqual(seasons(sent.all[0].body), "0- 1+ 2+ 3+ 4+")
    }

    func testReadsSonarr() async throws {
        let (client, _) = sonarr([
            "/series/lookup?term=harbor": #"[{"id":3,"title":"Harbor","tvdbId":70},{"title":"Neu","tvdbId":71,"tmdbId":0,"ratings":{"value":8.1},"remotePoster":"https://a.example/p.jpg","seasons":[{"seasonNumber":1,"monitored":true}]},{"title":"Ohne Nummer"}]"#,
            "/series/3": oldShow,
            "/queue?page=1&pageSize=200&includeSeries=true": """
            {"records":[{"id":1,"downloadId":"A","size":4000,"sizeleft":1000,"timeleft":"00:05:00","status":"downloading","series":\(oldShow)},{"id":2,"downloadId":"A","size":4000,"sizeleft":1000,"timeleft":"00:05:00","status":"downloading","series":\(oldShow)},
                        {"id":3,"downloadId":"B","size":4000,"sizeleft":3000,"timeleft":"00:20:00","status":"downloading","series":\(oldShow)},{"id":4,"downloadId":"C","size":9000,"sizeleft":9000,"status":"failed","series":\(oldShow)},
                        {"id":5,"trackedDownloadStatus":"error","size":10,"sizeleft":10,"series":{"id":9,"title":"Klemmt","tvdbId":90}},{"id":6}]}
            """,
        ])
        let found = try await client.search("harbor")
        XCTAssertEqual(found.map(\.id), ["serie-7", "serie-tvdb-71"])
        XCTAssertEqual(found.map(\.state), [.partly, .none])
        XCTAssertEqual(found[0].seasons, [
            WishSeason(number: 1, episodes: 8, state: .available), WishSeason(number: 2, episodes: 6, state: .partly), WishSeason(number: 3, episodes: 6, state: .none), WishSeason(number: 4, episodes: 0, state: .searching),
        ])
        XCTAssertEqual(found[1].rating, 8.1)
        XCTAssertEqual(found[1].poster?.absoluteString, "https://a.example/p.jpg")
        XCTAssertEqual(found[1].seasons, [WishSeason(number: 1, episodes: 0, state: .none)])
        let queue = try await client.queue()
        XCTAssertEqual(queue.map(\.id), ["serie-7", "serie-tvdb-90"])
        XCTAssertEqual(queue.map(\.state), [.loading, .failed])
        XCTAssertEqual(queue.map(\.progress), [0.5, nil])
        XCTAssertEqual(queue.map(\.minutesLeft), [20, nil])
        XCTAssertTrue(queue[0].matches(show(tmdb: 0, tvdb: 70)) && !queue[0].matches(show(tmdb: 8)) && !queue[0].matches(WishItem(tmdbId: 7, isMovie: true, title: "")))
    }

    /// Kennt Sonarr die Nummer bei TMDB nicht, sucht es nach dem Namen. Ein fremder Titel darf dabei nicht durchrutschen.
    func testFindsShowsByName() async throws {
        let (client, _) = sonarr(["/series/lookup?term=Harbor": #"[{"title":"Harbor","tvdbId":69,"tmdbId":5,"year":2024},{"title":"Harbor","tvdbId":70,"year":2024},{"title":"Harbor","tvdbId":71,"year":1999}]"#])
        var item = show()
        (item.otherTitle, item.year) = ("Harbor", 2024)
        let right = try await client.show(item)
        XCTAssertEqual(right?.tvdbId, 70)
        item.year = 2010
        let wrong = try await client.show(item)
        XCTAssertNil(wrong)
    }

    func testKnowsWhatIsStillOpen() {
        func isOpen(_ state: WishState, _ seasons: WishState..., isMovie: Bool = false) -> Bool {
            var item = WishItem(tmdbId: 1, isMovie: isMovie, title: "")
            item.state = state
            item.seasons = seasons.enumerated().map { WishSeason(number: $0.offset + 1, episodes: 8, state: $0.element) }
            return item.isOpen
        }
        XCTAssertTrue(isOpen(.searching, .searching, .none))
        XCTAssertFalse(isOpen(.searching, .searching, .available))
        XCTAssertFalse(isOpen(.available, .available, .none))
        XCTAssertTrue(isOpen(.partly))
        XCTAssertFalse(isOpen(.partly, isMovie: true))
    }
}
