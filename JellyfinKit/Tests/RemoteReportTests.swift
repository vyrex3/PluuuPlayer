import Foundation
@testable import JellyfinKit
import XCTest

/// Was die Fernbedienung über den Film auf dem anderen Gerät zeigt. Dieselben Prüfungen gibt es in Kotlin und C#.
final class RemoteReportTests: XCTestCase {
    private let streams = """
    [{"Type":"Video","Codec":"hevc","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10"},
    {"Type":"Audio","Index":1,"Codec":"truehd","Channels":8,"Language":"deu","IsDefault":true},{"Type":"Audio","Index":2,"Codec":"ac3","Channels":6,"Language":"eng"},
    {"Type":"Subtitle","Index":3,"Language":"deu"}]
    """

    private func read<Value: Decodable>(_ json: String) throws -> Value { try JellyfinJSON.decoder().decode(Value.self, from: Data(json.utf8)) }

    private func device(client: String = "Pluuu Player", version: String = "0.15.2", item: String = #"{"Id":"m1","Type":"Movie"}"#, commands: String = #"["SetAudioStreamIndex","SetSubtitleStreamIndex"]"#) throws -> RemoteDevice {
        try read("""
        {"Id":"s1","DeviceId":"tv","DeviceName":"Wohnzimmer","Client":"\(client)","ApplicationVersion":"\(version)","SupportedCommands":\(commands),"NowPlayingItem":\(item),
        "PlayState":{"MediaSourceId":"q1","AudioStreamIndex":2,"PlayMethod":"DirectPlay"}}
        """)
    }

