import Foundation
import XCTest
@testable import JellyfinKit

final class JellyfinKitTests: XCTestCase {
    private func makeClient(_ base: String = "https://media.example/jellyfin") -> JellyfinClient {
        JellyfinClient(
            baseURL: URL(string: base)!,
            info: ClientInfo(client: "Pluuu Player", device: "Jürgens iPhone", deviceId: "abc", version: "0.1.0"),
            credentials: Credentials(userId: "u1", userName: "test", accessToken: "token")
        )
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JellyfinJSON.decoder().decode(type, from: Data(json.utf8))
    }

    // MARK: - Serveradresse

    func testCandidatesForPlainHost() {
        XCTAssertEqual(
            JellyfinClient.candidateURLs(from: " media.example ").map(\.absoluteString),
            ["https://media.example", "http://media.example", "http://media.example:8096"]
        )
    }

    func testCandidatesForHostWithPort() {
        XCTAssertEqual(
            JellyfinClient.candidateURLs(from: "192.168.1.5:8096/").map(\.absoluteString),
            ["http://192.168.1.5:8096", "https://192.168.1.5:8096"]
        )
    }

    func testCandidatesStripBrowserPath() {
        XCTAssertEqual(
            JellyfinClient.candidateURLs(from: "https://media.example/jellyfin/web/#/home").map(\.absoluteString),
            ["https://media.example/jellyfin"]
        )
        XCTAssertEqual(
            JellyfinClient.candidateURLs(from: "https://web.example").map(\.absoluteString),
            ["https://web.example"]
        )
        XCTAssertEqual(JellyfinClient.candidateURLs(from: "https://web").map(\.absoluteString), ["https://web"])
    }

    func testCandidatesRejectEmptyInput() {
        XCTAssertTrue(JellyfinClient.candidateURLs(from: "  ").isEmpty)
    }

    func testBaseURLAfterRedirect() {
        let url = URL(string: "https://media.example/jellyfin/System/Info/Public")!
        XCTAssertEqual(
            JellyfinClient.baseURL(fromPublicInfoURL: url)?.absoluteString, "https://media.example/jellyfin"
        )
    }

    // MARK: - Anfragen

    func testURLKeepsBasePathAndEncodesPlus() {
        let url = makeClient().url("/Items", query: [URLQueryItem(name: "searchTerm", value: "a+b c")])
        XCTAssertEqual(url.absoluteString, "https://media.example/jellyfin/Items?searchTerm=a%2Bb%20c")
    }

    func testAuthorizationHeaderIsASCII() {
        XCTAssertEqual(
            makeClient().authorizationHeader,
            "MediaBrowser Client=\"Pluuu%20Player\", Device=\"J%C3%BCrgens%20iPhone\", DeviceId=\"abc\", "
                + "Version=\"0.1.0\", Token=\"token\""
        )
    }

    func testDeviceProfileUsesServerSpelling() throws {
        let data = try JellyfinJSON.encoder().encode(DeviceProfile())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let direct = try XCTUnwrap((json["DirectPlayProfiles"] as? [[String: Any]])?.first)
        XCTAssertEqual(direct["Type"] as? String, "Video")
        XCTAssertTrue(try XCTUnwrap(direct["AudioCodec"] as? String).contains("truehd"))
        let transcoding = try XCTUnwrap((json["TranscodingProfiles"] as? [[String: Any]])?.first)
        XCTAssertEqual(transcoding["Protocol"] as? String, "hls")
    }

    // MARK: - Modelle

    func testItemDecoding() throws {
        let item = try decode(JellyfinItem.self, """
        {"Id":"e1","Name":"Pilot","Type":"Episode","IndexNumber":5,"ParentIndexNumber":2,"SeriesId":"s1",
         "RunTimeTicks":36000000000,"ImageTags":{"Primary":"tag1"},"UserData":{"PlaybackPositionTicks":6000000000}}
        """)
        XCTAssertEqual(item.kind, .episode)
        XCTAssertEqual(item.episodeLabel, "S2 E5")
        XCTAssertEqual(item.runtimeSeconds, 3600)
        XCTAssertEqual(item.resumeSeconds, 600)
        XCTAssertEqual(item.imageTag("Primary"), "tag1")
    }

