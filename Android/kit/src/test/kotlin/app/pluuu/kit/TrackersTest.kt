package app.pluuu.kit

import app.pluuu.kit.TrackerClient.Approval
import kotlinx.serialization.json.Json
import okhttp3.Request
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dieselben Prüfungen wie für iPhone, Apple TV und Windows. */
class TrackersTest {
    private val lenient = Json { ignoreUnknownKeys = true }
    private val token = TrackerToken("abc")
    private val movie = TrackedItem("Nordlicht", 2025, mapOf("imdb" to "tt1", "tmdb" to "7", "tvdb" to "x"), null, false)
    private val episode = TrackedItem("Orbit Neun", 2024, mapOf("tvdb" to "9"), TrackedEpisode(2, 3, mapOf("tvdb" to "99")), true)

    private fun client(service: TrackerService) = TrackerClient(service, " id ", "1")
    private fun text(request: Request) = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
    private fun hasBody(expected: String, request: Request) = assertEquals(Json.parseToJsonElement(expected), Json.parseToJsonElement(text(request)))

    @Test
    fun traktMovie() {
        val request = client(TrackerService.Trakt).scrobbleRequest(TrackingEvent.Stop, movie, 85.126, token)
        assertEquals("https://api.trakt.tv/scrobble/stop", request.url.toString())
        assertEquals("id", request.header("trakt-api-key"))
        assertEquals("Bearer abc", request.header("Authorization"))
        hasBody("""{"progress":85.13,"movie":{"title":"Nordlicht","year":2025,"ids":{"imdb":"tt1","tmdb":7}}}""", request)
    }

    @Test
    fun episodeBodies() {
        hasBody(
            """{"progress":0.0,"show":{"title":"Orbit Neun","year":2024,"ids":{"tvdb":9}},"episode":{"season":2,"number":3,"ids":{"tvdb":99}}}""",
            client(TrackerService.Trakt).scrobbleRequest(TrackingEvent.Start, episode, 0.0, token),
        )
        hasBody(
            """{"progress":0.0,"anime":{"title":"Orbit Neun","year":2024,"ids":{"tvdb":9}},"episode":{"season":2,"number":3}}""",
            client(TrackerService.Simkl).scrobbleRequest(TrackingEvent.Start, episode, 0.0, token),
        )
        val request = client(TrackerService.WeTrakr).scrobbleRequest(TrackingEvent.Pause, episode, 50.0, token)
        assertEquals("https://api.wetrakr.com/scrobble/pause", request.url.toString())
        assertEquals("id", request.header("wetrakr-api-key"))
        assertNull(request.header("trakt-api-key"))
        hasBody("""{"progress":50.0,"show":{"title":"Orbit Neun","year":2024,"ids":{"tvdb":9}},"episode":{"season":2,"number":3}}""", request)
    }

    @Test
    fun approvalStates() {
        fun check(expected: Approval, service: TrackerService, status: Int, json: String = "") = assertEquals(expected, TrackerClient.approval(service, status, json))
        check(Approval.Pending, TrackerService.Trakt, 400)
        check(Approval.SlowDown, TrackerService.Trakt, 429)
        check(Approval.Failed(TrackerFailure.Denied), TrackerService.Trakt, 418)
        check(Approval.Failed(TrackerFailure.Expired), TrackerService.Trakt, 410)
        check(Approval.Pending, TrackerService.WeTrakr, 400, """{"error":"authorization_pending"}""")
        check(Approval.Failed(TrackerFailure.Http), TrackerService.WeTrakr, 400, """{"error":"invalid_request"}""")
        check(Approval.Pending, TrackerService.Simkl, 400, """{"error":"authorization_pending"}""")
        check(Approval.SlowDown, TrackerService.Simkl, 400, """{"error":"slow_down"}""")
        check(Approval.Failed(TrackerFailure.NotRegistered), TrackerService.Simkl, 401, """{"error":"invalid_client"}""")
        check(Approval.Pending, TrackerService.Simkl, 503)
    }

    @Test
    fun callbackValues() {
        assertEquals("t.k", TrackerClient.callbackValues("pluuuplayer://anilist#access_token=t.k&expires_in=60")["access_token"])
        assertEquals("t.k", TrackerClient.callbackValues("pluuuplayer://anilist/#access_token=t.k&expires_in=60")["access_token"])
        assertEquals(mapOf("code" to "c", "state" to "s"), TrackerClient.callbackValues("pluuuplayer://myanimelist?code=c&state=s"))
    }

    @Test
    fun myAnimeListAuthorizationUsesPlainChallenge() {
        val verifier = TrackerClient.makeVerifier()
        assertTrue(verifier.length in 43..128)
        val url = client(TrackerService.MyAnimeList).authorizationUrl(verifier, "s")
        assertTrue("code_challenge=$verifier" in url)
        assertTrue("redirect_uri=pluuuplayer%3A%2F%2Fmyanimelist" in url)
    }

    @Test
    fun formEncoding() = assertEquals(
        "scope=media%3Aread%20media%3Awrite&a=b%2Bc%26d",
        text(client(TrackerService.Simkl).formRequest("https://example.com", "scope" to "media:read media:write", "a" to "b+c&d")),
    )

    @Test
    fun seasonNumbers() {
        assertEquals(2, AnimeMatcher.seasonNumber("Orbit Neun Season 2"))
        assertEquals(3, AnimeMatcher.seasonNumber("Orbit Neun 3rd Season"))
        assertEquals(2, AnimeMatcher.seasonNumber("Mob Psycho 100 II"))
        assertNull(AnimeMatcher.seasonNumber("Mob Psycho 100"))
        assertNull(AnimeMatcher.seasonNumber("86"))
    }

    @Test
    fun animeMatchIsExact() {
        val entries = lenient.decodeFromString<List<AnimeEntry>>(
            """[{"id":1,"format":"MOVIE","title":{"romaji":"Kimi no Sora"}},{"id":2,"format":"TV","title":{"romaji":"Kimi no Sora 2"}},
             {"id":3,"format":"TV","title":{"romaji":"Kimi no Sora","english":"Your Sky!"},"synonyms":["Dein Himmel"],
              "relations":{"edges":[{"relationType":"SEQUEL","node":{"id":9,"type":"ANIME","format":"MOVIE"}},
               {"relationType":"SEQUEL","node":{"id":2,"type":"ANIME","format":"TV"}}]}}]""",
        )
        assertEquals(3, AnimeMatcher.exactMatch("your sky", false, entries)?.id)
        assertEquals(1, AnimeMatcher.exactMatch("Kimi no Sora", true, entries)?.id)
        assertNull(AnimeMatcher.exactMatch("Kimi", false, entries))
        assertEquals(2, entries[2].sequelId)
    }

    @Test
    fun tokenRefreshesEarly() {
        assertTrue(TrackerToken("a", expiresAt = 600).needsRefresh(0))
        assertFalse(TrackerToken("a", expiresAt = 7200).needsRefresh(0))
        assertFalse(TrackerToken("a").needsRefresh(0))
    }
}
