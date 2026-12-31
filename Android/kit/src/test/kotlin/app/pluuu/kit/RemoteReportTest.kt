package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Was die Fernbedienung über den Film auf dem anderen Gerät zeigt. Dieselben Prüfungen gibt es in C# und Swift. */
class RemoteReportTest {
    private val streams = """[{"Type":"Video","Codec":"hevc","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10"},
        {"Type":"Audio","Index":1,"Codec":"truehd","Channels":8,"Language":"deu","IsDefault":true},{"Type":"Audio","Index":2,"Codec":"ac3","Channels":6,"Language":"eng"},
        {"Type":"Subtitle","Index":3,"Language":"deu"}]"""

    private fun device(client: String = "Pluuu Player", version: String = "0.15.2", item: String = """{"Id":"m1","Type":"Movie"}""", state: String = """{"MediaSourceId":"q1","AudioStreamIndex":2,"PlayMethod":"DirectPlay"}""", commands: String = """["SetAudioStreamIndex","SetSubtitleStreamIndex"]""") =
        JellyfinJson.decodeFromString<RemoteDevice>("""{"Id":"s1","DeviceId":"tv","DeviceName":"Wohnzimmer","Client":"$client","ApplicationVersion":"$version","SupportedCommands":$commands,"NowPlayingItem":$item,"PlayState":$state}""")

    private fun title(sources: String) = JellyfinJson.decodeFromString<JellyfinItem>("""{"Id":"m1","Type":"Movie","MediaSources":$sources}""")
    private fun language(code: String?) = mapOf("deu" to "Deutsch", "eng" to "Englisch")[code]
    private fun state(device: RemoteDevice, details: JellyfinItem? = null, report: RemoteReport? = null) = RemoteState(device, details, report, ::language)

    private val report = RemoteReport(
        "tv", "m1", listOf("4K", "Dolby Vision"), "3840 × 2160", "TrueHD Atmos 7.1 → PCM 7.1", "Blu-ray Remux · MKV", "Original, direkt",
        listOf(RemoteChoice("0", "Deutsch", true), RemoteChoice("1", "Englisch")), listOf(RemoteChoice("-1", "Aus", true)), listOf(RemoteReport.Part(0.0, "Vorspann"), RemoteReport.Part(95.5, "Das Signal")), "FullHdHigh", "Surround51",
        listOf(RemoteChoice("Off", "Aus"), RemoteChoice("Sharp", "Scharf", true)), "720 wird hochgerechnet",
    )

    @Test
    fun theReportSurvivesTheTrip() {
        assertEquals(report, RemoteReport.read(report.text))
        // So kommt sie von einer neueren Fassung an, die mehr erzählt.
        assertEquals("m2", RemoteReport.read("""{"device":"tv","item":"m2","wetter":"schön"}""")?.item)
        assertNull(RemoteReport.read("Hallo"))
        assertNull(RemoteReport.read("""{"item":"m2"}"""))
    }

    @Test
    fun ordersSurviveTheTrip() {
        for (order in listOf(PluuuOrder.Layout(AudioLayout.Atmos), PluuuOrder.Quality(StreamQuality.FullHdHigh), PluuuOrder.Audio("s3"), PluuuOrder.Subtitles("-1"), PluuuOrder.Report("a=b"), PluuuOrder.Upscaling("sharp"))) assertEquals(order, PluuuOrder.read(order.text))
        assertEquals("qualitaet=FullHdHigh", PluuuOrder.Quality(StreamQuality.FullHdHigh).text)
        for (text in listOf("ton=Quadro", "qualitaet=8K", "tonspur=", "Hallo", "")) assertNull(text, PluuuOrder.read(text))
    }

    @Test
    fun versionsCompareAsNumbers() {
        assertTrue(isAtLeast("0.15.10", "0.15.9"))
        assertTrue(isAtLeast("0.16", "0.15.2"))
        assertTrue(isAtLeast("0.15.2", "0.15.2"))
        assertFalse(isAtLeast("0.10.0", "0.15.2"))
        assertFalse(isAtLeast(null, "0.15.2"))
        assertTrue(device().reports)
        assertFalse(device(version = "0.15.1").reports)
        assertFalse(device(client = "Jellyfin Web", version = "10.11").reports)
    }

    @Test
    fun theDeviceKnowsBest() {
        val state = state(device(), title("""[{"Id":"q1","Container":"mkv","MediaStreams":$streams}]"""), report)
        assertEquals(listOf("4K", "Dolby Vision"), state.labels)
        assertEquals("TrueHD Atmos 7.1 → PCM 7.1", state.sound)
        assertEquals("Blu-ray Remux · MKV", state.file)
        assertEquals(listOf("Deutsch", "Englisch"), state.audio.map { it.name })
        assertEquals(StreamQuality.FullHdHigh, state.quality)
        assertEquals(AudioLayout.Surround51, state.layout)
        assertNull(listOfNotNull(state.audioNote, state.subtitleNote, state.layoutNote, state.qualityNote).firstOrNull())
        assertEquals(listOf("Vorspann", "Das Signal"), state.chapters(emptyList(), 7200.0).map { it.title })
        assertEquals(listOf("Vom Server"), state.chapters(listOf(Chapter(0.0, "Vom Server")), 7200.0).map { it.title })
    }

