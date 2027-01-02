package app.pluuu.kit

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Merkt sich Anfragen und antwortet der Reihe nach, ohne ins Netz zu gehen. */
internal class Recorder(vararg answers: Pair<Int, String>) {
    val requests = mutableListOf<String>()
    val bodies = mutableListOf<String>()
    val http: OkHttpClient = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val (status, text) = answers[requests.size.coerceAtMost(answers.size - 1)]
        synchronized(this) {
            requests += "${request.method} ${request.url.host}${request.url.encodedPath}" + request.url.encodedQuery?.let { "?$it" }.orEmpty()
            bodies += request.body?.let { body -> Buffer().also(body::writeTo).readUtf8() }.orEmpty()
        }
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("").body(text.toResponseBody("application/json".toMediaType())).build()
    }.build()
}

/** Sender, Programmübersicht und Qualitätsstufen. Dieselben Prüfungen gibt es für iPhone und Windows. */
class LiveTvTest {
    private val noon = Instant.parse("2026-12-28T12:00:00Z")
    private fun client(recorder: Recorder) = JellyfinClient("https://media.example", ClientInfo("Pluuu Player", "TV", "abc", "0.9.0"), Credentials("u1", "test", "token"), recorder.http)
    private fun program(id: String, start: Long, end: Long) = LiveProgram(id, id, startDate = noon.plusSeconds(start * 60).toString(), endDate = noon.plusSeconds(end * 60).toString(), channelId = "c")
    private fun cells(vararg programs: LiveProgram) = Guide.cells(programs.toList(), noon, Duration.ofHours(2)).map { Triple(it.program?.id, it.start, it.width) }

    // Sender

    @Test
    fun channelsComeInPagesAndWithoutPrograms() = runBlocking {
        val recorder = Recorder(200 to """{"Items":[{"Id":"1","Name":"A","Type":"TvChannel","ChannelNumber":"7","UserData":{"IsFavorite":true}}],"TotalRecordCount":900}""")
        val page = client(recorder).channels(200)
        assertEquals(Triple(900, "7", true), Triple(page.totalRecordCount, page.items[0].channelNumber, page.items[0].userData?.isFavorite))
        assertEquals("GET media.example/LiveTv/Channels?userId=u1&addCurrentProgram=false&enableImageTypes=Primary&imageTypeLimit=1&startIndex=200&limit=200", recorder.requests[0])
    }

    @Test
    fun programsOfManyChannelsInOneRequest() = runBlocking {
        val recorder = Recorder(200 to """{"Items":[{"Id":"p","Name":"X","ChannelId":"b","StartDate":"2026-12-28T12:00:00.0000000Z","EndDate":"2026-12-28T13:00:00.0000000Z"}]}""")
        val programs = client(recorder).programs(listOf("a", "b"), noon, noon.plusSeconds(10_800))
        assertEquals("b", programs[0].channelId)
        assertEquals(noon, programs[0].start)
        assertTrue("channelIds=a%2Cb&minEndDate=2026-12-28T12%3A00%3A00Z&maxStartDate=2026-12-28T15%3A00%3A00Z" in recorder.requests[0])
    }

    @Test
    fun channelIsReleased() = runBlocking {
        val recorder = Recorder(204 to "")
        client(recorder).closeLiveStream("abc_1")
        assertEquals("POST media.example/LiveStreams/Close?liveStreamId=abc_1", recorder.requests[0])
    }

    @Test
    fun missingPermissionIsExplained() = runBlocking {
        try {
            client(Recorder(403 to "")).channels(0)
            fail()
        } catch (error: JellyfinException) {
            assertEquals(403, error.status)
            assertTrue("freischalten" in error.message.orEmpty())
        }
    }

    // Programmübersicht

    @Test
    fun cellsAreClippedToTheWindow() = assertEquals(
        listOf(Triple("a", 0.0, 0.25), Triple("b", 0.25, 0.5), Triple("c", 0.75, 0.25)), cells(program("a", -40, 30), program("b", 30, 90), program("c", 90, 300)),
    )

    @Test
    fun gapsAreShown() = assertEquals(listOf(Triple(null, 0.0, 0.25), Triple("a", 0.25, 0.25), Triple(null, 0.5, 0.5)), cells(program("a", 30, 60)))

