package app.pluuu.kit

import java.time.Duration
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dieselben Prüfungen wie für iPhone, Apple TV und Windows. */
class JellyfinKitTest {
    private val client = JellyfinClient(
        "https://media.example/jellyfin", ClientInfo("Pluuu Player", "Jürgens Fernseher", "abc", "0.1.0"), Credentials("u1", "test", "token"),
    )

    private inline fun <reified T> decode(json: String): T = JellyfinJson.decodeFromString(json)
    private fun movie(id: String, name: String, extra: String = "") = decode<JellyfinItem>("""{"Id":"$id","Name":"$name","Type":"Movie"$extra}""")
    private fun plan(json: String, version: String? = null, like: JellyfinMediaSource? = null) = client.plan("i1", decode(json), version, like)
    private fun ways(plan: PlaybackPlan) = plan.candidates.map { it.method }

    // Serveradresse

    @Test
    fun addressesAreTriedInOrder() {
        fun candidates(input: String) = JellyfinClient.candidateUrls(input)
        assertEquals(listOf("https://media.example", "http://media.example", "http://media.example:8096"), candidates(" media.example "))
        assertEquals(listOf("http://192.168.1.5:8096", "https://192.168.1.5:8096"), candidates("192.168.1.5:8096/"))
        assertEquals(listOf("https://media.example/jellyfin"), candidates("https://media.example/jellyfin/web/#/home"))
        assertEquals(listOf("https://web.example"), candidates("https://web.example"))
        assertEquals(listOf("https://web"), candidates("https://web"))
        assertTrue(candidates("  ").isEmpty())
        assertTrue(candidates("file:///C:/film.mkv").isEmpty())
    }

    @Test
    fun baseUrlAfterRedirect() =
        assertEquals("https://media.example/jellyfin", JellyfinClient.baseUrlFromPublicInfo("https://media.example/jellyfin/System/Info/Public"))

    // Anfragen

    @Test
    fun urlKeepsBasePathAndEncodesPlus() =
        assertEquals("https://media.example/jellyfin/Items?searchTerm=a%2Bb%20c", client.url("/Items", listOf("searchTerm" to "a+b c", "x" to null)))

    @Test
    fun authorizationHeaderIsAscii() = assertEquals(
        "MediaBrowser Client=\"Pluuu%20Player\", Device=\"J%C3%BCrgens%20Fernseher\", DeviceId=\"abc\", Version=\"0.1.0\", Token=\"token\"", client.authorizationHeader,
    )

    @Test
    fun tokenOnlyForOwnServer() {
        assertTrue(client.owns("https://media.example/a.mkv"))
        assertFalse(client.owns("https://cdn.example/a.mkv"))
        assertFalse(client.owns("https://media.example:8443/a.mkv"))
    }

    @Test
    fun deviceProfileUsesServerSpelling() {
        val json = DeviceProfile(listOf("h264"), DeviceProfile.ALL_AUDIO).json()
        val direct = json["DirectPlayProfiles"]!!.jsonArray[0].jsonObject
        assertEquals("Video", direct["Type"]!!.jsonPrimitive.content)
        assertTrue("truehd" in direct["AudioCodec"]!!.jsonPrimitive.content)
        val transcode = json["TranscodingProfiles"]!!.jsonArray[0].jsonObject
        assertEquals("hls" to "h264", transcode["Protocol"]!!.jsonPrimitive.content to transcode["VideoCodec"]!!.jsonPrimitive.content)
    }

    // Modelle

    @Test
    fun itemDecoding() {
        val item = decode<JellyfinItem>(
            """{"Id":"1","Name":"Pilot","Type":"Episode","SeriesName":"Serie","ParentIndexNumber":2,"IndexNumber":5,
             "RunTimeTicks":36000000000,"ImageTags":{"Primary":"tag1"},"UserData":{"PlaybackPositionTicks":6000000000},"Neu":{"A":[1]}}""",
        )
        assertEquals(ItemKind.Episode, item.kind)
        assertEquals("S2 E5", item.episodeLabel)
        assertEquals(3600.0, item.runtimeSeconds!!, 0.0)
        assertEquals(600.0, item.resumeSeconds, 0.0)
        assertEquals("tag1", item.imageTag("Primary"))
    }

