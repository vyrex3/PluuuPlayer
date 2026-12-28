package app.pluuu.kit

import java.time.LocalDate
import kotlinx.serialization.json.Json
import okhttp3.Request
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Kataloge der Tracker für „Erkunden“. Dieselben Prüfungen gibt es in C# und Swift. */
class DiscoverTest {
    private val token = TrackerToken("abc")

    private fun catalog(service: TrackerService) = TrackerCatalog(TrackerClient(service, "id", "1"))
    private fun json(text: String) = Json.parseToJsonElement(text)
    private fun hasBody(expected: String, request: Request) = assertEquals(json(expected), json(Buffer().also { request.body!!.writeTo(it) }.readUtf8()))
    private fun item(service: TrackerService, kind: DiscoverKind = DiscoverKind.Movie, title: String = "Nordlicht", year: Int? = 2025, vararg ids: Pair<String, String>) =
        DiscoverItem(service, "7", kind, title, year = year, ids = ids.toMap())

    @Test
    fun traktEntry() {
        val item = TrackerCatalog.trakt(
            json(
                """{"watchers":2172,"show":{"ids":{"imdb":"tt9","slug":"orbit-neun","tmdb":12,"trakt":7,"tvdb":3},"year":2025,"title":"Orbit Neun","original_title":"Orbit Neun","rating":8.7654,"runtime":55,
                "aired_episodes":8,"genres":["science-fiction","slice-of-life","dark-comedy"],"trailer":"https://youtube.com/watch?v=x","images":{"poster":["media.trakt.tv/p.webp"],"fanart":[]},"overview":"Text"}}""",
            ),
        )!!
        assertEquals(listOf(DiscoverKind.Show, "7", "Orbit Neun", 2025, 8.8, 55, 8), listOf(item.kind, item.id, item.title, item.year, item.rating, item.minutes, item.episodes))
        assertEquals("https://media.trakt.tv/p.webp", item.poster)
        assertNull(item.backdrop)
        assertEquals("https://trakt.tv/shows/orbit-neun", item.link)
        assertNull(item.otherTitle)
        assertEquals(listOf("Science-Fiction", "Alltag", "Dark comedy"), item.genres)
        assertEquals("3", item.ids["tvdb"])
        assertEquals("2.172 schauen gerade", item.note)
        assertEquals("Trakt-serie-7", item.key)
    }

    @Test
    fun simklEntries() {
        val trending = TrackerCatalog.simkl(
            json(
                """{"title":"Salzwind","poster":"19/abc","fanart":null,"ids":{"simkl_id":21,"slug":"salzwind","tmdb":"5"},"release_date":"12/26/2023","runtime":"1h 38m",
                "ratings":{"simkl":{"rating":null},"imdb":{"rating":7.4}},"trailer":"xyz"}""",
            ),
            DiscoverKind.Movie,
        )!!
        assertEquals(listOf(2023, 98, 7.4, "https://simkl.com/movies/21/salzwind"), listOf(trending.year, trending.minutes, trending.rating, trending.link))
        assertEquals("https://wsrv.nl/?url=https://simkl.in/posters/19/abc_m.webp&q=90", trending.poster)
        assertEquals("https://www.youtube.com/watch?v=xyz", trending.trailer)

        val found = TrackerCatalog.simkl(json("""{"title":"Fuchsfeuer","year":2025,"endpoint_type":"anime","ids":{"simkl":4},"ep_count":12}"""), null)!!
        assertEquals(listOf(DiscoverKind.Anime, "4", 12), listOf(found.kind, found.id, found.episodes))
        assertNull(TrackerCatalog.simkl(json("""{"title":"X","ids":{"simkl":4},"genres":["Hentai"]}"""), DiscoverKind.Anime))
    }

    @Test
    fun weTrakrEntry() {
        val item = TrackerCatalog.weTrakr(
            json(
                """{"type":"show","id":55,"title":"Hafenviertel","ids":{"tmdb":4,"imdb":"tt4"},"poster_path":"/p.jpg","first_air_date":"2024-12-26T00:00:00.000Z","rating":0,"episode_run_time":[48],
                "number_of_episodes":8,"genres":["Sci-Fi & Fantasy"],
                "videos":[{"site":"YouTube","type":"Trailer","key":"en","iso_639_1":"en"},{"site":"YouTube","type":"Trailer","key":"de","iso_639_1":"de"}]}""",
            ),
        )!!
        assertEquals(listOf(2024, 48, 8, "https://image.tmdb.org/t/p/w342/p.jpg", "https://www.youtube.com/watch?v=de"), listOf(item.year, item.minutes, item.episodes, item.poster, item.trailer))
        assertNull(item.rating)
        assertNull(TrackerCatalog.weTrakr(json("""{"type":"movie","id":1,"title":"X","adult":true}""")))
    }

    @Test
    fun aniListEntry() {
        val item = TrackerCatalog.aniList(
            json(
                """{"id":9,"idMal":8,"title":{"romaji":"Kitsunebi","english":"Fuchsfeuer"},"coverImage":{"extraLarge":"https://a/b.jpg"},"averageScore":88,"episodes":12,"duration":24,"seasonYear":2026,
                "format":"TV","genres":["Slice of Life"],"description":"Eins.\n<br><br>\nZwei &amp; <i>drei</i> &#8211; vier.","trailer":{"id":"t","site":"youtube"},"siteUrl":"https://anilist.co/anime/9"}""",
            ),
        )!!
        assertEquals(listOf(DiscoverKind.Anime, "Fuchsfeuer", "Kitsunebi", 8.8), listOf(item.kind, item.title, item.otherTitle, item.rating))
        assertEquals("Eins.\n\nZwei & drei – vier.", item.overview)
        assertEquals(mapOf("anilist" to "9", "mal" to "8"), item.ids)
    }