    private func title(_ sources: String) throws -> JellyfinItem { try read(#"{"Id":"m1","Type":"Movie","MediaSources":\#(sources)}"#) }
    private func state(_ device: RemoteDevice, _ details: JellyfinItem? = nil, _ report: RemoteReport? = nil) -> RemoteState {
        RemoteState(device: device, details: details, report: report) { ["deu": "Deutsch", "eng": "Englisch"][$0 ?? ""] }
    }

    private var report: RemoteReport {
        var report = RemoteReport(device: "tv", item: "m1")
        (report.labels, report.picture, report.sound) = (["4K", "Dolby Vision"], "3840 × 2160", "TrueHD Atmos 7.1 → PCM 7.1")
        (report.file, report.way) = ("Blu-ray Remux · MKV", "Original, direkt")
        report.audio = [RemoteChoice("0", "Deutsch", isOn: true), RemoteChoice("1", "Englisch")]
        report.subtitles = [RemoteChoice("-1", "Aus", isOn: true)]
        report.chapters = [.init(start: 0, title: "Vorspann"), .init(start: 95.5, title: "Das Signal")]
        (report.quality, report.layout) = ("FullHdHigh", "Surround51")
        return report
    }

    func testTheReportSurvivesTheTrip() {
        XCTAssertEqual(RemoteReport.read(report.text), report)
        // So kommt sie von einer anderen Fassung an, die mehr oder weniger erzählt.
        XCTAssertEqual(RemoteReport.read(#"{"device":"tv","item":"m2","wetter":"schön","audio":[{"id":"0","name":"Deutsch"}]}"#)?.audio, [RemoteChoice("0", "Deutsch")])
        XCTAssertNil(RemoteReport.read("Hallo"))
        XCTAssertNil(RemoteReport.read(#"{"item":"m2"}"#))
    }

    func testOrdersSurviveTheTrip() {
        for order in [PluuuOrder.layout(.atmos), .quality(.fullHDHigh), .audio("s3"), .subtitles("-1"), .report("a=b")] { XCTAssertEqual(PluuuOrder.read(order.text), order) }
        XCTAssertEqual(PluuuOrder.quality(.fullHDHigh).text, "qualitaet=FullHdHigh")
        XCTAssertEqual(PluuuOrder.layout(.surround51).text, "ton=Surround51")
        for text in ["ton=Quadro", "qualitaet=8K", "tonspur=", "Hallo", ""] { XCTAssertNil(PluuuOrder.read(text), text) }
    }

    func testVersionsCompareAsNumbers() throws {
        XCTAssertTrue(RemoteDevice.isAtLeast("0.15.10", "0.15.9"))
        XCTAssertTrue(RemoteDevice.isAtLeast("0.16", "0.15.2"))
        XCTAssertTrue(RemoteDevice.isAtLeast("0.15.2", "0.15.2"))
        XCTAssertFalse(RemoteDevice.isAtLeast("0.10.0", "0.15.2"))
        XCTAssertFalse(RemoteDevice.isAtLeast(nil, "0.15.2"))
        XCTAssertTrue(try device().reports)
        XCTAssertFalse(try device(version: "0.15.1").reports)
        XCTAssertFalse(try device(client: "Jellyfin Web", version: "10.11").reports)
    }

    func testTheDeviceKnowsBest() throws {
        let state = state(try device(), try title(#"[{"Id":"q1","Container":"mkv","MediaStreams":\#(streams)}]"#), report)
        XCTAssertEqual(state.labels, ["4K", "Dolby Vision"])
        XCTAssertEqual(state.sound, "TrueHD Atmos 7.1 → PCM 7.1")
        XCTAssertEqual(state.file, "Blu-ray Remux · MKV")
        XCTAssertEqual(state.audio.map(\.name), ["Deutsch", "Englisch"])
        XCTAssertEqual(state.quality, .fullHDHigh)
        XCTAssertEqual(state.layout, .surround51)
        XCTAssertEqual([state.audioNote, state.subtitleNote, state.layoutNote, state.qualityNote].compactMap { $0 }, [])
        XCTAssertEqual(state.chapters([], duration: 7200).map(\.title), ["Vorspann", "Das Signal"])
        XCTAssertEqual(state.chapters([Chapter(start: 0, title: "Vom Server")], duration: 7200).map(\.title), ["Vom Server"])
    }

    func testOnlyTitlesWithoutAClearGenreNeedAQuestion() throws {
        for (text, couldBe) in [
            (#"{"Id":"1","Type":"Series"}"#, true), (#"{"Id":"1","Type":"Series","Genres":["Animation","Komödie"]}"#, true), (#"{"Id":"1","Type":"Movie","Genres":["Zeichentrick"]}"#, true),
            (#"{"Id":"1","Type":"Series","Genres":["Krimi"]}"#, false), (#"{"Id":"1","Type":"Episode"}"#, false),
        ] {
            let item: JellyfinItem = try read(text)
            XCTAssertEqual(item.couldBeAnime, couldBe, text)
            XCTAssertFalse(item.isAnime)
            XCTAssertTrue(item.asAnime().isAnime)
        }
    }

    func testUpscalingComesFromTheDevice() throws {
        XCTAssertEqual(PluuuOrder.upscaling("Sharp").text, "hochskalieren=Sharp")
        XCTAssertEqual(PluuuOrder.read("hochskalieren=sharp"), .upscaling("sharp"))
        var told = report
        XCTAssertEqual(state(try device(version: "0.20.0"), nil, told).upscalingNote, "Dieses Gerät kann nicht hochskalieren.")
        XCTAssertEqual(state(try device(version: "0.19.0"), nil, told).upscalingNote, "Braucht dort Pluuu Player 0.20.0, es läuft 0.19.0.")
        XCTAssertEqual(state(try device(version: "0.20.0")).upscalingNote, "Das Gerät hat noch nicht geantwortet.")
        told.upscaling = [RemoteChoice("Off", "Aus"), RemoteChoice("Sharp", "Scharf", isOn: true)]
        told.upscalingStatus = "720 wird hochgerechnet"
        XCTAssertEqual(RemoteReport.read(told.text), told)
        let able = state(try device(version: "0.20.0"), nil, told)
        XCTAssertNil(able.upscalingNote)
        XCTAssertEqual(able.upscaling.first { $0.isOn }?.name, "Scharf")
    }

    func testAReportAboutSomethingElseDoesNotCount() throws {
        XCTAssertNil(state(try device(item: #"{"Id":"m2","Type":"Movie"}"#), nil, report).report)
        var other = report
        other.device = "handy"
        XCTAssertNil(state(try device(), nil, other).report)
    }

    func testWithoutAReportTheServerHelps() throws {
        let state = state(try device(version: "0.13.0"), try title(#"[{"Id":"q0","MediaStreams":[]},{"Id":"q1","Name":"Film.2160p.Remux","Container":"mkv,webm","MediaStreams":\#(streams)}]"#))
        XCTAssertEqual(state.source?.id, "q1")
        XCTAssertEqual(state.picture, "4K · Dolby Vision · HEVC")
        XCTAssertEqual(state.way, "Original")
        XCTAssertEqual(state.audio, [RemoteChoice("1", "Deutsch · Dolby TrueHD · 7.1 · Lossless"), RemoteChoice("2", "Englisch · Dolby Digital · 5.1", isOn: true)])
        XCTAssertEqual(state.sound, "Englisch · Dolby Digital · 5.1")
        XCTAssertEqual(state.subtitles, [RemoteChoice("-1", "Aus", isOn: true), RemoteChoice("3", "Deutsch")])
        XCTAssertNil(state.audioNote)
        XCTAssertEqual(state.qualityNote, "Braucht dort Pluuu Player 0.15.2, es läuft 0.13.0.")
        XCTAssertEqual(state.layoutNote, "Braucht dort Pluuu Player 0.15.0, es läuft 0.13.0.")
    }

    func testTheSessionKnowsTheTracksOfOnlineSources() throws {
        // Am Titel selbst nennt der Server die Quelle ohne Spuren oder gar nicht.
        for sources in [#"[{"Id":"q1","Name":"Online"}]"#, "[]"] {
            let state = state(try device(item: #"{"Id":"m1","Type":"Movie","MediaStreams":\#(streams)}"#), try title(sources))
            XCTAssertEqual(state.audio.count, 2, sources)
            XCTAssertEqual(state.picture, "4K · Dolby Vision · HEVC", sources)
        }
    }

    func testWhatIsMissingSaysWhy() throws {
        let other = state(try device(client: "Jellyfin Web", version: "10.11.1", commands: "[]"), try title(#"[{"Id":"q1","MediaStreams":\#(streams)}]"#))
        XCTAssertEqual(other.audioNote, "Dieses Gerät lässt sich nicht umstellen.")
        XCTAssertEqual(other.layoutNote, "Geht nur, wenn dort Pluuu Player läuft.")
        XCTAssertEqual(other.qualityNote, "Geht nur, wenn dort Pluuu Player läuft.")
        let unknown = state(try device())
        XCTAssertEqual(unknown.audioNote, "Zu diesem Titel sind keine Tonspuren bekannt.")
        XCTAssertEqual(unknown.subtitleNote, "Dieser Titel hat keine Untertitel.")
        // Zum Springen gibt es immer etwas.
        XCTAssertEqual(unknown.chapters([], duration: 7200).first?.title, "Abschnitt 1")
    }

    func testConvertedFilmsSayWhatChanged() throws {
        let device: RemoteDevice = try read("""
        {"Id":"s1","Client":"Pluuu Player","NowPlayingItem":{"Id":"m1"},"PlayState":{"PlayMethod":"Transcode"},"TranscodingInfo":{"VideoCodec":"h264","IsVideoDirect":false,"AudioCodec":"aac","IsAudioDirect":true}}
        """)
        XCTAssertEqual(state(device).way, "Vom Server umgewandelt: H264")
        XCTAssertEqual(state(device).labels, ["Umgewandelt: H264"])
    }
}