    @Test
    fun itemsSurviveSaving() {
        val item = movie("1", "A", ""","ImageTags":{"Primary":"t"},"RunTimeTicks":10,"UserData":{"Played":true}""")
        assertEquals(item, decode<JellyfinItem>(JellyfinJson.encodeToString(item)))
    }

    @Test
    fun searchRankingOrder() {
        val items = listOf(
            movie("1", "Der Ninja"), movie("2", "Kaninjagd"), movie("3", "Ninjago").copy(type = "Series"), movie("4", "NINJAGO").copy(type = "Series"), movie("5", "Ünderdog"),
        )
        assertEquals(listOf("3", "1", "2", "5"), SearchRanking.ranked(items, "ninja").map { it.id })
        assertEquals("5", SearchRanking.ranked(items, "under")[0].id)
    }

    @Test
    fun peopleAndProviderIds() {
        val item = decode<JellyfinItem>(
            """{"Id":"m","ProviderIds":{"Tmdb":"274862","Imdb":null},
             "People":[{"Id":"p","Name":"A","Role":"Lloyd","Type":"Actor","PrimaryImageTag":"t"},{"Id":"q","Type":"Director"}]}""",
        )
        assertEquals(listOf("p"), item.people!!.filter { it.isActor }.map { it.id })
        assertEquals("274862", item.providerIds!!["Tmdb"])
        assertTrue(client.imageUrl(item.people[0], 100)!!.startsWith("https://media.example/jellyfin/Items/p/Images/Primary?"))
    }

    // Wiedergabe

    @Test
    fun planForServerFile() {
        val plan = plan(
            """{"PlaySessionId":"p1","MediaSources":[{"Id":"m1","ETag":"e1","Protocol":"File","Path":"/filme/a.mkv",
             "SupportsDirectPlay":true,"TranscodingUrl":"/videos/x/master.m3u8?a=1","MediaStreams":[
              {"Index":0,"Type":"Video","Codec":"hevc"},{"Index":2,"Type":"Subtitle","Codec":"ass","IsExternal":false},
              {"Index":3,"Type":"Subtitle","Codec":"subrip","Language":"ger","IsExternal":true,"DeliveryUrl":"/Videos/i1/m1/Subtitles/3/0/Stream.srt"}]}]}""",
        )
        assertEquals(listOf(StreamMethod.Server, StreamMethod.Transcode), ways(plan))
        assertEquals(
            listOf(
                "https://media.example/jellyfin/Videos/i1/stream?static=true&mediaSourceId=m1&playSessionId=p1&deviceId=abc&tag=e1",
                "https://media.example/jellyfin/videos/x/master.m3u8?a=1",
            ),
            plan.candidates.map { it.url },
        )
        assertFalse("token" in plan.candidates[0].url)
        assertEquals(listOf("https://media.example/jellyfin/Videos/i1/m1/Subtitles/3/0/Stream.srt"), plan.externalSubtitles.map { it.url })
    }

    @Test
    fun remoteSourceIsOpenedDirectlyWithoutToken() {
        val plan = plan(
            """{"MediaSources":[{"Id":"m1","Protocol":"Http","IsRemote":true,"Path":"https://cdn.example/film.mkv?k=1","RequiredHttpHeaders":{"User-Agent":"x"}}]}""",
        )
        assertEquals(listOf(StreamMethod.Remote, StreamMethod.Server), ways(plan))
        assertEquals("https://cdn.example/film.mkv?k=1", plan.candidates[0].url)
        assertEquals(mapOf("User-Agent" to "x"), plan.candidates[0].headers)
    }

    @Test
    fun loopbackSourceIsLeftToTheServer() = assertEquals(
        listOf(StreamMethod.Server), ways(plan("""{"MediaSources":[{"Id":"m1","Protocol":"Http","IsRemote":true,"Path":"http://127.0.0.1:11470/a.mkv"}]}""")),
    )

    @Test
    fun orderPrefersSeekableOriginal() {
        val plan = plan("""{"MediaSources":[{"Id":"m1","Protocol":"Http","Path":"https://cdn.example/a.mkv","TranscodingUrl":"/t.m3u8"}]}""")
        fun order(remote: RangeSupport, server: RangeSupport) = plan.ordered(mapOf(plan.candidates[0] to remote, plan.candidates[1] to server)).map { it.method }
        assertEquals(listOf(StreamMethod.Remote, StreamMethod.Server, StreamMethod.Transcode), order(RangeSupport.Supported, RangeSupport.Supported))
        assertEquals(listOf(StreamMethod.Server, StreamMethod.Transcode, StreamMethod.Remote), order(RangeSupport.Unreachable, RangeSupport.Supported))
        assertEquals(listOf(StreamMethod.Transcode, StreamMethod.Server, StreamMethod.Remote), order(RangeSupport.Unreachable, RangeSupport.Unsupported))
    }

