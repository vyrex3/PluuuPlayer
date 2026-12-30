package app.pluuu.kit

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TraktLibraryTest {
    private val asked = mutableListOf<String>()

    private fun catalog(vararg answers: Pair<String, String>): TrackerCatalog {
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val url = chain.request().url
            asked += "${url.encodedPath}?${url.query}"
            val text = answers.firstOrNull { it.first == url.encodedPath }?.second
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(if (text == null) 404 else 200).message("-").body((text ?: "").toResponseBody()).build()
        }.build()
        return TrackerCatalog(TrackerClient(TrackerService.Trakt, "id", "1", http))
    }

    private fun row(id: String) = TrackerCatalog.library(TrackerService.Trakt).first { it.id == id }
    private val token = TrackerToken("t")

    @Test
    fun loadsTheOwnLibrary() = runBlocking {
        val catalog = catalog(
            "/sync/collection/movies" to """[{"collected_at":"2026-01-01T00:00:00Z","movie":{"title":"Alt","year":2001,"ids":{"trakt":1}}},{"collected_at":"2026-05-01T00:00:00Z","movie":{"title":"Neu","ids":{"trakt":2}}}]""",
            "/sync/watched/movies" to """[{"plays":3,"last_watched_at":"2026-05-01T00:00:00Z","movie":{"title":"Neu","ids":{"trakt":2}}},{"plays":1,"movie":{"title":"Alt","ids":{"trakt":1}}}]""",
            "/sync/ratings/shows" to """[{"rated_at":"2026-05-01T00:00:00Z","rating":9,"show":{"title":"Serie","ids":{"trakt":7,"tvdb":70}}}]""",
            "/users/me/lists" to """[{"name":"Winterabende","item_count":2,"ids":{"trakt":55}},{"name":"Leer","item_count":0,"ids":{"trakt":56}}]""",
            "/users/me/lists/55/items" to """[{"type":"show","listed_at":"2026-01-01T00:00:00Z","show":{"title":"Serie","ids":{"trakt":7}}},{"type":"movie","listed_at":"2026-03-01T00:00:00Z","movie":{"title":"Neu","ids":{"trakt":2}}}]""",
        )
        assertEquals(listOf("Neu", "Alt"), catalog.load(row("sammlung-filme"), 1, token).items.map { it.title })
        assertEquals(listOf("3-mal gesehen", null), catalog.load(row("gesehen-filme"), 1, token).items.map { it.note })
        val rated = catalog.load(row("bewertet-serien"), 1, token).items.single()
        assertEquals(DiscoverKind.Show to "Deine Wertung: 9", rated.kind to rated.note)
        val lists = catalog.ownLists(token)
        assertEquals(listOf("Winterabende"), lists.map { it.title })
        assertEquals(listOf(DiscoverKind.Movie, DiscoverKind.Show), catalog.load(lists[0], 1, token).items.map { it.kind })
        assertTrue("$asked", asked.any { it.startsWith("/users/me/lists/55/items?extended=full,images") })
    }

    @Test
    fun turnsServerTitlesIntoEntries() {
        val item = JellyfinItem("1", "Frieren", type = "Series", genres = listOf("Anime"), productionYear = 2023, providerIds = mapOf("Tmdb" to "209867", "AniList" to "154587", "Imdb" to ""))
        assertEquals(DiscoverKind.Show to mapOf("tmdb" to "209867", "anilist" to "154587"), item.asDiscoverItem(TrackerService.Trakt)!!.run { kind to ids })
        assertEquals(DiscoverKind.Anime to "154587", item.asDiscoverItem(TrackerService.AniList)!!.run { kind to id })
        assertNull(item.copy(providerIds = mapOf("Zap2It" to "x")).asDiscoverItem(TrackerService.Trakt))
        assertNull(item.copy(providerIds = mapOf("Tmdb" to "1")).asDiscoverItem(TrackerService.AniList))
        val request = catalog().collectionRequest(item.asDiscoverItem(TrackerService.Trakt)!!, false, token)
        assertEquals("/sync/collection/remove", request.url.encodedPath)
    }
}