    @Test
    fun overlapsAndOldProgramsAreSkipped() = assertEquals(
        listOf(Triple("a", 0.0, 0.5), Triple("b", 0.5, 0.5)), cells(program("b", 45, 120), program("a", 0, 60), program("alt", -90, 0), program("leer", 20, 20), program("innen", 10, 50)),
    )

    @Test
    fun channelWithoutProgramIsOneEmptyCell() = assertEquals(listOf(Triple(null, 0.0, 1.0)), cells())

    @Test
    fun nowAndNext() {
        val programs = listOf(program("c", 60, 120), program("a", -30, 10), program("b", 10, 60))
        assertEquals("a", Guide.current(programs, noon)?.id)
        // Genau zum Wechsel läuft schon die neue Sendung.
        assertEquals("b", Guide.current(programs, noon.plusSeconds(600))?.id)
        assertNull(Guide.current(programs, noon.plusSeconds(18_000)))
        assertEquals(listOf("b", "c"), Guide.upcoming(programs, noon, 5).map { it.id })
    }

    @Test
    fun freshProgramsReplaceOldOnes() {
        val merged = Guide.merged(listOf(program("a", 0, 30), program("b", 30, 60)), listOf(program("b", 40, 60), program("c", 60, 90)))
        assertEquals(listOf("a", "b", "c"), merged.map { it.id })
        assertEquals(noon.plusSeconds(2400), merged[1].start)
    }

    @Test
    fun windowTimes() {
        val zone = ZoneId.of("Europe/Berlin")
        assertEquals(Instant.parse("2026-12-28T18:30:00Z"), Guide.halfHour(Instant.parse("2026-12-28T18:59:59Z")))
        assertEquals(Instant.parse("2026-12-28T19:15:00Z"), Guide.evening(Instant.parse("2026-12-28T07:00:00Z"), zone))
        assertEquals(Instant.parse("2026-12-28T19:15:00Z"), Guide.evening(Instant.parse("2026-12-28T20:00:00Z"), zone))
        assertEquals(Instant.parse("2026-12-29T19:15:00Z"), Guide.evening(Instant.parse("2026-12-28T22:00:00Z"), zone))
    }

    @Test
    fun channelSearch() {
        val channel = JellyfinItem(id = "1", name = "Küste TV", channelNumber = "12")
        val results = listOf("", "kuste", "12", "1", "KRIMI", "sport").map { Guide.matches(channel, program("Krimi am Abend", 0, 30), it) }
        assertEquals(listOf(true, true, true, false, true, false), results)
    }

    // Abspielen

    private fun plan(source: String, options: StreamOptions = StreamOptions()) =
        client(Recorder(200 to "{}")).plan("c", JellyfinJson.decodeFromString<PlaybackInfoResponse>("""{"PlaySessionId":"s","MediaSources":[{"Id":"c",$source}]}"""), options = options)

    private fun ways(plan: PlaybackPlan) = plan.ordered(plan.candidates.associateWith { RangeSupport.Supported }).map { it.method }