    @Test
    fun planUsesChosenVersion() {
        val json = """{"MediaSources":[{"Id":"a","SupportsDirectPlay":true},{"Id":"b","SupportsDirectPlay":false}]}"""
        assertEquals("a", plan(json).source.id)
        assertEquals("b", plan(json, "b").source.id)
    }

    @Test
    fun planWithoutSourceFails() {
        val error = assertThrows(JellyfinException::class.java) { plan("""{"MediaSources":[],"ErrorCode":"NotAllowed"}""") }
        assertTrue("NotAllowed" in error.message!!)
    }

    // Fassungen

    @Test
    fun versionInfoFromName() {
        val info = VersionInfo(decode("""{"Id":"a","Size":4110000000,"Name":"🔥 4K UHD\n🎬 Orbit.Neun.S01E01.German.DL.DV.HEVC\n🗣️ 🇩🇪 🇬🇧\n📦 4.11 GB"}"""))
        assertEquals("🔥 4K UHD", info.title)
        assertEquals(3, info.details.size)
        assertEquals("4K", info.resolution)
        assertEquals(listOf("Dolby Vision"), info.dynamicRange)
        assertEquals(listOf("DE", "EN"), info.languages)
        assertEquals("HEVC", info.codec)
        assertEquals(4.11, info.sizeInGigabytes!!, 0.001)
    }

    @Test
    fun versionInfoWithSymbolsAndFlags() = assertEquals(
        listOf("4K", "Dolby Vision", "HDR", "Dolby Atmos", "EN", "FR", "DE"),
        VersionInfo(decode("""{"Id":"a","Name":"🔥4K UHD\n🎬 Orbit (2021)\n🎥 Bluray Remux 📺 DV | HDR 🎞️ HEVC\n🎧 Atmos 🗣️ 🇬🇧 / 🇫🇷 / 🇩🇪"}""")).badges,
    )

    @Test
    fun versionInfoPrefersStreams() {
        val info = VersionInfo(
            decode(
                """{"Id":"a","Name":"Film 720p","MediaStreams":[{"Type":"Video","Codec":"h264","Width":1920,"Height":1080,"VideoRangeType":"SDR"},
                 {"Type":"Audio","Codec":"ac3","Channels":6,"Language":"ger"},{"Type":"Audio","Codec":"aac","Language":"eng"},{"Type":"Audio","Codec":"aac","Language":"und"}]}""",
            ),
        )
        assertEquals(listOf("1080p", "Dolby Digital", "5.1", "DE", "EN"), info.badges)
        assertEquals("H.264", info.codec)
    }

    @Test
    fun hdrNamesAreToldApart() {
        fun range(name: String) = VersionInfo(JellyfinMediaSource(name = name)).dynamicRange
        assertEquals(listOf("HDR10+"), range("Film.HDR10+.HEVC"))
        assertEquals(listOf("HDR10"), range("Film.HDR10.x265"))
        assertEquals(listOf("Dolby Vision", "HDR"), range("Film DV HDR"))
        assertTrue(range("Film DVD").isEmpty())
    }

    @Test
    fun nextEpisodeKeepsQualityAndLanguage() {
        val json = """{"MediaSources":[{"Id":"1","Name":"2160p English DV"},{"Id":"2","Name":"1080p German"},{"Id":"3","Name":"2160p German HDR"}]}"""
        val previous = JellyfinMediaSource(id = "x", name = "2160p German HDR HEVC")
        assertEquals("3", plan(json, like = previous).source.id)
        assertEquals("2", plan(json, "2", previous).source.id)
    }

    // Qualitätsangaben

