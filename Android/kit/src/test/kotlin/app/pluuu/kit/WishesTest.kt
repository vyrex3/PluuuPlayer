package app.pluuu.kit

import java.io.IOException
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Seerr, Radarr und Sonarr. Dieselben Prüfungen gibt es in C# und Swift. */
class WishesTest {
    private class Answer(val status: Int, val text: String = "{}", val header: Pair<String, String>? = null)

    private val asked = mutableListOf<String>()

    private fun fake(answer: (Request, String?) -> Answer): OkHttpClient = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        synchronized(asked) { asked += "${request.method} ${request.url} ${request.header("X-Api-Key") ?: "-"} ${request.header("Cookie") ?: "-"}" }
        val found = answer(request, request.body?.let { body -> Buffer().also(body::writeTo).readUtf8() })
        if (found.status == 0) throw IOException("aus")
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(found.status).message("-").body(found.text.toResponseBody()).apply { found.header?.let { header(it.first, it.second) } }.build()
    }.build()

    private suspend fun problem(action: suspend () -> Any?): String = try {
        error("Kein Fehler: ${action()}")
    } catch (error: WishException) {
        error.message!!
    }

    @Test
    fun triesUsualAddresses() {
        fun first(input: String, port: Int) = WishServer.candidates(input, port).first()
        assertEquals("http://192.168.1.5:5055", first("192.168.1.5", 5055))
        assertEquals("http://nas:5055", first("nas:5055/requests", 5055))
        assertEquals("https://seerr.example.org", first("https://seerr.example.org/discover/movies?x=1", 5055))
        assertEquals("https://example.org/radarr", first("example.org/radarr/settings/general", 7878))
        assertEquals("http://nas.local:7878", first("nas.local", 7878))
        assertEquals("http://nas:8989", first("nas:8989/series/dark", 8989))
        for (input in listOf("mein server", " ", "ftp://a")) assertTrue(input, WishServer.candidates(input, 1).isEmpty())
    }

    @Test
    fun followsRedirectsWithoutTheKey() = runBlocking {
        val http = fake { request, _ -> if (request.url.scheme == "http") Answer(301, "", "Location" to "https://seerr.example.org/api/v1/settings/public") else Answer(200, """{"initialized":true}""") }
        assertEquals("https://seerr.example.org", SeerrClient.find("http://seerr.example.org", "geheim", http).address)
        assertTrue(asked.all { it.endsWith("- -") })
    }

    /** Beim Kopieren rutscht leicht ein fremdes Zeichen mit. OkHttp wirft dafür eine Ausnahme, an der die App abstürzte. */
    @Test
    fun refusesOddKeys() = runBlocking {
        for (key in listOf("schlüssel", "abc\ndef", "„abc“")) assertTrue(key, "Zeichen" in problem { SeerrClient("http://nas", key, null, fake { _, _ -> Answer(200) }).account() })
        assertTrue(asked.isEmpty())
    }

    @Test
    fun survivesOddAnswers() = runBlocking {
        fun client(text: String) = SeerrClient("http://nas", "k", null, fake { _, _ -> Answer(200, text) })
        assertTrue(client("""{"results":[1,null,"x",{"media":3},{"media":{"tmdbId":"a"}}]}""").requests().isEmpty())
        assertTrue(client("""{"results":[1,[],{"id":"x"}]}""").trending().items.isEmpty())
        // Steht ein Titel zweimal in einer Liste, stürzte die Ansicht darüber ab.
        assertEquals(1, client("""{"results":[{"id":1,"mediaType":"movie","title":"A"},{"id":1,"mediaType":"movie","title":"A"}]}""").trending().items.size)
        assertEquals(WishState.None, client("[1]").request(WishItem(tmdbId = 1, isMovie = true, title = "A")))
    }

    @Test
    fun saysWhatIsWrong() = runBlocking {
        assertTrue("antwortet kein Seerr" in problem { SeerrClient.find("nas:1", null, fake { _, _ -> Answer(0) }) })
        assertTrue("aber nicht Radarr" in problem { RadarrClient.find("nas:1", "k", fake { _, _ -> Answer(200, "<html>") }) })
        assertTrue("läuft Sonarr" in problem { RadarrClient("http://nas", "k", fake { _, _ -> Answer(200, """{"appName":"Sonarr","version":"4"}""") }).version() })
        assertTrue("läuft Radarr, nicht Sonarr" in problem { SonarrClient("http://nas", "k", fake { _, _ -> Answer(200, """{"appName":"Radarr","version":"6"}""") }).version() })
        assertTrue("in Sonarr unter" in problem { SonarrClient("http://nas", "k", fake { _, _ -> Answer(401, "") }).profiles() })
    }

    @Test
    fun signsInOverJellyfin() = runBlocking {
        val client = SeerrClient("http://nas:5055", http = fake { request, body ->
            when (request.url.encodedPath) {
                "/api/v1/auth/jellyfin/quickconnect/initiate" -> Answer(200, """{"code":"123456","secret":"s"}""")
                "/api/v1/auth/jellyfin/quickconnect/authenticate" -> Answer(if (body == """{"secret":"s"}""") 200 else 400, "{}", "Set-Cookie" to "connect.sid=s%3Aabc; Path=/; HttpOnly")
                else -> Answer(200, """{"id":1,"displayName":"Nela"}""")
            }
        })
        val (code, secret) = client.startQuickConnect()
        assertEquals("123456" to "s", code to secret)
        client.finishQuickConnect(secret)
        assertEquals("connect.sid=s%3Aabc" to "Nela", client.cookie to client.account())
        assertTrue(asked.last().endsWith("- connect.sid=s%3Aabc"))
    }

    private val series = """
        {"id":7,"mediaType":"tv","name":"Hafenviertel","originalName":"Harbor","firstAirDate":"2024-03-01","posterPath":"/p.jpg","backdropPath":null,"voteAverage":7.5,
         "seasons":[{"seasonNumber":0,"episodeCount":3},{"seasonNumber":1,"episodeCount":8},{"seasonNumber":2,"episodeCount":6},{"seasonNumber":3,"episodeCount":6}],
         "mediaInfo":{"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":1}],"requests":[{"id":5,"status":1,"seasons":[{"seasonNumber":2,"status":1}]}]}}
    """

    @Test
    fun readsTitles() {
        fun read(json: String, isMovie: Boolean? = null) = SeerrClient.read(Json.parseToJsonElement(json), isMovie)
        val show = read(series)!!
        assertEquals(WishItem(7, false, "Hafenviertel", "Harbor", 2024, "https://image.tmdb.org/t/p/w500/p.jpg", null, null, 7.5, WishState.Partly, null, null, show.seasons, 5), show)
        assertEquals(listOf(WishSeason(1, 8, WishState.Available), WishSeason(2, 6, WishState.Pending), WishSeason(3, 6, WishState.None)), show.seasons)
        assertTrue(show.isOpen)
        assertNull(read("""{"id":3,"mediaType":"person","name":"Theo"}"""))
        assertNull(read("""{"mediaType":"movie"}"""))
        // Einzelheiten kommen ohne „mediaType“.
        assertEquals(WishItem(9, true, "Nordlicht"), read("""{"id":9,"title":"Nordlicht","releaseDate":""}""", true))
    }

    @Test
    fun knowsTheState() {
        val cases = listOf(
            Triple(null, null, WishState.None), Triple(1, null, WishState.None), Triple(2, 1, WishState.Pending), Triple(3, 2, WishState.Searching), Triple(1, 3, WishState.Declined),
            Triple(3, 4, WishState.Failed), Triple(4, 2, WishState.Partly), Triple(5, 5, WishState.Available), Triple(7, null, WishState.None),
        )
        for ((media, request, expected) in cases) assertEquals("$media $request", expected, SeerrClient.stateOf(media, request, null))
        assertEquals(listOf(61, 1503, 0, null, null), listOf("01:00:01", "1.01:03:00", "00:00:00", "bald", null).map(::minutesOf))
    }

    @Test
    fun listsRequestsWithProgress() = runBlocking {
        val client = SeerrClient("http://nas", "k", http = fake { request, _ ->
            when (request.url.encodedPath) {
                "/api/v1/request" -> Answer(200, """
                    {"results":[{"id":1,"type":"movie","status":2,"requestedBy":{"displayName":"Theo"},"media":{"tmdbId":9,"status":3,"downloadStatus":[{"size":1000,"sizeLeft":250,"timeLeft":"00:09:30"}]}},
                                {"id":2,"type":"tv","status":1,"media":{"tmdbId":7,"status":2}},{"id":3,"type":"movie","status":2,"media":{"tmdbId":404,"status":3}}]}
                """)
                "/api/v1/movie/9" -> Answer(200, """{"id":9,"title":"Nordlicht"}""")
                "/api/v1/tv/7" -> Answer(200, series)
                else -> Answer(404)
            }
        })
        val found = client.requests()
        assertEquals(listOf("Nordlicht", "Hafenviertel"), found.map { it.title })
        assertEquals(WishItem(9, true, "Nordlicht", state = WishState.Loading, progress = 0.75, minutesLeft = 10, requestId = 1, by = "Theo"), found[0])
        assertEquals(WishState.Pending, found[1].state)
    }

    @Test
    fun wishes() = runBlocking {
        val sent = mutableListOf<String?>()
        var answer = Answer(201, """{"status":2,"media":{"status":3}}""")
        val client = SeerrClient("http://nas", "k", http = fake { _, body ->
            sent += body
            answer
        })
        val (movie, show) = WishItem(9, true, "Nordlicht") to WishItem(7, false, "Hafenviertel")
        assertEquals(WishState.Searching, client.request(movie))
        client.request(show)
        client.request(show, listOf(2, 3))
        assertEquals(listOf("""{"mediaType":"movie","mediaId":9}""", """{"mediaType":"tv","mediaId":7,"seasons":"all"}""", """{"mediaType":"tv","mediaId":7,"seasons":[2,3]}"""), sent.toList())
        for ((status, text, expected) in listOf(
            Triple(409, "{}", "schon gewünscht"), Triple(202, "{}", "schon alles da"), Triple(403, """{"message":"Movie Quota exceeded."}""", "Kontingent"), Triple(403, """{"message":"invalid csrf token"}""", "CSRF"),
            Triple(403, """{"error":"You do not have permission to access this endpoint"}""", "nicht mehr an"), Triple(403, """{"message":"You do not have permission to make movie requests."}""", "nichts wünschen"), Triple(500, "", "500"),
        )) {
            answer = Answer(status, text)
            val message = problem { client.request(movie) }
            assertTrue(message, expected in message)
        }
    }

    @Test
    fun addsToRadarr() = runBlocking {
        var sent: String? = null
        RadarrClient("http://nas/radarr", "k", fake { request, body ->
            when (request.method to request.url.encodedPath) {
                "GET" to "/radarr/api/v3/movie/lookup/tmdb" -> Answer(200, """{"title":"Nordlicht","tmdbId":9,"year":2025,"titleSlug":"9","images":[]}""")
                "POST" to "/radarr/api/v3/movie" -> Answer(201).also { sent = body }
                else -> Answer(404)
            }
        }).add(9, 4, "/filme")
        assertEquals(
            Json.parseToJsonElement("""{"title":"Nordlicht","tmdbId":9,"year":2025,"titleSlug":"9","images":[],"qualityProfileId":4,"rootFolderPath":"/filme","monitored":true,"minimumAvailability":"released","addOptions":{"searchForMovie":true,"monitor":"movieOnly"}}"""),
            Json.parseToJsonElement(sent!!),
        )
    }

    @Test
    fun readsRadarr() = runBlocking {
        val client = RadarrClient("http://nas", "k", fake { request, _ ->
            if (request.url.encodedPath == "/api/v3/queue") Answer(200, """{"records":[{"size":2000,"sizeleft":500,"timeleft":"01:00:01","status":"downloading","movie":{"id":3,"tmdbId":9,"title":"Nordlicht","images":[{"coverType":"poster","remoteUrl":"https://image.tmdb.org/x.jpg"}]}},{"size":1,"movie":null},{"size":0,"trackedDownloadStatus":"error","movie":{"id":4,"tmdbId":8,"title":"Salzwind"}}]}""")
            else Answer(200, """[{"tmdbId":9,"title":"Nordlicht","id":3,"hasFile":true,"ratings":{"tmdb":{"value":7.1}}},{"tmdbId":8,"title":"Salzwind","id":0},{"title":"Ohne Nummer"},{"tmdbId":5,"title":"Offen","id":6,"hasFile":false}]""")
        })
        val queue = client.queue()
        assertEquals(WishItem(9, true, "Nordlicht", poster = "https://image.tmdb.org/x.jpg", state = WishState.Loading, progress = 0.75, minutesLeft = 61), queue[0])
        assertEquals(2 to WishItem(8, true, "Salzwind", state = WishState.Failed), queue.size to queue[1])
        assertEquals(listOf(WishState.Available, WishState.None, WishState.Searching), client.search("nord").map { it.state })
        assertTrue(asked.last(), asked.last() == "GET http://nas/api/v3/movie/lookup?term=nord k -")
        assertFalse(queue[0].isOpen)
    }

    // Sonarr

    private val newShow = """{"title":"Harbor","tvdbId":70,"tmdbId":7,"year":2024,"monitored":true,"genres":["Drama"],"seasons":[{"seasonNumber":0,"monitored":false},{"seasonNumber":1,"monitored":true},{"seasonNumber":2,"monitored":true}]}"""
    private val oldShow = """
        {"id":3,"title":"Harbor","tvdbId":70,"tmdbId":7,"monitored":true,"path":"/serien/Harbor","qualityProfileId":1,"seasons":[{"seasonNumber":0,"monitored":false},
         {"seasonNumber":1,"monitored":true,"statistics":{"episodeFileCount":8,"totalEpisodeCount":8}},{"seasonNumber":2,"monitored":true,"statistics":{"episodeFileCount":2,"totalEpisodeCount":6}},
         {"seasonNumber":3,"monitored":false,"statistics":{"episodeFileCount":0,"totalEpisodeCount":6}},{"seasonNumber":4,"monitored":true,"statistics":{"episodeFileCount":0,"totalEpisodeCount":0}}]}
    """

    private fun sonarr(vararg answers: Pair<String, String>): Pair<SonarrClient, MutableList<Pair<String, JsonObject>>> {
        val sent = mutableListOf<Pair<String, JsonObject>>()
        return SonarrClient("http://nas/sonarr", "k", fake { request, body ->
            val path = request.url.toString().removePrefix("http://nas/sonarr/api/v3")
            if (request.method == "GET") Answer(200, answers.toMap()[path] ?: "[]") else Answer(201).also { sent += "${request.method} $path" to Json.parseToJsonElement(body!!).jsonObject }
        }) to sent
    }

    private fun JsonObject.value(name: String) = this[name]?.jsonPrimitive?.content
    private fun seasons(show: JsonObject) = show["seasons"]!!.jsonArray.joinToString(" ") { it.jsonObject.value("seasonNumber") + if (it.jsonObject.value("monitored") == "true") "+" else "-" }

    @Test
    fun addsToSonarr() = runBlocking {
        val item = WishItem(7, false, "Hafenviertel")
        val (client, sent) = sonarr("/series/lookup?term=tmdb:7" to "[$newShow]")
        client.add(item, null, 4, "/serien", "/anime")
        client.add(item, listOf(2), 4, "/serien", "/anime")
        assertEquals(listOf("POST /series", "POST /series"), sent.map { it.first })
        val (all, one) = sent.map { it.second }
        assertEquals(listOf("0- 1+ 2+", "0- 1- 2+", "all", "none"), listOf(seasons(all), seasons(one), all.value("monitorNewItems"), one.value("monitorNewItems")))
        assertEquals(listOf("4", "/serien", "70", "true", null), listOf("qualityProfileId", "rootFolderPath", "tvdbId", "monitored", "seriesType").map { all.value(it) })
        assertEquals("""{"searchForMissingEpisodes":true}""", all["addOptions"].toString())
        assertTrue("zählt die Staffeln" in problem { client.add(item, listOf(9), 4, "/serien") })
    }

    @Test
    fun animeGetsItsOwnFolder() = runBlocking {
        val (client, sent) = sonarr("/series/lookup?term=tvdb:70" to "[${newShow.replace("Drama", "Anime")}]")
        val item = WishItem(0, false, "Harbor", tvdbId = 70)
        client.add(item, null, 1, "/serien", "/anime")
        client.add(item, null, 1, "/serien", null)
        assertEquals(listOf("/anime" to "anime", "/serien" to "anime"), sent.map { it.second.value("rootFolderPath") to it.second.value("seriesType") })
    }

    /** Steht die Serie schon in Sonarr, kommen nur Staffeln dazu. Abgeschaltete Folgen darin gehen wieder an. */
    @Test
    fun addsSeasonsToAKnownShow() = runBlocking {
        val (client, sent) = sonarr(
            "/series?tvdbId=70" to "[$oldShow]",
            "/episode?seriesId=3" to """[{"id":21,"seasonNumber":2,"hasFile":true,"monitored":false},{"id":22,"seasonNumber":2,"hasFile":false,"monitored":false},{"id":23,"seasonNumber":2,"hasFile":false,"monitored":true},{"id":11,"seasonNumber":1,"hasFile":false,"monitored":false}]""",
        )
        val item = WishItem(7, false, "Hafenviertel", tvdbId = 70)
        client.add(item, listOf(2), 4, "/serien")
        assertEquals(listOf("PUT /series/3", "PUT /episode/monitor", "POST /command"), sent.map { it.first })
        assertEquals(listOf("0- 1+ 2+ 3- 4+", "1", "/serien/Harbor"), listOf(seasons(sent[0].second), sent[0].second.value("qualityProfileId"), sent[0].second.value("path")))
        assertEquals("""{"episodeIds":[22],"monitored":true}""" to """{"name":"MissingEpisodeSearch","seriesId":3}""", sent[1].second.toString() to sent[2].second.toString())
        sent.clear()
        client.add(item, null, 4, "/serien")
        assertEquals("0- 1+ 2+ 3+ 4+", seasons(sent[0].second))
    }

    @Test
    fun readsSonarr() = runBlocking {
        val (client, _) = sonarr(
            "/series/lookup?term=harbor" to """[{"id":3,"title":"Harbor","tvdbId":70},{"title":"Neu","tvdbId":71,"tmdbId":0,"ratings":{"value":8.1},"remotePoster":"https://a.example/p.jpg","seasons":[{"seasonNumber":1,"monitored":true}]},{"title":"Ohne Nummer"}]""",
            "/series/3" to oldShow,
            "/queue?page=1&pageSize=200&includeSeries=true" to """
                {"records":[{"id":1,"downloadId":"A","size":4000,"sizeleft":1000,"timeleft":"00:05:00","status":"downloading","series":$oldShow},{"id":2,"downloadId":"A","size":4000,"sizeleft":1000,"timeleft":"00:05:00","status":"downloading","series":$oldShow},
                            {"id":3,"downloadId":"B","size":4000,"sizeleft":3000,"timeleft":"00:20:00","status":"downloading","series":$oldShow},{"id":4,"downloadId":"C","size":9000,"sizeleft":9000,"status":"failed","series":$oldShow},
                            {"id":5,"trackedDownloadStatus":"error","size":10,"sizeleft":10,"series":{"id":9,"title":"Klemmt","tvdbId":90}},{"id":6}]}
            """,
        )
        val found = client.search("harbor")
        assertEquals(listOf("serie-7" to WishState.Partly, "serie-tvdb-71" to WishState.None), found.map { it.key to it.state })
        assertEquals(listOf(WishSeason(1, 8, WishState.Available), WishSeason(2, 6, WishState.Partly), WishSeason(3, 6, WishState.None), WishSeason(4, 0, WishState.Searching)), found[0].seasons)
        assertEquals(WishItem(0, false, "Neu", poster = "https://a.example/p.jpg", rating = 8.1, seasons = listOf(WishSeason(1, 0, WishState.None)), tvdbId = 71), found[1])
        val queue = client.queue()
        assertEquals(listOf(listOf("serie-7", WishState.Loading, 0.5, 20), listOf("serie-tvdb-90", WishState.Failed, null, null)), queue.map { listOf(it.key, it.state, it.progress, it.minutesLeft) })
        assertTrue(queue[0].matches(WishItem(0, false, "", tvdbId = 70)) && !queue[0].matches(WishItem(8, false, "")) && !queue[0].matches(WishItem(7, true, "")))
    }

    /** Kennt Sonarr die Nummer bei TMDB nicht, sucht es nach dem Namen. Ein fremder Titel darf dabei nicht durchrutschen. */
    @Test
    fun findsShowsByName() = runBlocking {
        val (client, _) = sonarr("/series/lookup?term=Harbor" to """[{"title":"Harbor","tvdbId":69,"tmdbId":5,"year":2024},{"title":"Harbor","tvdbId":70,"year":2024},{"title":"Harbor","tvdbId":71,"year":1999}]""")
        val item = WishItem(7, false, "Hafenviertel", "Harbor", 2024)
        assertEquals(70, client.show(item)?.tvdbId)
        assertNull(client.show(item.copy(year = 2010)))
    }

    @Test
    fun knowsWhatIsStillOpen() {
        fun show(state: WishState, vararg seasons: WishState) = WishItem(1, false, "", state = state, seasons = seasons.mapIndexed { index, season -> WishSeason(index + 1, 8, season) })
        assertTrue(show(WishState.Searching, WishState.Searching, WishState.None).isOpen)
        assertFalse(show(WishState.Searching, WishState.Searching, WishState.Available).isOpen)
        assertFalse(show(WishState.Available, WishState.Available, WishState.None).isOpen)
        assertTrue(show(WishState.Partly).isOpen)
        assertFalse(show(WishState.Partly).copy(isMovie = true).isOpen)
    }
}