    @Test
    fun watchlistBodies() {
        val movie = item(TrackerService.Trakt, ids = arrayOf("tmdb" to "5"))
        val trakt = catalog(TrackerService.Trakt).watchlistRequest(movie, true, token)
        assertEquals("https://api.trakt.tv/sync/watchlist", trakt.url.toString())
        assertEquals("Bearer abc", trakt.header("Authorization"))
        hasBody("""{"movies":[{"ids":{"trakt":7}}]}""", trakt)
        assertEquals("https://api.trakt.tv/sync/watchlist/remove", catalog(TrackerService.Trakt).watchlistRequest(movie, false, token).url.toString())

        val anime = item(TrackerService.Simkl, DiscoverKind.Anime)
        hasBody("""{"anime":[{"ids":{"simkl":7},"to":"plantowatch"}]}""", catalog(TrackerService.Simkl).watchlistRequest(anime, true, token))
        val removal = catalog(TrackerService.Simkl).watchlistRequest(anime, false, token)
        assertTrue(removal.url.toString().startsWith("https://api.simkl.com/sync/history/remove?client_id=id"))
        hasBody("""{"anime":[{"ids":{"simkl":7}}]}""", removal)

        val show = item(TrackerService.WeTrakr, DiscoverKind.Show, ids = arrayOf("tmdb" to "5", "imdb" to "tt5"))
        hasBody("""{"shows":[{"ids":{"imdb":"tt5","tmdb":5},"status":"planning"}]}""", catalog(TrackerService.WeTrakr).watchlistRequest(show, true, token))
        hasBody("""{"shows":[{"ids":{"imdb":"tt5","tmdb":5},"rating":9}]}""", catalog(TrackerService.WeTrakr).rateRequest(show, 9, token))
    }

    @Test
    fun seasons() {
        fun check(day: String, season: String, year: Int, next: String, nextYear: Int) = assertEquals((season to year) to (next to nextYear), TrackerCatalog.seasons(LocalDate.parse(day)))
        check("2026-12-28", "WINTER", 2027, "SPRING", 2027)
        check("2027-01-05", "WINTER", 2027, "SPRING", 2027)
        check("2027-08-01", "SUMMER", 2027, "FALL", 2027)
        check("2027-11-30", "FALL", 2027, "WINTER", 2028)
    }

    @Test
    fun minutes() = assertEquals(listOf(105, 55, 120, null, null), listOf("1h 45m", "55m", "2h", "", null).map(TrackerCatalog::minutes))

    @Test
    fun seriesTitles() = assertEquals(
        listOf("Mecha Garten", "Black Clover", "Fuchsfeuer", "Klingen", "Season 2", "Orbit Neun"),
        listOf("Mecha Garten Season 2", "Black Clover 2nd Season", "Fuchsfeuer: The Final Season Part 2", "Klingen II", "Season 2", "Orbit Neun").map(TitleMatcher::seriesTitle),
    )

    @Test
    fun serverTitles() {
        fun known(id: String, title: String, year: Int, type: String, ids: Map<String, String?> = emptyMap()) = JellyfinItem(id, title, type = type, productionYear = year, providerIds = ids)
        val server = TitleMatcher(
            listOf(
                known("film", "Nordlicht", 2025, "Movie", mapOf("Tmdb" to "5", "Imdb" to "")), known("alt", "Salzwind", 1990, "Movie"),
                known("serie", "Mecha Garten", 2024, "Series", mapOf("Tmdb" to "5")),
            ),
        )
        assertEquals("film", server.find(item(TrackerService.Trakt, title = "Northern Light", ids = arrayOf("tmdb" to "5")))?.id)
        // Dieselbe Nummer meint bei TMDB als Serie etwas anderes.
        assertEquals("serie", server.find(item(TrackerService.Trakt, DiscoverKind.Show, "Anders", ids = arrayOf("tmdb" to "5")))?.id)
        assertEquals("film", server.find(item(TrackerService.Trakt, title = "nordlicht!", year = 2026))?.id)
        assertNull(server.find(item(TrackerService.Trakt, title = "Salzwind", year = 2023)))
        assertEquals("serie", server.find(item(TrackerService.AniList, DiscoverKind.Anime, "Mecha Garten Season 2", 2026))?.id)
        assertNull(server.find(item(TrackerService.AniList, title = "Mecha Garten", year = 2024)))
    }

    @Test
    fun rows() {
        for (service in TrackerCatalog.services) {
            val rows = TrackerCatalog.rows(service)
            assertEquals(rows.size, rows.distinctBy { it.id }.size)
            assertTrue(rows.any { it.id == DiscoverRow.WATCHLIST && it.needsLogin })
            assertTrue(rows.count { !it.needsLogin } >= 5)
        }
        // Simkl verlangt seinen Namen über den eigenen Listen.
        assertTrue(TrackerCatalog.rows(TrackerService.Simkl).filter { it.id.startsWith("heute") || it.id.startsWith("monat") }.all { it.title.startsWith("Simkl") })
    }

    /** Die App merkt sich die Listen auf dem Gerät. */
    @Test
    fun pagesSurviveSaving() {
        val page = DiscoverPage(listOf(item(TrackerService.Trakt, ids = arrayOf("tmdb" to "5")).copy(date = 5, genres = listOf("Drama"))), 3, true)
        assertEquals(page, JellyfinJson.decodeFromString<DiscoverPage>(JellyfinJson.encodeToString(DiscoverPage.serializer(), page)))
    }
}