    @Test
    fun playlistFallsBackToTranscodeBeforeServer() = assertEquals(
        listOf(StreamMethod.Remote, StreamMethod.Transcode, StreamMethod.Server),
        ways(plan(""""Protocol":"Http","Path":"https://tv.example/1.m3u8","LiveStreamId":"l","TranscodingUrl":"/videos/c/live.m3u8"""")),
    )

    @Test
    fun sharedStreamIsNeverOpenedUnderItsInnerAddress() = assertEquals(
        listOf(StreamMethod.Server), ways(plan(""""Protocol":"Http","Path":"http://10.0.0.5:8096/LiveTv/LiveStreamFiles/9f/stream.ts","LiveStreamId":"l"""")),
    )

    // Qualität

    private val large = """"Protocol":"File","Bitrate":25000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":2160},{"Type":"Audio","Codec":"dts"}]"""
    private val small = """"Protocol":"File","Bitrate":4000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":720}]"""

    @Test
    fun qualityDecidesWhoConverts() {
        val (server, transcode) = StreamMethod.Server to StreamMethod.Transcode
        assertEquals(listOf(server, transcode), ways(plan(large)))
        assertEquals(listOf(transcode, server), ways(plan(large, StreamOptions(StreamQuality.FullHd))))
        // Was schon klein genug ist, bleibt das Original.
        assertEquals(listOf(server, transcode), ways(plan(small, StreamOptions(StreamQuality.Hd))))
        assertEquals(transcode, ways(plan(large, StreamOptions(serverConvertsDts = true)))[0])
        assertEquals(server, ways(plan(small, StreamOptions(serverConvertsDts = true)))[0])
    }

    @Test
    fun missingConversionIsNoticed() {
        val plan = plan(""""Protocol":"File"""", StreamOptions(StreamQuality.Sd))
        assertTrue(plan.lacksTranscode)
        assertEquals(listOf(StreamMethod.Server), ways(plan))
    }

    @Test
    fun qualityKnowsWhatFits() {
        fun fits(bitrate: Int?, size: Long?, ticks: Long?, height: Int) =
            StreamQuality.FullHd.fits(JellyfinMediaSource(bitrate = bitrate, size = size, runTimeTicks = ticks, mediaStreams = listOf(JellyfinStream(type = "Video", height = height))))
        assertTrue(fits(null, 3_600_000_000, 36_000_000_000, 1080))
        assertFalse(fits(null, 9_000_000_000, 36_000_000_000, 1080))
        assertTrue(fits(8_000_000, null, null, 1088))
        assertFalse(fits(8_000_000, null, null, 2160))
        assertFalse(fits(null, null, null, 1080))
    }

    @Test
    fun requestAsksForTheWantedQuality() = runBlocking {
        val recorder = Recorder(200 to """{"MediaSources":[{"Id":"c"}]}""")
        val profile = DeviceProfile(listOf("h264", "hevc"), DeviceProfile.ALL_AUDIO)
        client(recorder).playbackPlan("1", profile)
        client(recorder).playbackPlan("1", profile, options = StreamOptions(StreamQuality.Hd, serverConvertsDts = true))
        client(recorder).playbackPlan("1", profile, options = StreamOptions(forcesTranscode = true))
        val (original, small, forced) = recorder.bodies.map { Json.parseToJsonElement(it).jsonObject }
        fun JsonObject.device() = getValue("DeviceProfile").jsonObject
        fun JsonObject.first(name: String) = getValue(name).jsonArray[0].jsonObject
        assertTrue(original.getValue("EnableDirectPlay").jsonPrimitive.boolean)
        assertEquals(0, original.device().getValue("CodecProfiles").jsonArray.size)
        assertFalse(small.getValue("EnableDirectPlay").jsonPrimitive.boolean)
        assertEquals("5000000", small.getValue("MaxStreamingBitrate").jsonPrimitive.content)
        assertEquals("720", small.device().first("CodecProfiles").first("Conditions").getValue("Value").jsonPrimitive.content)
        assertFalse("dts" in small.device().first("DirectPlayProfiles").getValue("AudioCodec").jsonPrimitive.content)
        assertEquals("ts", forced.device().first("TranscodingProfiles").getValue("Container").jsonPrimitive.content)
        assertFalse(forced.getValue("EnableDirectStream").jsonPrimitive.boolean)
    }

    @Test
    fun qualityTellsWhatArrives() {
        val uhd = JellyfinMediaSource(mediaStreams = listOf(JellyfinStream(type = "Video", width = 3840, height = 1606)))
        assertEquals(listOf(3840 to 1606, 3840 to 1606, 2582 to 1080, 1720 to 720), listOf(StreamQuality.Original, StreamQuality.Uhd, StreamQuality.FullHd, StreamQuality.Hd).map { it.size(uhd) })
        assertEquals(null, StreamQuality.Hd.size(null))
        val smaller = plan(large.replace("25000000", "60000000"), StreamOptions(StreamQuality.Uhd))
        assertEquals(StreamMethod.Transcode, ways(smaller)[0])
        assertEquals("Dein Server verkleinert jetzt auf 4K · 25 Mbit/s.", smaller.qualityNote(StreamQuality.Uhd, StreamMethod.Transcode, true))
        assertEquals(null, smaller.qualityNote(StreamQuality.Uhd, StreamMethod.Transcode, false))
        assertEquals("Der Server konnte gerade nicht verkleinern. Es läuft das Original.", smaller.qualityNote(StreamQuality.Uhd, StreamMethod.Server, false))
        assertEquals("Es läuft das Original.", plan(large).qualityNote(StreamQuality.Original, StreamMethod.Server, true))
    }

    @Test
    fun qualityNames() {
        assertEquals("4K · 40 Mbit/s · höchstens 18 GB pro Stunde", StreamQuality.UhdHigh.description)
        assertEquals("Original (Direct Play)", StreamQuality.Original.description)
        assertEquals("1080p · 10 Mbit/s · höchstens 4,5 GB pro Stunde", StreamQuality.FullHd.description)
        assertEquals("1080p · 20 Mbit/s · höchstens 9 GB pro Stunde", StreamQuality.FullHdHigh.description)
    }

    /** Manche Server nennen beim Abspielen nur eine Quelle, vor allem bei Folgen. */
    @Test
    fun listsEverySource() = runBlocking {
        val profile = DeviceProfile(listOf("h264"), DeviceProfile.ALL_AUDIO)
        fun item(vararg ids: String) = 200 to """{"Id":"a1","Type":"Episode","MediaSources":[${ids.joinToString(",") { """{"Id":"$it"}""" }}]}"""
        fun offer(vararg ids: String) = 200 to """{"MediaSources":[${ids.joinToString(",") { """{"Id":"$it"}""" }}]}"""
        suspend fun found(server: Recorder) = client(server).versions("a1", profile).map { it.id }
        val page = Recorder(item("a1", "b", "c"), offer("a1"))
        assertEquals(listOf("a1", "b", "c"), found(page))
        // Der Server soll die eine Quelle nicht schon vorbereiten, bevor eine gewählt ist.
        assertEquals(1, page.requests.size)
        // Andere Plugins nennen ihre Quellen erst beim Abspielen.
        assertEquals(listOf("x", "y"), found(Recorder(item("a1"), offer("x", "y"))))
        assertEquals(listOf("x", "y"), found(Recorder(500 to "", offer("x", "y"))))
        // So war es bei manchen Anime: Die Suche des Servers klappt erst beim Abspielen, dort nennt er aber nur eine Quelle.
        assertEquals(listOf("a1", "b"), found(Recorder(item("a1"), offer("a1"), item("a1", "b"))))
        // Eine Datei auf dem Server ist nur eine, da reicht eine Frage.
        val file = Recorder(item("a1"), 200 to """{"MediaSources":[{"Id":"a1","Protocol":"File"}]}""")
        assertEquals(listOf("a1"), found(file))
        assertEquals(2, file.requests.size)
    }

    /** Punkt 31 aus dem Fehlerbericht: zwei Wochen mit lauter halben Stunden sind 672 Sendungen. */
    @Test
    fun loadsEveryProgramOfAChannel() = runBlocking {
        val start = Instant.parse("2026-02-02T00:00:00Z")
        for (count in listOf(599, 600, 601, 672)) for (knowsPages in listOf(true, false)) {
            var asked = 0
            val http = OkHttpClient.Builder().addInterceptor { chain ->
                asked++
                val from = if (knowsPages) chain.request().url.queryParameter("startIndex")?.toInt() ?: 0 else 0
                val items = (from until minOf(from + 600, count)).joinToString(",") { """{"Id":"p$it","StartDate":"${start.plusSeconds(it * 1800L)}","EndDate":"${start.plusSeconds((it + 1) * 1800L)}"}""" }
                Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("").body("""{"Items":[$items]}""".toResponseBody("application/json".toMediaType())).build()
            }.build()
            val found = JellyfinClient("http://server", ClientInfo("a", "b", "c", "1"), Credentials("u", "u", "t"), http).programs("c0", start)
            assertEquals("$count Sendungen", if (knowsPages) count else minOf(count, 600), found.size)
            assertEquals(found.size, found.distinctBy { it.id }.size)
            assertTrue("$asked Anfragen für $count", asked <= 2)
        }
        val one = Recorder(200 to """{"Items":[{"Id":"p0"}]}""")
        assertEquals(1, JellyfinClient("http://server", ClientInfo("a", "b", "c", "1"), Credentials("u", "u", "t"), one.http).programs("c0", start, 1).size)
        assertEquals("Wer nur eine Sendung will, fragt einmal", 1, one.requests.size)
    }

    /** Punkt 23: 20:15 bleibt 20:15, auch wenn in der Nacht die Uhr umgestellt wird. */
    @Test
    fun eveningSurvivesTheClockChange() {
        val berlin = ZoneId.of("Europe/Berlin")
        for (day in listOf("2026-03-28", "2026-10-24", "2026-02-01")) {
            val late = java.time.LocalDate.parse(day).atTime(23, 0).atZone(berlin)
            assertEquals(late.toLocalDate().plusDays(1).atTime(20, 15), Guide.evening(late.toInstant(), berlin).atZone(berlin).toLocalDateTime())
        }
    }
}
