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
        XCTAssertEqual(label("eac3", nil, "Stream-copy (EAC3+JOC Atmos)"), "Dolby Atmos")
        XCTAssertEqual(label("eac3", nil, "Stream-copy (EAC3)"), "Dolby Digital+")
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
            ["4K", "Dolby Vision", "HDR10+", "TrueHD Atmos", "7.1", "Lossless"]
        )
        XCTAssertEqual(
            try badges(
                #""Width":1920,"Height":800,"VideoRangeType":"SDR""#,
                #""Codec":"dts","Profile":"DTS-HD MA + DTS:X","Channels":8"#
            ),
            ["1080p", "DTS:X", "7.1", "Lossless"]
        )
        XCTAssertEqual(
            try badges(
                #""Width":3840,"Height":2160,"VideoRangeType":"HDR10""#,
                #""Codec":"dts","Profile":"DTS-HD MA","Channels":6"#
            ),
            ["4K", "HDR10", "DTS-HD MA", "5.1", "Lossless"]
        )
        XCTAssertEqual(
            try badges(#""Width":720,"Height":576"#, #""Codec":"eac3","AudioSpatialFormat":"DolbyAtmos","Channels":6"#),
            ["SD", "Dolby Atmos", "5.1"]
        )
    }

    /// Online-Quellen kennt der Server vor dem Abspielen oft nicht genau. Dann hilft ihr Name.
    func testBadgesFromTheName() throws {
        let source = try decode(JellyfinMediaSource.self, #"{"Id":"b","Name":"4K kompakt\nNordlicht.2025.2160p.HDR10.HEVC.Atmos.5.1"}"#)
        XCTAssertEqual(MediaBadges.badges(for: source).prefix(2), ["4K", "HDR10"])
        XCTAssertTrue(MediaBadges.badges(for: source).contains { $0.contains("Atmos") }, "\(MediaBadges.badges(for: source))")
    }

    func testSoundFromTheName() throws {
        func sound(_ name: String) throws -> [String] { VersionInfo(try decode(JellyfinMediaSource.self, "{\"Id\":\"b\",\"Name\":\"\(name)\"}")).audio }
        XCTAssertEqual(try sound("Film.2023.German.DL.2160p.UHD.BluRay.TrueHD.7.1.Atmos.HEVC"), ["TrueHD Atmos", "Lossless"])
        XCTAssertEqual(try sound("Film.TrueHD7.1.x265"), ["Dolby TrueHD", "Lossless"])
        XCTAssertEqual(try sound("Film.DTS-HD.MA.5.1.x265"), ["DTS-HD MA", "Lossless"])
        XCTAssertEqual(try sound("Film.DTS-HDMA7.1"), ["DTS-HD MA", "Lossless"])
        XCTAssertEqual(try sound("Film.DTS-X.7.1"), ["DTS:X", "Lossless"])
        XCTAssertEqual(try sound("Anime.FLAC2.0.x265"), ["FLAC", "Lossless"])
        XCTAssertEqual(try sound("Film.DTS-HD.HRA"), ["DTS-HD"])
        XCTAssertEqual(try sound("Film.DTS.x264"), ["DTS"])
        XCTAssertEqual(try sound("Film.DDP5.1.Atmos.H.265"), ["Dolby Atmos"])
        XCTAssertEqual(try sound("Film.DDPA5.1.H.265"), ["Dolby Atmos"])
        XCTAssertEqual(try sound("Film.DDP5.1.H.265"), ["Dolby Digital+"])
        XCTAssertEqual(try sound("Film.EAC3.DL"), ["Dolby Digital+"])
        XCTAssertEqual(try sound("Film.AC3.5.1.x264"), ["Dolby Digital"])
        XCTAssertEqual(try sound("Film.DD5.1.x264"), ["Dolby Digital"])
        XCTAssertEqual(try sound("Addendum.2160p.AAC"), [])
    }

    // MARK: - Tonspur und Ausgang

    func testPlanFollowsTheOutput() {
        func plan(_ conversion: AudioConversion, _ kind: AudioRoute.Kind, _ channels: Int, heights: Bool = true) -> [Bool] {
            let plan = AudioPlan(conversion, wantsHeights: heights, route: AudioRoute(kind: kind, channels: channels))
            return [plan.isLossless, plan.rendersHeights]
        }
        // Receiver oder Soundbar an eARC: ohne Verlust und mit Höhen.
        for channels in [6, 8, 32] { XCTAssertEqual(plan(.automatic, .hdmi, channels), [true, true]) }
        // Älteres ARC: PCM käme nur in Stereo an, Dolby Digital Plus behält 5.1.
        XCTAssertEqual(plan(.automatic, .hdmi, 2), [false, false])
        XCTAssertEqual(plan(.dolby, .hdmi, 2), [false, false])
        // Wer es ausdrücklich will, bekommt PCM auch dort.
        XCTAssertEqual(plan(.lossless, .hdmi, 2), [true, true])
        XCTAssertEqual(plan(.dolby, .hdmi, 8), [false, true])
        // Noch unbekannt: die sichere Wahl.
        XCTAssertEqual(plan(.automatic, .hdmi, 0), [false, true])
        XCTAssertEqual(plan(.automatic, .airPlay, 2), [false, true])
        XCTAssertEqual(plan(.automatic, .other, 2), [true, true])
        XCTAssertEqual(plan(.automatic, .hdmi, 8, heights: false), [true, false])
    }

    private func track(_ id: Int, _ language: String?, _ codec: String, _ profile: String? = nil, _ channels: Int = 6, isDefault: Bool = false, atmos: Bool = false, special: Bool = false) -> AudioTrack {
        AudioTrack(id: id, language: language, codec: codec, profile: profile, channels: channels, isDefault: isDefault, isAtmos: atmos, isDTSX: profile?.contains("DTS:X") == true, isSpecial: special)
    }

    func testBestTrackOfTheSameLanguage() {
        func best(_ tracks: [AudioTrack], from current: Int? = nil, _ language: String = "", lossless: Bool = true) -> Int? {
            AudioTrack.better(than: current, language: language, in: tracks, isLossless: lossless)
        }
        let film = [
            track(1, "ger", "ac3", isDefault: true), track(2, "deu", "truehd", "Dolby TrueHD + Dolby Atmos", 8, atmos: true), track(3, "eng", "truehd", nil, 8),
            track(4, "ger", "dts", "DTS-HD MA"), track(5, "ger", "truehd", nil, 8, special: true),
        ]
        XCTAssertEqual(best(film), 2, "Neben Dolby Digital liegt TrueHD Atmos in derselben Sprache.")
        XCTAssertEqual(best(film, from: 1), 2)
        XCTAssertNil(best(film, from: 2), "Die beste läuft schon.")
        XCTAssertNil(best(film, "en"), "Englisch hat nur eine Spur, dort gibt es nichts Besseres.")
        XCTAssertEqual(best(film, from: 5), 2, "Vom Kommentar geht es zum Film.")
        // Ein verlustfreies Stereo ersetzt kein 5.1.
        XCTAssertNil(best([track(1, "jpn", "ac3", isDefault: true), track(2, "jpn", "flac", nil, 2)]))
        XCTAssertEqual(best([track(1, "jpn", "aac", nil, 2, isDefault: true), track(2, "jpn", "flac", nil, 2)]), 2)
        // DTS:X vor DTS-HD, beides vor Dolby Digital Plus.
        XCTAssertEqual(best([track(1, "de", "eac3", isDefault: true), track(2, "de", "dca", "DTS-HD MA"), track(3, "de", "dca", "DTS-HD MA + DTS:X", 8)]), 3)
        // Kommt am Ausgang nur Dolby an, ist fertiges Atmos besser als umgewandeltes TrueHD.
        let mixed = [track(1, "de", "truehd", nil, 8, isDefault: true), track(2, "de", "eac3", nil, 6, atmos: true)]
        XCTAssertEqual(best(mixed, lossless: false), 2)
        XCTAssertNil(best(mixed))
        // Ohne Angabe der Sprache bleibt es, wie es ist.
        XCTAssertNil(best([track(1, nil, "ac3", isDefault: true), track(2, nil, "truehd")]))
        XCTAssertNil(best([track(1, "ger", "ac3", isDefault: true), track(2, nil, "truehd")]))
        XCTAssertNil(best([]))
        XCTAssertEqual(AudioTrack.best(language: "en", in: film, isLossless: true), 3, "Ohne Besseres bleibt die Standardspur der Sprache.")
        XCTAssertEqual(AudioTrack.best(language: "", in: film, isLossless: true), 2)
        XCTAssertTrue(track(4, "ger", "dts").matches(track(4, "deu", "dca")))
        XCTAssertFalse(track(4, "ger", "dts").matches(track(4, "eng", "dts")))
        XCTAssertFalse(track(4, "ger", "dts").matches(track(4, "ger", "ac3")))
    }

    func testTracksFromTheServer() throws {
        func track(_ json: String) throws -> AudioTrack? { AudioTrack(try decode(JellyfinStream.self, json)) }
        let atmos = try track(#"{"Type":"Audio","Index":2,"Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Language":"ger","Channels":8,"IsDefault":true}"#)
        XCTAssertEqual(atmos.map { [$0.isAtmos, $0.isDefault, $0.isSpecial] }, [true, true, false])
        XCTAssertEqual(try track(#"{"Type":"Audio","Index":3,"Codec":"ac3","Title":"Director's Commentary"}"#)?.isSpecial, true)
        XCTAssertNil(try track(#"{"Type":"Audio","Index":4,"Codec":"ac3","IsExternal":true}"#))
        XCTAssertNil(try track(#"{"Type":"Audio","Codec":"ac3"}"#))
    }

    func testLosslessIsShown() {
        XCTAssertTrue(LosslessAudio.isShown(.active, pipeline: "TRUEHD → FLAC bridge"))
        XCTAssertTrue(LosslessAudio.isShown(.heightChannels, pipeline: "TRUEHD Atmos → PCM 7.1.4"))
        XCTAssertFalse(LosslessAudio.isShown(.heightChannels, pipeline: "TRUEHD Atmos → APAC 7.1.4"))
        XCTAssertFalse(LosslessAudio.isShown(.convertedToDolby, pipeline: "TRUEHD → EAC3 bridge"))
        XCTAssertFalse(LosslessAudio.isShown(nil, pipeline: ""))
    }

    func testAtmosOfATrack() throws {
        func atmos(_ name: String, _ streams: String, _ index: Int = 1, _ codec: String = "eac3") throws -> Bool {
            try decode(JellyfinMediaSource.self, "{\"Id\":\"b\",\"Name\":\"\(name)\",\"MediaStreams\":[\(streams)]}").hasAtmos(track: index, codec: codec)
        }
        let plain = #"{"Type":"Audio","Index":1,"Codec":"eac3"}"#, second = #"{"Type":"Audio","Index":2,"Codec":"eac3"}"#
        XCTAssertTrue(try atmos("Film", #"{"Type":"Audio","Index":1,"Codec":"eac3","AudioSpatialFormat":"DolbyAtmos"}"#))
        XCTAssertTrue(try atmos("Film", #"{"Type":"Audio","Index":1,"Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos"}"#, 1, "truehd"))
        XCTAssertTrue(try atmos("Film.2160p.DDP5.1.Atmos", ""))
        XCTAssertTrue(try atmos("Film.2160p.DDP5.1.Atmos", plain + "," + second))
        XCTAssertFalse(try atmos("Film.2160p.DDP5.1.Atmos", plain + "," + second, 2), "Der Name gilt nur für die erste Spur.")
        XCTAssertFalse(try atmos("Film.2160p.DDP5.1", plain))
        XCTAssertFalse(try atmos("Atmosphere.2160p", plain))
        XCTAssertFalse(try atmos("Film.Atmos", #"{"Type":"Audio","Index":1,"Codec":"aac"}"#, 1, "aac"))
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

    func testEpisodeTerms() {
        XCTAssertEqual(EpisodeTerm("Naruto S01E02"), EpisodeTerm(title: "naruto", season: 1, number: 2))
        XCTAssertEqual(EpisodeTerm("Naruto: Shippūden s2e13"), EpisodeTerm(title: "naruto shippuden", season: 2, number: 13))
        XCTAssertEqual(EpisodeTerm("Naruto 1x02"), EpisodeTerm(title: "naruto", season: 1, number: 2))
        XCTAssertEqual(EpisodeTerm("Naruto Staffel 1 Folge 20"), EpisodeTerm(title: "naruto", season: 1, number: 20))
        XCTAssertEqual(EpisodeTerm("Naruto Folge 27"), EpisodeTerm(title: "naruto", season: nil, number: 27))
        XCTAssertEqual(EpisodeTerm("Naruto 027"), EpisodeTerm(title: "naruto", season: nil, number: 27))
        for text in ["Naruto", "1917", "Blade Runner 2049", "Naruto Folge", ""] { XCTAssertNil(EpisodeTerm(text), text) }
    }

    private func episode(_ id: String, _ season: Int, _ number: Int) throws -> JellyfinItem {
        try decode(JellyfinItem.self, "{\"Id\":\"\(id)\",\"Type\":\"Episode\",\"ParentIndexNumber\":\(season),\"IndexNumber\":\(number)}")
    }

    func testCountsThroughSeasons() throws {
        XCTAssertEqual(EpisodeCount.numbers([try episode("a", 1, 1), try episode("b", 1, 2), try episode("c", 2, 1), try episode("x", 0, 1)]), ["a": 1, "b": 2, "c": 3])
        // Zählt die zweite Staffel schon weiter, stimmt die Nummer so.
        XCTAssertEqual(EpisodeCount.numbers([try episode("a", 1, 1), try episode("b", 1, 2), try episode("c", 2, 3)]), ["a": 1, "b": 2, "c": 3])
        // Fehlt etwas, wird nicht geraten.
        XCTAssertEqual(EpisodeCount.numbers([try episode("a", 1, 1), try episode("b", 1, 3), try episode("c", 2, 1)]), ["a": 1])
        XCTAssertEqual(EpisodeCount.numbers([try episode("c", 2, 1)]), [:])
    }

    func testSameTitleNeedsProof() throws {
        let film = try movie("1", "Nordlicht", extra: #","ProductionYear":2025"#)
        XCTAssertTrue(film.isSameTitle(as: try movie("2", "NORDLICHT!", extra: #","ProductionYear":2025"#)))
        XCTAssertFalse(film.isSameTitle(as: try movie("2", "Nordlicht", extra: #","ProductionYear":1998"#)))
        XCTAssertFalse(film.isSameTitle(as: try movie("2", "Nordlicht")))
        let known = try movie("3", "Aurora", extra: #","ProviderIds":{"Tmdb":"7"}"#)
        XCTAssertTrue(known.isSameTitle(as: try movie("4", "Nordlicht", extra: #","ProviderIds":{"Tmdb":"7","Imdb":"tt1"}"#)))
        XCTAssertFalse(known.isSameTitle(as: try movie("4", "Aurora", extra: #","ProviderIds":{"Tmdb":"8"}"#)))
    }

    func testFindsWordsInAnyOrder() throws {
        let titles = [try movie("1", "Naruto: Shippūden"), try movie("2", "Boruto", extra: #","OriginalTitle":"Naruto Next Generations""#), try movie("3", "Neonregen")]
        XCTAssertEqual(SearchRanking.matches(titles, for: "naruto shippuden", limit: 9).map(\.id), ["1"])
        XCTAssertEqual(SearchRanking.matches(titles, for: "shippuden naruto", limit: 9).map(\.id), ["1"])
        XCTAssertEqual(SearchRanking.matches(titles, for: "naruto", limit: 9).map(\.id), ["1", "2"])
    }

    /// Das Token geht nur an den eigenen Server.
    func testOnlyNewerVersionsCount() {
        for (tag, current, isNewer) in [("v0.19.0", "0.18.0", true), ("v0.10.0", "0.9.9", true), ("v1.0", "0.99.3", true), ("v0.19.0", "0.19.0", false), ("v0.19", "0.19.0", false), ("v0.18.0", "0.19.0", false), ("apk", "0.9.0", false)] {
            XCTAssertEqual(AppRelease(tag: tag).isNewer(than: current), isNewer, "\(tag) \(current)")
        }
    }

    func testUncheckedSources() throws {
        func source(_ text: String) throws -> Bool { try decode(JellyfinMediaSource.self, text).isUnchecked }
        XCTAssertTrue(try source(#"{"Id":"a","Protocol":"Http","Path":"https://server.example/v/m1/stream"}"#))
        XCTAssertFalse(try source(#"{"Id":"a","Protocol":"Http","MediaStreams":[{"Type":"Video","Index":0}]}"#))
        XCTAssertFalse(try source(#"{"Id":"a","Protocol":"File","Path":"/filme/a.mkv"}"#))
    }

    func testGermanInAnySpelling() {
        for language in ["de", "deu", "ger", "German", "Deutsch", "de-DE", "de-AT", "de-CH"] { XCTAssertEqual(VersionInfo.languageCode(language), "DE", language) }
    }

    func testExtensionIsOnTheSameMachine() throws {
        func found(_ server: String, _ address: String?) -> String? { CatalogClient.locate(server: URL(string: server)!, address: address)?.absoluteString }
        XCTAssertEqual(found("https://film.example:8096", ""), "https://film.example:8790")
        XCTAssertEqual(found("http://192.168.1.5:8096", nil), "http://192.168.1.5:8790")
        XCTAssertEqual(found("https://film.example", "film.example:9000"), "https://film.example:9000")
        XCTAssertNil(found("https://film.example:8096", "https://boese.example:8790"))
        XCTAssertNil(found("https://film.example:8096", "https://film.example.boese.example"))
        XCTAssertNil(found("https://film.example:8096", "https://film.example@boese.example"))
        XCTAssertNil(found("https://film.example:8096", "http://film.example:8790"))
    }

    func testErasStayShort() {
        XCTAssertEqual(Era.choices([1998, 2026, 2024, 2019, 2012, 1994, 0]).map(\.title), ["2026", "2024", "2010er", "1990er"])
        XCTAssertEqual(Era.choices([2010, 2009]).map(\.title), ["2010", "2000er"])
        XCTAssertTrue(Era.choices([]).isEmpty)
        XCTAssertEqual(Era(1990, 1999).years.count, 10)
    }

    func testFilterOnTheDevice() throws {
        let seen = try movie("1", "A", extra: #","ProductionYear":1994,"OfficialRating":"FSK-12","UserData":{"Played":true,"IsFavorite":true}"#)
        let open = try movie("2", "B", extra: #","UserData":{"PlaybackPositionTicks":6000000000}"#)
        let series = try decode(JellyfinItem.self, #"{"Id":"s","Type":"Series"}"#)
        func found(_ filter: TitleFilter) -> [String] { [seen, open, series].filter { filter.includes($0, startedSeries: ["s"]) }.map(\.id) }
        XCTAssertEqual(found(TitleFilter()), ["1", "2", "s"])
        XCTAssertEqual(found(TitleFilter(watched: .unplayed)), ["2", "s"])
        XCTAssertEqual(found(TitleFilter(watched: .started)), ["2", "s"])
        XCTAssertEqual(found(TitleFilter(watched: .played)), ["1"])
        XCTAssertEqual(found(TitleFilter(onlyFavorites: true, era: Era(1990, 1999), rating: "FSK-12")), ["1"])
        XCTAssertTrue(found(TitleFilter(era: Era(2020))).isEmpty)
    }

    func testListsAreFolders() throws {
        let list = try decode(JellyfinItem.self, #"{"Id":"p","Type":"Playlist","MediaType":"Audio"}"#)
        XCTAssertTrue(list.kind == .collection && list.isPlaylist && !list.canBePlayed)
        XCTAssertEqual(list.mediaType, "Audio")
    }

    /// Manche Plugins beachten `startIndex` nicht und schicken immer dieselbe volle Seite.
    func testPagerEndsWhenTheServerCannotPage() async throws {
        let all = try (0 ..< 4).map { try movie("\($0)", "T\($0)") }, first = TitleQuery(types: ["Movie"]), second = TitleQuery(types: ["Series"])
        var asked = 0
        var pager = TitlePager([first, second], limit: 2)
        var found: [String] = []
        while true {
            let page = try await pager.next { query, _, _ in
                asked += 1
                if asked > 20 { throw JellyfinError.serverNotFound }
                // Die zweite Abfrage beginnt mit lauter Bekanntem und darf deshalb nicht enden.
                return query == first ? Array(all.prefix(2)) : asked == 3 ? Array(all.prefix(2)) : Array(all.suffix(2))
            }
            if page.isEmpty { break }
            found += page.map(\.id)
        }
        XCTAssertEqual(found, ["0", "1", "2", "3"])
        XCTAssertTrue(pager.isFinished)

        var none = TitlePager([first], limit: 2) { _ in false }
        let empty = try await none.next { _, _, _ in
            asked += 1
            if asked > 40 { throw JellyfinError.serverNotFound }
            return Array(all.prefix(2))
        }
        XCTAssertTrue(empty.isEmpty)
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

    private func plan(_ source: String, _ options: StreamOptions = StreamOptions()) throws -> PlaybackPlan {
        let response = try decode(PlaybackInfoResponse.self, #"{"PlaySessionId":"s","MediaSources":[{"Id":"c",\#(source)}]}"#)
        return try makeClient().plan(itemId: "c", response: response, options: options)
    }

    private func ways(_ plan: PlaybackPlan) -> [StreamCandidate.Method] {
        plan.ordered(by: Dictionary(uniqueKeysWithValues: plan.candidates.map { ($0, RangeSupport.supported) })).map(\.method)
    }

    func testPlaylistFallsBackToTranscodeBeforeServer() throws {
        let plan = try plan(#""Protocol":"Http","Path":"https://tv.example/1.m3u8","LiveStreamId":"l","TranscodingUrl":"/videos/c/live.m3u8""#)
        XCTAssertEqual(ways(plan), [.remote, .transcode, .server])
    }

    func testSharedStreamIsNeverOpenedUnderItsInnerAddress() throws {
        let path = "http://10.0.0.5:8096/LiveTv/LiveStreamFiles/9f/stream.ts"
        XCTAssertEqual(ways(try plan(#""Protocol":"Http","Path":"\#(path)","LiveStreamId":"l""#)), [.server])
    }

    // MARK: - Programmübersicht

    private static let noon = Date(timeIntervalSince1970: 1_798_459_200)

    private func program(_ id: String, _ start: Double, _ end: Double) throws -> LiveProgram {
        let (first, last) = (Self.noon.addingTimeInterval(start * 60), Self.noon.addingTimeInterval(end * 60))
        return try decode(LiveProgram.self, """
        {"Id":"\(id)","Name":"\(id)","ChannelId":"c","StartDate":"\(JellyfinClient.moment(first))","EndDate":"\(JellyfinClient.moment(last))"}
        """)
    }

    private func check(_ programs: [LiveProgram], _ expected: [(String?, Double, Double)], line: UInt = #line) {
        let cells = Guide.cells(programs, from: Self.noon, span: 7200)
        XCTAssertEqual(cells.map { $0.program?.id }, expected.map(\.0), line: line)
        for (cell, wanted) in zip(cells, expected) {
            XCTAssertEqual(cell.start, wanted.1, accuracy: 0.001, line: line)
            XCTAssertEqual(cell.width, wanted.2, accuracy: 0.001, line: line)
        }
    }

    func testGuideCells() throws {
        check([try program("a", -40, 30), try program("b", 30, 90), try program("c", 90, 300)], [("a", 0, 0.25), ("b", 0.25, 0.5), ("c", 0.75, 0.25)])
        check([try program("a", 30, 60)], [(nil, 0, 0.25), ("a", 0.25, 0.25), (nil, 0.5, 0.5)])
        check([], [(nil, 0, 1)])
        // Überschneidungen und Vergangenes
        let messy = [
            try program("b", 45, 120), try program("a", 0, 60), try program("alt", -90, 0), try program("leer", 20, 20), try program("innen", 10, 50),
        ]
        check(messy, [("a", 0, 0.5), ("b", 0.5, 0.5)])
    }

    func testNowAndNext() throws {
        let programs = [try program("c", 60, 120), try program("a", -30, 10), try program("b", 10, 60)]
        XCTAssertEqual(Guide.current(programs, at: Self.noon)?.id, "a")
        // Genau zum Wechsel läuft schon die neue Sendung.
        XCTAssertEqual(Guide.current(programs, at: Self.noon.addingTimeInterval(600))?.id, "b")
        XCTAssertNil(Guide.current(programs, at: Self.noon.addingTimeInterval(18000)))
        XCTAssertEqual(Guide.upcoming(programs, after: Self.noon, count: 5).map(\.id), ["b", "c"])
        let merged = Guide.merged([try program("a", 0, 30), try program("b", 30, 60)], [try program("b", 40, 60), try program("c", 60, 90)])
        XCTAssertEqual(merged.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(merged[1].start, Self.noon.addingTimeInterval(2400))
        XCTAssertEqual(merged[1].channelId, "c")
    }

    func testGuideTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 3600))
        func time(_ text: String) throws -> Date { try XCTUnwrap(LiveProgram.date(text)) }
        XCTAssertEqual(Guide.halfHour(try time("2026-12-28T18:59:59Z")), try time("2026-12-28T18:30:00Z"))
        XCTAssertEqual(Guide.evening(try time("2026-12-28T07:00:00Z"), calendar: calendar), try time("2026-12-28T19:15:00Z"))
        XCTAssertEqual(Guide.evening(try time("2026-12-28T20:00:00Z"), calendar: calendar), try time("2026-12-28T19:15:00Z"))
        XCTAssertEqual(Guide.evening(try time("2026-12-28T22:00:00Z"), calendar: calendar), try time("2026-12-29T19:15:00Z"))
    }

    /// Punkt 23 aus dem Fehlerbericht: Auch in der Nacht, in der die Uhr umgestellt wird, zählt die Uhrzeit und nicht die Zahl der Stunden.
    func testClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        for (year, month, day) in [(2026, 3, 28), (2026, 10, 24), (2026, 2, 1)] {
            let evening = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 23)))
            func parts(_ date: Date) -> DateComponents { calendar.dateComponents([.month, .day, .hour, .minute], from: date) }
            XCTAssertEqual(parts(Guide.evening(evening, calendar: calendar)), DateComponents(month: month, day: day + 1, hour: 20, minute: 15))
            XCTAssertEqual(parts(Guide.dayEnd(calendar.startOfDay(for: evening), calendar: calendar)), DateComponents(month: month, day: day + 1, hour: 5, minute: 0))
        }
    }

    func testChannelSearch() throws {
        let channel = try decode(JellyfinItem.self, #"{"Id":"1","Name":"Küste TV","ChannelNumber":"12","UserData":{"IsFavorite":true}}"#)
        XCTAssertEqual(channel.userData?.isFavorite, true)
        let running = try program("Krimi am Abend", 0, 30)
        XCTAssertEqual(
            ["", "kuste", "12", "1", "KRIMI", "sport"].map { Guide.matches(channel, current: running, term: $0) }, [true, true, true, false, true, false]
        )
    }

    // MARK: - Qualität

    func testQualityDecidesWhoConverts() throws {
        let large = #""Protocol":"File","Bitrate":25000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":2160}]"#
        let small = #""Protocol":"File","Bitrate":4000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":720}]"#
        XCTAssertEqual(ways(try plan(large)), [.server, .transcode])
        XCTAssertEqual(ways(try plan(large, StreamOptions(quality: .fullHD))), [.transcode, .server])
        // Was schon klein genug ist, bleibt das Original.
        XCTAssertEqual(ways(try plan(small, StreamOptions(quality: .hd))), [.server, .transcode])
        let missing = try plan(#""Protocol":"File""#, StreamOptions(quality: .sd))
        XCTAssertTrue(missing.lacksTranscode)
        XCTAssertEqual(ways(missing), [.server])
    }

    func testQualityKnowsWhatFits() throws {
        func fits(_ fields: String, height: Int = 1080) throws -> Bool {
            StreamQuality.fullHD.fits(try decode(JellyfinMediaSource.self, #"{\#(fields)"MediaStreams":[{"Type":"Video","Height":\#(height)}]}"#))
        }
        XCTAssertTrue(try fits(#""Size":3600000000,"RunTimeTicks":36000000000,"#))
        XCTAssertFalse(try fits(#""Size":9000000000,"RunTimeTicks":36000000000,"#))
        XCTAssertTrue(try fits(#""Bitrate":8000000,"#, height: 1088))
        XCTAssertFalse(try fits(#""Bitrate":8000000,"#, height: 2160))
        XCTAssertFalse(try fits(""))
    }

    func testProfileAsksForTheWantedQuality() throws {
        func profile(_ options: StreamOptions) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JellyfinJSON.encoder().encode(DeviceProfile(options))) as? [String: Any])
        }
        let small = try profile(StreamOptions(quality: .hd)), forced = try profile(StreamOptions(forcesTranscode: true))
        XCTAssertEqual(small["MaxStreamingBitrate"] as? Int, 5_000_000)
        let limit = try XCTUnwrap((small["CodecProfiles"] as? [[String: Any]])?.first)
        XCTAssertEqual((limit["Conditions"] as? [[String: Any]])?.first?["Value"] as? String, "720")
        XCTAssertEqual((forced["TranscodingProfiles"] as? [[String: Any]])?.first?["Container"] as? String, "ts")
        XCTAssertEqual((forced["CodecProfiles"] as? [Any])?.count, 0)
    }

    func testQualityTellsWhatArrives() throws {
        let uhd = try decode(JellyfinMediaSource.self, #"{"MediaStreams":[{"Type":"Video","Width":3840,"Height":1606}]}"#)
        func size(_ quality: StreamQuality) -> [Int] { quality.size(of: uhd).map { [$0.width, $0.height] } ?? [] }
        XCTAssertEqual([size(.original), size(.uhd), size(.fullHD), size(.hd)], [[3840, 1606], [3840, 1606], [2582, 1080], [1720, 720]])
        XCTAssertNil(StreamQuality.hd.size(of: nil))

        let large = #""Protocol":"File","Bitrate":60000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":2160}]"#
        let smaller = try plan(large, StreamOptions(quality: .uhd))
        XCTAssertEqual(ways(smaller), [.transcode, .server])
        XCTAssertEqual(smaller.qualityNote(.uhd, method: .transcode, isAsked: true), "Dein Server verkleinert jetzt auf 4K · 25 Mbit/s.")
        XCTAssertNil(smaller.qualityNote(.uhd, method: .transcode, isAsked: false))
        XCTAssertEqual(smaller.qualityNote(.uhd, method: .server, isAsked: false), "Der Server konnte gerade nicht verkleinern. Es läuft das Original.")
        XCTAssertEqual(try plan(large).qualityNote(.original, method: .server, isAsked: true), "Es läuft das Original.")
    }

    func testQualityNames() {
        XCTAssertEqual(StreamQuality.uhdHigh.description, "4K · 40 Mbit/s · höchstens 18 GB pro Stunde")
        XCTAssertEqual(StreamQuality.original.description, "Original (Direct Play)")
        XCTAssertEqual(StreamQuality.fullHD.description, "1080p · 10 Mbit/s · höchstens 4,5 GB pro Stunde")
        XCTAssertEqual(StreamQuality.fullHDHigh.description, "1080p · 20 Mbit/s · höchstens 9 GB pro Stunde")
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
