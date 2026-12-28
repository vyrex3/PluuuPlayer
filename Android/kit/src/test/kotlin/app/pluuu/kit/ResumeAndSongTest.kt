package app.pluuu.kit

import java.time.Instant
import kotlin.math.sin
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ResumeAndSongTest {
    private fun json(text: String) = Json.parseToJsonElement(text)

    // Weiterschauen

    @Test
    fun traktPositions() {
        val movie = TrackerCatalog.pausedTrakt(
            json("""{"progress":45.32,"paused_at":"2026-12-27T20:15:00.000Z","id":1,"type":"movie","movie":{"title":"Salzwind","year":2024,"ids":{"trakt":5,"imdb":"tt5","tmdb":55}}}"""),
        )!!
        assertEquals("Salzwind", movie.item.title)
        assertTrue(movie.item.isMovie)
        assertEquals(45.32, movie.progress, 0.0)
        assertEquals("55", movie.item.ids["tmdb"])
        assertEquals(Instant.parse("2026-12-27T20:15:00Z").toEpochMilli(), movie.at)
        val episode = TrackerCatalog.pausedTrakt(
            json(
                """{"progress":10,"paused_at":"2026-12-28T20:15:00.000Z","id":2,"type":"episode","episode":{"season":2,"number":7,"title":"Ebbe","ids":{"trakt":9}},
                "show":{"title":"Hafenviertel","year":2025,"ids":{"trakt":6,"tvdb":66}}}""",
            ),
        )!!
        assertEquals(Triple("Hafenviertel", 2, 7), Triple(episode.item.title, episode.season, episode.number))
        assertNull(TrackerCatalog.pausedTrakt(json("""{"progress":10,"type":"movie","movie":{"title":"Ohne Zeit","ids":{"trakt":5}}}""")))
    }

    @Test
    fun simklCountsAnimeLikeTvdb() {
        val anime = TrackerCatalog.pausedSimkl(
            json(
                """{"id":3,"progress":42.2,"paused_at":"2026-12-28T10:00:00Z","type":"episode","episode":{"season":1,"number":27,"tvdb_season":2,"tvdb_number":3},
                "anime":{"title":"Sternenpostamt","year":2024,"ids":{"simkl":8,"tvdb":88}}}""",
            ),
        )!!
        assertEquals(Triple(DiscoverKind.Anime, 2, 3), Triple(anime.item.kind, anime.season, anime.number))
        assertTrue(TrackerCatalog.pausedSimkl(json("""{"progress":75,"paused_at":"2026-12-28T10:00:00Z","type":"movie","movie":{"title":"Neonregen","year":2023,"ids":{"simkl":4}}}"""))!!.item.isMovie)
    }

    @Test
    fun weTrakrPositions() {
        val movie = TrackerCatalog.pausedWeTrakr(
            json(
                """{"type":"movie","id":126,"title":"Salzwind","release_date":"2024-05-01T00:00:00.000Z","ids":{"tmdb":55},
                "playback":{"status":"paused","progress_percent":7,"runtime_seconds":5880,"tracked_at":"2026-08-15T21:31:34.956Z"}}""",
            ),
        )!!
        assertTrue(movie.item.isMovie)
        assertEquals(7.0, movie.progress, 0.0)
        val episode = TrackerCatalog.pausedWeTrakr(
            json(
                """{"type":"episode","id":174658,"season_number":1,"number":4,"title":"Ebbe","show":{"id":77,"title":"Hafenviertel","ids":{"tvdb":66}},
                "playback":{"status":"playing","progress_percent":61,"tracked_at":"2026-08-16T21:31:34.956Z"}}""",
            ),
        )!!
        assertEquals(Triple("Hafenviertel", 1, 4), Triple(episode.item.title, episode.season, episode.number))
        assertEquals("66", episode.item.ids["tvdb"])
        assertNull(TrackerCatalog.pausedWeTrakr(json("""{"type":"movie","id":1,"title":"Ohne Stelle","ids":{}}""")))
    }

    @Test
    fun positionInSeconds() {
        assertEquals(1800.0, PausedTitle.seconds(50.0, 3600.0)!!, 0.0)
        assertNull(PausedTitle.seconds(0.2, 3600.0))
        assertNull(PausedTitle.seconds(99.0, 3600.0))
        assertNull(PausedTitle.seconds(50.0, null))
    }

    @Test
    fun newestPositionComesFirst() = runBlocking {
        val recorder = Recorder(
            200 to """[{"type":"movie","id":1,"title":"Alt","ids":{"simkl":1},"progress":1,"paused_at":"2026-01-01T00:00:00Z","movie":{"title":"Alt","ids":{"simkl":1}}},
                {"type":"movie","progress":2,"paused_at":"2026-02-01T00:00:00Z","movie":{"title":"Neu","ids":{"simkl":2}}}]""",
        )
        assertEquals(listOf("Neu", "Alt"), TrackerCatalog(TrackerClient(TrackerService.Simkl, "id", "1", recorder.http)).paused(TrackerToken("t")).map { it.item.title })
        assertEquals(emptyList<PausedTitle>(), TrackerCatalog(TrackerClient(TrackerService.AniList, "id", "1", recorder.http)).paused(TrackerToken("t")))
        assertEquals(1, recorder.requests.size)
    }

    // Liederkennung

    private fun tone(count: Int = 8000) = SongFinder.wav(ShortArray(count) { (8000 * sin(it * 0.2)).toInt().toShort() }, 16_000)
    private fun failure(json: String) = try {
        SongFinder.read(json)
        null
    } catch (error: SongException) {
        error.failure
    }

    @Test
    fun songIsSentAsFile() = runBlocking {
        val recorder = Recorder(
            200 to """{"status":"success","result":{"artist":"Imagine Dragons","title":"Warriors","album":"Warriors","release_date":"2014-09-18","song_link":"https://lis.tn/Warriors",
                "apple_music":{"artwork":{"url":"https://is2-ssl.mzstatic.com/a/{w}x{h}bb.jpeg"}}}}""",
        )
        val song = SongFinder(" ", recorder.http).find(SoundClip(tone(), "ton.wav"))
        assertEquals(Song("Warriors", "Imagine Dragons", "Warriors", 2014, "https://is2-ssl.mzstatic.com/a/300x300bb.jpeg", "https://lis.tn/Warriors"), song)
        assertEquals("POST api.audd.io/", recorder.requests[0])
        // Ohne eigenen Schlüssel gilt der öffentliche zum Ausprobieren.
        assertTrue("test" in recorder.bodies[0] && "ton.wav" in recorder.bodies[0])
    }

    @Test
    fun songFailures() {
        assertEquals(SongFailure.Unknown, failure("""{"status":"success","result":null}"""))
        assertEquals(SongFailure.InvalidKey, failure("""{"status":"error","error":{"error_code":900}}"""))
        assertEquals(SongFailure.LimitReached, failure("""{"status":"error","error":{"error_code":901}}"""))
        assertEquals(SongFailure.NoSound, failure("""{"status":"error","error":{"error_code":300}}"""))
        assertEquals(SongFailure.Failed, failure("<html>"))
        assertEquals(SongFailure.Failed, failure("[]"))
    }

    @Test
    fun onlySecureLinksAreKept() = assertEquals(
        Song("A", "B"),
        SongFinder.read("""{"status":"success","result":{"title":"A","artist":"B","release_date":"0000-00-00","song_link":"javascript:alert(1)","spotify":{"album":{"images":[{"url":"http://i.example/a.jpg"}]}}}}"""),
    )

    @Test
    fun silenceStaysHere() = runBlocking {
        val recorder = Recorder(200 to "{}")
        try {
            SongFinder("", recorder.http).find(SoundClip(SongFinder.wav(ShortArray(20_000), 16_000), "ton.wav"))
            fail()
        } catch (error: SongException) {
            assertEquals(SongFailure.NoSound, error.failure)
        }
        assertTrue(recorder.requests.isEmpty())
    }

    @Test
    fun wavHeader() = assertEquals(
        "524946462800000057415645666D74201000000001000100803E0000007D00000200100064617461040000000100FEFF",
        SongFinder.wav(shortArrayOf(1, -2), 16_000).joinToString("") { "%02X".format(it) },
    )
}