    @Test
    fun upscalingComesFromTheDevice() {
        assertEquals("hochskalieren=Sharp", PluuuOrder.Upscaling("Sharp").text)
        val able = state(device(version = "0.20.0"), report = report)
        assertNull(able.upscalingNote)
        assertEquals("Scharf", able.upscaling.single { it.isOn }.name)
        assertEquals("Das Gerät hat noch nicht geantwortet.", state(device(version = "0.20.0")).upscalingNote)
        assertEquals("Dieses Gerät kann nicht hochskalieren.", state(device(version = "0.20.0"), report = report.copy(upscaling = emptyList())).upscalingNote)
        assertEquals("Braucht dort Pluuu Player 0.20.0, es läuft 0.19.0.", state(device(version = "0.19.0"), report = report.copy(upscaling = emptyList())).upscalingNote)
    }

    @Test
    fun aReportAboutSomethingElseDoesNotCount() {
        assertNull(state(device(item = """{"Id":"m2","Type":"Movie"}"""), report = report).report)
        assertNull(state(device(), report = report.copy(device = "handy")).report)
    }

    @Test
    fun withoutAReportTheServerHelps() {
        val state = state(device(version = "0.13.0"), title("""[{"Id":"q0","MediaStreams":[]},{"Id":"q1","Name":"Film.2160p.Remux","Container":"mkv,webm","MediaStreams":$streams}]"""))
        assertEquals("q1", state.source?.id)
        assertEquals("4K · Dolby Vision · HEVC", state.picture)
        assertEquals("Original", state.way)
        assertEquals(listOf("Deutsch · Dolby TrueHD · 7.1 · Lossless" to false, "Englisch · Dolby Digital · 5.1" to true), state.audio.map { it.name to it.isOn })
        assertEquals("Englisch · Dolby Digital · 5.1", state.sound)
        assertEquals(listOf("Aus" to true, "Deutsch" to false), state.subtitles.map { it.name to it.isOn })
        assertNull(state.audioNote)
        assertEquals("Braucht dort Pluuu Player 0.15.2, es läuft 0.13.0.", state.qualityNote)
        assertEquals("Braucht dort Pluuu Player 0.15.0, es läuft 0.13.0.", state.layoutNote)
    }

    @Test
    fun theSessionKnowsTheTracksOfOnlineSources() {
        // Am Titel selbst nennt der Server die Quelle ohne Spuren oder gar nicht.
        for (sources in listOf("""[{"Id":"q1","Name":"Online"}]""", "[]")) {
            val state = state(device(item = """{"Id":"m1","Type":"Movie","MediaStreams":$streams}"""), title(sources))
            assertEquals(sources, 2, state.audio.size)
            assertEquals(sources, "4K · Dolby Vision · HEVC", state.picture)
        }
    }

    @Test
    fun whatIsMissingSaysWhy() {
        val other = state(device(client = "Jellyfin Web", version = "10.11.1", commands = "[]"), title("""[{"Id":"q1","MediaStreams":$streams}]"""))
        assertEquals("Dieses Gerät lässt sich nicht umstellen.", other.audioNote)
        assertEquals("Geht nur, wenn dort Pluuu Player läuft.", other.layoutNote)
        assertEquals("Geht nur, wenn dort Pluuu Player läuft.", other.qualityNote)
        val unknown = state(device())
        assertEquals("Zu diesem Titel sind keine Tonspuren bekannt.", unknown.audioNote)
        assertEquals("Dieser Titel hat keine Untertitel.", unknown.subtitleNote)
        // Zum Springen gibt es immer etwas.
        assertEquals("Abschnitt 1", unknown.chapters(emptyList(), 7200.0).first().title)
    }

    @Test
    fun convertedFilmsSayWhatChanged() {
        val device = JellyfinJson.decodeFromString<RemoteDevice>("""{"Id":"s1","Client":"Pluuu Player","NowPlayingItem":{"Id":"m1"},"PlayState":{"PlayMethod":"Transcode"},"TranscodingInfo":{"VideoCodec":"h264","IsVideoDirect":false,"AudioCodec":"aac","IsAudioDirect":true}}""")
        val state = state(device)
        assertEquals("Vom Server umgewandelt: H264", state.way)
        assertEquals(listOf("Umgewandelt: H264"), state.labels)
    }
}