    func testSearchRanking() throws {
        let page = try decode(ItemsPage.self, """
        {"Items":[{"Id":"1","Name":"Der Ninja","Type":"Movie"},{"Id":"2","Name":"Kaninjagd","Type":"Movie"},
         {"Id":"3","Name":"Ninjago","Type":"Series"},{"Id":"4","Name":"NINJAGO","Type":"Series"},
         {"Id":"5","Name":"Ünderdog","Type":"Movie"}]}
        """)
        XCTAssertEqual(SearchRanking.ranked(page.items, for: "ninja").map(\.id), ["3", "1", "2", "5"])
        XCTAssertEqual(SearchRanking.ranked(page.items, for: "under").first?.id, "5")
    }

    // MARK: - Wiedergabe

    func testPlanForServerFile() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"PlaySessionId":"p1","MediaSources":[{"Id":"m1","ETag":"e1","Protocol":"File","Path":"/filme/a.mkv",
         "SupportsDirectPlay":true,"TranscodingUrl":"/videos/x/master.m3u8?a=1","MediaStreams":[
          {"Index":0,"Type":"Video","Codec":"hevc"},
          {"Index":2,"Type":"Subtitle","Codec":"ass","IsExternal":false},
          {"Index":3,"Type":"Subtitle","Codec":"subrip","Language":"ger","IsExternal":true,
           "DeliveryUrl":"/Videos/i1/m1/Subtitles/3/0/Stream.srt"}]}]}
        """)
        let plan = try makeClient().plan(itemId: "i1", response: response)
        XCTAssertEqual(plan.candidates.map(\.method), [.server, .transcode])
        XCTAssertEqual(plan.candidates.map(\.url.absoluteString), [
            "https://media.example/jellyfin/Videos/i1/stream?static=true&mediaSourceId=m1&playSessionId=p1"
                + "&deviceId=abc&tag=e1",
            "https://media.example/jellyfin/videos/x/master.m3u8?a=1",
        ])
        XCTAssertFalse(plan.candidates[0].url.absoluteString.contains("token"))
        XCTAssertEqual(plan.externalSubtitles.map(\.url.absoluteString), [
            "https://media.example/jellyfin/Videos/i1/m1/Subtitles/3/0/Stream.srt",
        ])
    }

    func testRemoteSourceIsOpenedDirectlyWithoutToken() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"MediaSources":[{"Id":"m1","Protocol":"Http","IsRemote":true,"Path":"https://cdn.example/film.mkv?k=1",
         "RequiredHttpHeaders":{"User-Agent":"x"}}]}
        """)
        let plan = try makeClient().plan(itemId: "i1", response: response)
        XCTAssertEqual(plan.candidates.map(\.method), [.remote, .server])
        XCTAssertEqual(plan.candidates[0].url.absoluteString, "https://cdn.example/film.mkv?k=1")
        XCTAssertEqual(plan.candidates[0].headers, ["User-Agent": "x"])
    }

    func testLoopbackSourceIsLeftToTheServer() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"MediaSources":[{"Id":"m1","Protocol":"Http","IsRemote":true,"Path":"http://127.0.0.1:11470/a.mkv"}]}
        """)
        XCTAssertEqual(try makeClient().plan(itemId: "i1", response: response).candidates.map(\.method), [.server])
    }

    func testOrderPrefersSeekableOriginal() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"MediaSources":[{"Id":"m1","Protocol":"Http","Path":"https://cdn.example/a.mkv","TranscodingUrl":"/t.m3u8"}]}
        """)
        let plan = try makeClient().plan(itemId: "i1", response: response)
        let (remote, server) = (plan.candidates[0], plan.candidates[1])
        func order(_ remoteSupport: RangeSupport, _ serverSupport: RangeSupport) -> [StreamCandidate.Method] {
            plan.ordered(by: [remote: remoteSupport, server: serverSupport]).map(\.method)
        }
        XCTAssertEqual(order(.supported, .supported), [.remote, .server, .transcode])
        XCTAssertEqual(order(.unreachable, .supported), [.server, .transcode, .remote])
        XCTAssertEqual(order(.unreachable, .unsupported), [.transcode, .server, .remote])
    }

    func testPlanUsesChosenVersion() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"MediaSources":[{"Id":"a","SupportsDirectPlay":true},{"Id":"b","SupportsDirectPlay":false}]}
        """)
        let client = makeClient()
        XCTAssertEqual(try client.plan(itemId: "i1", response: response).source.id, "a")
        XCTAssertEqual(try client.plan(itemId: "i1", mediaSourceId: "b", response: response).source.id, "b")
    }

    func testVersionInfoFromName() throws {
        let source = try decode(JellyfinMediaSource.self, #"""
        {"Id":"a","Size":4110000000,"Name":"🔥 4K UHD\n🎬 Orbit.Neun.S01E01.German.DL.DV.HEVC\n🗣️ 🇩🇪 🇬🇧\n📦 4.11 GB"}
        """#)
        let info = VersionInfo(source)
        XCTAssertEqual(info.title, "🔥 4K UHD")
        XCTAssertEqual(info.details.count, 3)
        XCTAssertEqual(info.resolution, "4K")
        XCTAssertEqual(info.dynamicRange, ["Dolby Vision"])
        XCTAssertEqual(info.languages, ["DE", "EN"])
        XCTAssertEqual(info.codec, "HEVC")
        XCTAssertEqual(info.sizeInGigabytes ?? 0, 4.11, accuracy: 0.001)
    }

    func testVersionInfoWithSymbolsAndFlags() throws {
        let source = try decode(JellyfinMediaSource.self, #"""
        {"Id":"a","Name":"🔥4K UHD\n🎬 Orbit (2021)\n🎥 Bluray Remux 📺 DV | HDR 🎞️ HEVC\n🎧 Atmos 🗣️ 🇬🇧 / 🇫🇷 / 🇩🇪"}
        """#)
        XCTAssertEqual(VersionInfo(source).badges, ["4K", "Dolby Vision", "HDR", "Dolby Atmos", "EN", "FR", "DE"])
    }

    func testVersionInfoPrefersStreams() throws {
        let source = try decode(JellyfinMediaSource.self, """
        {"Id":"a","Name":"Film 720p","MediaStreams":[
         {"Type":"Video","Codec":"h264","Width":1920,"Height":1080,"VideoRangeType":"SDR"},
         {"Type":"Audio","Codec":"ac3","Channels":6,"Language":"ger"},{"Type":"Audio","Codec":"aac","Language":"eng"},
         {"Type":"Audio","Codec":"aac","Language":"und"}]}
        """)
        XCTAssertEqual(VersionInfo(source).badges, ["1080p", "Dolby Digital", "5.1", "DE", "EN"])
        XCTAssertEqual(VersionInfo(source).codec, "H.264")
    }

    func testHDRNamesAreToldApart() throws {
        func range(_ name: String) throws -> [String] {
            VersionInfo(try decode(JellyfinMediaSource.self, "{\"Name\":\"\(name)\"}")).dynamicRange
        }
        XCTAssertEqual(try range("Film.HDR10+.HEVC"), ["HDR10+"])
        XCTAssertEqual(try range("Film.HDR10.x265"), ["HDR10"])
        XCTAssertEqual(try range("Film DV HDR"), ["Dolby Vision", "HDR"])
        XCTAssertEqual(try range("Film DVD"), [])
    }

    func testNextEpisodeKeepsQualityAndLanguage() throws {
        let versions = try decode([JellyfinMediaSource].self, """
        [{"Id":"1","Name":"2160p English DV"},{"Id":"2","Name":"1080p German"},{"Id":"3","Name":"2160p German HDR"}]
        """)
        let previous = try decode(JellyfinMediaSource.self, #"{"Id":"x","Name":"2160p German HDR HEVC"}"#)
        XCTAssertEqual(VersionInfo.closest(to: previous, in: versions)?.id, "3")
        let response = PlaybackInfoResponse(mediaSources: versions, playSessionId: nil, errorCode: nil)
        XCTAssertEqual(try makeClient().plan(itemId: "i", like: previous, response: response).source.id, "3")
        XCTAssertEqual(try makeClient().plan(itemId: "i", mediaSourceId: "2", like: previous, response: response).source.id, "2")
    }

    func testPlanWithoutSourceFails() throws {
        let response = try decode(PlaybackInfoResponse.self, #"{"MediaSources":[],"ErrorCode":"NotAllowed"}"#)
        XCTAssertThrowsError(try makeClient().plan(itemId: "i1", response: response)) {
            XCTAssertEqual($0 as? JellyfinError, .notPlayable("NotAllowed"))
        }
    }

    func testAudioFormatLabels() {
        func label(_ codec: String, _ profile: String?, _ pipeline: String, atmos: Bool = false) -> String {
            AudioFormat(codec: codec, profile: profile, isAtmos: atmos, isDTSX: false, pipeline: pipeline).label
        }
        XCTAssertEqual(label("eac3", nil, "Stream-copy (EAC3+JOC Atmos)", atmos: true), "Dolby Atmos")
        XCTAssertEqual(label("ac3", nil, "Stream-copy (AC3)"), "Dolby Digital")
        XCTAssertEqual(label("dts", "DTS-HD MA", "DTS → FLAC bridge"), "DTS-HD MA → PCM")
        XCTAssertEqual(label("dts", nil, "DTS → EAC3 bridge"), "DTS → Dolby Digital+")
        XCTAssertEqual(
            label("truehd", "Dolby TrueHD + Dolby Atmos", "TRUEHD Atmos → PCM 7.1.4"), "TrueHD Atmos → Raumklang 7.1.4"
        )
        XCTAssertEqual(label("pcm_s24le", nil, "PCM → FLAC bridge"), "PCM")
    }

    func testPeopleAndProviderIds() throws {
        let item = try decode(JellyfinItem.self, """
        {"Id":"m","ProviderIds":{"Tmdb":"274862","Imdb":null},
         "People":[{"Id":"p","Name":"A","Role":"Lloyd","Type":"Actor","PrimaryImageTag":"t"},{"Id":"q","Type":"Director"}]}
        """)
        XCTAssertEqual(item.people?.filter(\.isActor).map(\.id), ["p"])
        XCTAssertEqual(item.providerIds?["Tmdb"] ?? nil, "274862")
        XCTAssertEqual(makeClient().imageURL(for: item.people![0], width: 100)?.path, "/jellyfin/Items/p/Images/Primary")
    }

    // MARK: - Qualitätsangaben

    func testBadges() throws {
        func badges(_ video: String, _ audio: String) throws -> [String] {
            MediaBadges.badges(for: try decode(JellyfinMediaSource.self, """
            {"MediaStreams":[{"Type":"Video",\(video)},{"Type":"Audio",\(audio)}]}
            """))
        }
        XCTAssertEqual(
            try badges(
                #""Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10Plus""#,
                #""Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8"#
            ),
            ["4K", "Dolby Vision", "HDR10+", "TrueHD Atmos", "7.1"]
        )
        XCTAssertEqual(
            try badges(
                #""Width":1920,"Height":800,"VideoRangeType":"SDR""#,
                #""Codec":"dts","Profile":"DTS-HD MA + DTS:X","Channels":8"#
            ),
            ["1080p", "DTS:X", "7.1"]
        )
        XCTAssertEqual(
            try badges(
                #""Width":3840,"Height":2160,"VideoRangeType":"HDR10""#,
                #""Codec":"dts","Profile":"DTS-HD MA","Channels":6"#
            ),
            ["4K", "HDR10", "DTS-HD MA", "5.1"]
        )
        XCTAssertEqual(
            try badges(#""Width":720,"Height":576"#, #""Codec":"eac3","AudioSpatialFormat":"DolbyAtmos","Channels":6"#),
            ["SD", "Dolby Atmos", "5.1"]
        )
    }

    // MARK: - Lossless

    func testLosslessCodecs() {
        XCTAssertTrue(LosslessAudio.isLossless(codec: "truehd", profile: nil))
        XCTAssertTrue(LosslessAudio.isLossless(codec: "dts", profile: "DTS-HD MA + DTS:X"))
        XCTAssertTrue(LosslessAudio.isLossless(codec: "pcm_s24le", profile: nil))
        XCTAssertFalse(LosslessAudio.isLossless(codec: "dts", profile: "DTS-HD HRA"))
        XCTAssertFalse(LosslessAudio.isLossless(codec: "dts", profile: nil))
        XCTAssertFalse(LosslessAudio.isLossless(codec: "eac3", profile: "Dolby Digital Plus + Dolby Atmos"))
        XCTAssertFalse(LosslessAudio.isLossless(codec: "pcm_alaw", profile: nil))
    }

    func testLosslessStateFollowsPipeline() {
        func state(_ codec: String, _ pipeline: String) -> LosslessAudio.State {
            LosslessAudio.state(codec: codec, profile: codec == "dts" ? "DTS-HD MA + DTS:X" : nil, pipeline: pipeline)
        }
        XCTAssertEqual(state("truehd", "TRUEHD → FLAC bridge"), .active)
        XCTAssertEqual(state("truehd", "libavcodec TRUEHD → CoreAudio"), .active)
        XCTAssertEqual(state("truehd", "TRUEHD → EAC3 bridge"), .convertedToDolby)
        XCTAssertEqual(state("truehd", "TRUEHD Atmos → PCM 7.1.4"), .heightChannels)
        XCTAssertEqual(state("dts", "DTS:X → PCM 7.1.4"), .heightChannels)
        XCTAssertEqual(state("ac3", "Stream-copy (AC3)"), .sourceIsLossy)
    }

    func testTicksIgnoreInvalidTimes() {
        XCTAssertEqual(Ticks.from(seconds: 1.5), 15_000_000)
        XCTAssertEqual(Ticks.from(seconds: .nan), 0)
        XCTAssertEqual(Ticks.from(seconds: -3), 0)
    }

    // MARK: - Kategorien

    private func movie(_ id: String, _ name: String, extra: String = "") throws -> JellyfinItem {
        try decode(JellyfinItem.self, "{\"Id\":\"\(id)\",\"Name\":\"\(name)\",\"Type\":\"Movie\"\(extra)}")
    }

    func testAnimeIsRecognised() throws {
        XCTAssertTrue(try movie("1", "A", extra: #","Genres":["Drama","Anime"]"#).isAnime)
        XCTAssertTrue(try movie("2", "B", extra: #","Tags":["based on anime"]"#).isAnime)
        XCTAssertTrue(try movie("3", "C", extra: #","ProviderIds":{"AniList":"7"}"#).isAnime)
        XCTAssertFalse(try movie("4", "D", extra: #","Genres":["Animation"],"ProviderIds":{"Imdb":"tt1"}"#).isAnime)
    }

    func testPagerWalksThroughAllQueriesWithoutDuplicates() async throws {
        let first = TitleQuery(types: ["Movie"], genre: "Anime"), second = TitleQuery(types: ["Movie"], tag: "anime")
        let pages = [
            first: [try movie("1", "A"), try movie("2", "B"), try movie("3", "C")],
            second: [try movie("2", "B"), try movie("4", "D")],
        ]
        var pager = TitlePager([first, second], limit: 2)
        var found: [String] = []
        while true {
            let page = try await pager.next { query, start, limit in Array(pages[query]!.dropFirst(start).prefix(limit)) }
            if page.isEmpty { break }
            found += page.map(\.id)
        }
        XCTAssertEqual(found, ["1", "2", "3", "4"])
        XCTAssertTrue(pager.isFinished)
    }

    func testPagerSkipsPagesWithoutMatches() async throws {
        let all = try (0 ..< 6).map { try movie("\($0)", "T\($0)") }
        var pager = TitlePager([TitleQuery(types: ["Movie"])], limit: 2) { $0.id == "5" }
        let page = try await pager.next { _, start, limit in Array(all.dropFirst(start).prefix(limit)) }
        XCTAssertEqual(page.map(\.id), ["5"])
    }

    // MARK: - Live-TV

    func testProgramTimes() throws {
        let program = try decode(LiveProgram.self, """
        {"Id":"p","Name":"Tagesschau","StartDate":"2026-12-27T19:00:00.0000000Z","EndDate":"2026-12-27T19:15:00.0000000Z"}
        """)
        let start = try XCTUnwrap(program.start)
        XCTAssertEqual(program.end?.timeIntervalSince(start), 900)
        XCTAssertEqual(program.progress(at: start.addingTimeInterval(450)) ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(program.progress(at: start.addingTimeInterval(9000)), 1)
    }

    func testChannelGoesThroughServerFirst() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"PlaySessionId":"s","MediaSources":[{"Id":"c","Protocol":"Http","Path":"http://tv.example/1.ts","LiveStreamId":"live1",
         "TranscodingUrl":"/videos/c/master.m3u8"}]}
        """)
        let plan = try makeClient().plan(itemId: "c", response: response)
        XCTAssertTrue(plan.source.isLive)
        XCTAssertEqual(plan.ordered(by: [:]).map(\.method), [.server, .transcode, .remote])
        XCTAssertTrue(plan.candidates[0].url.absoluteString.contains("liveStreamId=live1"))
    }

    func testChannelPlaylistOpensDirectly() throws {
        let response = try decode(PlaybackInfoResponse.self, """
        {"MediaSources":[{"Id":"c","Protocol":"Http","Path":"https://tv.example/1/index.m3u8","IsInfiniteStream":true}]}
        """)
        XCTAssertEqual(try makeClient().plan(itemId: "c", response: response).ordered(by: [:]).first?.method, .remote)
    }

    // MARK: - Suchvorschläge

    func testSuggestionsPreferTitleStart() throws {
        let items = [try movie("1", "Der Neonregen"), try movie("2", "Neonregen"), try movie("3", "Salzwind")]
        XCTAssertEqual(SearchRanking.matches(items, for: "neo", limit: 5).map(\.id), ["2", "1"])
        XCTAssertTrue(SearchRanking.matches(items, for: " ", limit: 5).isEmpty)
    }

    func testCorrectionFindsTypos() throws {
        let items = [try movie("1", "Neonregen"), try movie("2", "Föhnsturm")]
        XCTAssertEqual(SearchRanking.correction(for: "Neonrgen", in: items), "Neonregen")
        XCTAssertEqual(SearchRanking.correction(for: "fohnstrum", in: items), "Föhnsturm")
        XCTAssertNil(SearchRanking.correction(for: "Kometenjahr", in: items))
        XCTAssertNil(SearchRanking.correction(for: "Neo", in: items))
    }

    func testItemsSurviveSaving() throws {
        let item = try movie("1", "A", extra: #","ImageTags":{"Primary":"t"},"RunTimeTicks":10,"UserData":{"Played":true}"#)
        XCTAssertEqual(try JSONDecoder().decode(JellyfinItem.self, from: JSONEncoder().encode(item)), item)
    }
}