    @Test
    fun soundFromTheName() {
        for ((name, expected) in listOf(
            "Film.2023.German.DL.2160p.UHD.BluRay.TrueHD.7.1.Atmos.HEVC" to listOf("TrueHD Atmos", "Lossless"), "Film.TrueHD7.1.x265" to listOf("Dolby TrueHD", "Lossless"),
            "Film.DTS-HD.MA.5.1.x265" to listOf("DTS-HD MA", "Lossless"), "Film.DTS-HDMA7.1" to listOf("DTS-HD MA", "Lossless"), "Film.DTS-X.7.1" to listOf("DTS:X", "Lossless"),
            "Anime.FLAC2.0.x265" to listOf("FLAC", "Lossless"), "Film.DTS-HD.HRA" to listOf("DTS-HD"), "Film.DTS.x264" to listOf("DTS"),
            "Film.DDP5.1.Atmos.H.265" to listOf("Dolby Atmos"), "Film.DDPA5.1.H.265" to listOf("Dolby Atmos"), "Film.DDP5.1.H.265" to listOf("Dolby Digital+"),
            "Film.EAC3.DL" to listOf("Dolby Digital+"), "Film.AC3.5.1.x264" to listOf("Dolby Digital"), "Film.DD5.1.x264" to listOf("Dolby Digital"), "Addendum.2160p.AAC" to emptyList(),
        )) assertEquals(name, expected, VersionInfo(decode("""{"Id":"b","Name":"$name"}""")).audio)
    }

    /** Online-Quellen kennt der Server vor dem Abspielen oft nicht genau. Dann hilft ihr Name. */
    @Test
    fun badgesFromTheName() = assertEquals(
        listOf("4K", "HDR10", "Dolby Atmos"), MediaBadges.of(decode("""{"Id":"b","Name":"4K kompakt\nNordlicht.2025.2160p.HDR10.HEVC.Atmos"}""")).take(3),
    )

    @Test
    fun badges() {
        fun of(video: String, audio: String) = MediaBadges.of(decode("""{"MediaStreams":[{"Type":"Video",$video},{"Type":"Audio",$audio}]}"""))
        assertEquals(
            listOf("4K", "Dolby Vision", "HDR10+", "TrueHD Atmos", "7.1", "Lossless"),
            of(""""Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10Plus"""", """"Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8"""),
        )
        assertEquals(
            listOf("1080p", "DTS:X", "7.1", "Lossless"), of(""""Width":1920,"Height":800,"VideoRangeType":"SDR"""", """"Codec":"dts","Profile":"DTS-HD MA + DTS:X","Channels":8"""),
        )
        assertEquals(
            listOf("4K", "HDR10", "DTS-HD MA", "5.1", "Lossless"), of(""""Width":3840,"Height":2160,"VideoRangeType":"HDR10"""", """"Codec":"dts","Profile":"DTS-HD MA","Channels":6"""),
        )
        assertEquals(listOf("SD", "Dolby Atmos", "5.1"), of(""""Width":720,"Height":576""", """"Codec":"eac3","AudioSpatialFormat":"DolbyAtmos","Channels":6"""))
    }

    @Test
    fun losslessCodecs() {
        for ((codec, profile) in listOf("truehd" to null, "dts" to "DTS-HD MA + DTS:X", "pcm_s24le" to null)) assertTrue(codec, LosslessAudio.isLossless(codec, profile))
        for ((codec, profile) in listOf("dts" to "DTS-HD HRA", "dts" to null, "eac3" to "Dolby Digital Plus + Dolby Atmos", "pcm_alaw" to null))
            assertFalse(codec, LosslessAudio.isLossless(codec, profile))
    }

    @Test
    fun ticksIgnoreInvalidTimes() {
        assertEquals(15_000_000L, Ticks.from(1.5))
        assertEquals(0L, Ticks.from(Double.NaN))
        assertEquals(0L, Ticks.from(-3.0))
    }

    // Kategorien

    @Test
    fun animeIsRecognised() {
        assertTrue(movie("1", "A", ""","Genres":["Drama","Anime"]""").isAnime)
        assertTrue(movie("2", "B", ""","Tags":["based on anime"]""").isAnime)
        assertTrue(movie("3", "C", ""","ProviderIds":{"AniList":"7"}""").isAnime)
        assertFalse(movie("4", "D", ""","Genres":["Animation"],"ProviderIds":{"Imdb":"tt1"}""").isAnime)
    }

    @Test
    fun pagerWalksThroughAllQueriesWithoutDuplicates() = runTest {
        val (first, second) = TitleQuery(listOf("Movie"), genre = "Anime") to TitleQuery(listOf("Movie"), tag = "anime")
        val pages = mapOf(first to listOf(movie("1", "A"), movie("2", "B"), movie("3", "C")), second to listOf(movie("2", "B"), movie("4", "D")))
        val pager = TitlePager(listOf(first, second), limit = 2)
        val found = mutableListOf<String>()
        while (true) {
            val page = pager.next { query, start, limit -> pages.getValue(query).drop(start).take(limit) }
            if (page.isEmpty()) break
            found += page.map { it.id }
        }
        assertEquals(listOf("1", "2", "3", "4"), found)
        assertTrue(pager.isFinished)
    }

    @Test
    fun pagerSkipsPagesWithoutMatches() = runTest {
        val all = List(6) { movie("$it", "T$it") }
        val pager = TitlePager(listOf(TitleQuery(listOf("Movie"))), limit = 2) { it.id == "5" }
        assertEquals(listOf("5"), pager.next { _, start, limit -> all.drop(start).take(limit) }.map { it.id })
    }

    /** Manche Plugins beachten `startIndex` nicht und schicken immer dieselbe volle Seite. */
    @Test
    fun pagerEndsWhenTheServerCannotPage() = runTest {
        val all = List(4) { movie("$it", "T$it") }
        val (first, second) = TitleQuery(listOf("Movie")) to TitleQuery(listOf("Series"))
        var asked = 0
        fun load(query: TitleQuery): List<JellyfinItem> {
            check(++asked <= 20) { "Es fragt endlos weiter." }
            // Die zweite Abfrage beginnt mit lauter Bekanntem und darf deshalb nicht enden.
            return if (query == first || asked == 3) all.take(2) else all.drop(2)
        }
        val pager = TitlePager(listOf(first, second), limit = 2)
        val found = mutableListOf<String>()
        while (true) found += pager.next { query, _, _ -> load(query) }.map { it.id }.ifEmpty { break }
        assertEquals(listOf("0", "1", "2", "3"), found)
        assertTrue(pager.isFinished)
        asked = 0
        assertTrue(TitlePager(listOf(first), limit = 2) { false }.next { query, _, _ -> load(query) }.isEmpty())
    }

    // Live-TV

    @Test
    fun programTimes() {
        val program = decode<LiveProgram>("""{"Id":"p","Name":"Tagesschau","StartDate":"2026-12-27T19:00:00.0000000Z","EndDate":"2026-12-27T19:15:00.0000000Z"}""")
        val start = program.start!!
        assertEquals(900, Duration.between(start, program.end).seconds)
        assertEquals(0.5, program.progress(start.plusSeconds(450))!!, 0.001)
        assertEquals(1.0, program.progress(start.plusSeconds(9000))!!, 0.0)
    }

    @Test
    fun channelGoesThroughServerFirst() {
        val plan = plan(
            """{"PlaySessionId":"s","MediaSources":[{"Id":"c","Protocol":"Http","Path":"http://tv.example/1.ts","LiveStreamId":"live1","TranscodingUrl":"/videos/c/master.m3u8"}]}""",
        )
        assertTrue(plan.source.isLive)
        assertEquals(listOf(StreamMethod.Server, StreamMethod.Transcode, StreamMethod.Remote), plan.ordered(emptyMap()).map { it.method })
        assertTrue("liveStreamId=live1" in plan.candidates[0].url)
    }

    @Test
    fun channelPlaylistOpensDirectly() = assertEquals(
        StreamMethod.Remote,
        plan("""{"MediaSources":[{"Id":"c","Protocol":"Http","Path":"https://tv.example/1/index.m3u8","IsInfiniteStream":true}]}""").ordered(emptyMap())[0].method,
    )

    // Suchvorschläge

    @Test
    fun suggestionsPreferTitleStart() {
        val items = listOf(movie("1", "Der Neonregen"), movie("2", "Neonregen"), movie("3", "Salzwind"))
        assertEquals(listOf("2", "1"), SearchRanking.matches(items, "neo", 5).map { it.id })
        assertTrue(SearchRanking.matches(items, " ", 5).isEmpty())
    }

    @Test
    fun correctionFindsTypos() {
        val items = listOf(movie("1", "Neonregen"), movie("2", "Föhnsturm"))
        assertEquals("Neonregen", SearchRanking.correction("Neonrgen", items))
        assertEquals("Föhnsturm", SearchRanking.correction("fohnstrum", items))
        assertNull(SearchRanking.correction("Kometenjahr", items))
        assertNull(SearchRanking.correction("Neo", items))
    }
}
