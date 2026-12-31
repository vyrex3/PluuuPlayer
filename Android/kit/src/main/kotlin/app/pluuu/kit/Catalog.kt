package app.pluuu.kit

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Ein Titel aus dem Katalog der Servererweiterung. Er muss noch nicht in Jellyfin stehen. */
@Serializable
data class CatalogItem(
    val type: String, val tmdbId: Int, val tvdbId: Int? = null, val title: String, val originalTitle: String? = null, val year: Int? = null, val poster: String? = null, val backdrop: String? = null,
    val overview: String? = null, val rating: Double? = null, val isAnime: Boolean = false,
    /** „checked“: steht geprüft in Jellyfin. „unchecked“: steht dort nur als Vorschlag. null: noch gar nicht. */
    val library: String? = null,
    /** Kennung in Jellyfin, falls der Titel dort steht. */
    val itemId: String? = null,
    // Nur auf der Seite des Titels. Die Laufzeit steht in Minuten.
    val age: Int? = null, val runtime: Int? = null, val trailer: String? = null, val genres: List<String> = emptyList(), val cast: List<CatalogPerson> = emptyList(),
    val seasons: List<CatalogSeason> = emptyList(), val similar: List<CatalogItem> = emptyList(),
) {
    val key: String get() = "$type-$tmdbId"
    val isMovie: Boolean get() = type == "movie"
}

@Serializable
data class CatalogPerson(val name: String? = null, val role: String? = null, val picture: String? = null)

@Serializable
data class CatalogSeason(val number: Int, val episodes: Int = 0) {
    val title: String get() = if (number == 0) "Extras" else "Staffel $number"
}

@Serializable
data class CatalogEpisode(
    val season: Int, val episode: Int, val title: String? = null, val overview: String? = null, val date: String? = null, val picture: String? = null, val rating: Double? = null,
) {
    /** Noch nicht ausgestrahlt. Die Zeitangaben sind immer Jahr, Monat, Tag und lassen sich deshalb als Text vergleichen. */
    fun isUpcoming(today: String): Boolean = date != null && date.take(10) > today
}

@Serializable
data class CatalogRow(val id: String, val title: String)

@Serializable
data class CatalogPlace(val season: Int, val episode: Int)

@Serializable
data class CatalogPage(val items: List<CatalogItem> = emptyList(), val hasMore: Boolean = false, val episode: CatalogPlace? = null)

/** Was abgespielt werden soll. Bei Serien immer genau eine Folge. */
@Serializable
data class CatalogTarget(val type: String, val tmdbId: Int, val tvdbId: Int? = null, val season: Int? = null, val episode: Int? = null)

/**
 * @param status queued, searching, checking, ready oder failed.
 * @param retryAfter So viele Sekunden bis zur nächsten Frage, nach einem Misserfolg bis zur nächsten Suche.
 */
@Serializable
data class CatalogAnswer(val status: String, val requestId: String? = null, val itemId: String? = null, val isChecked: Boolean = false, val code: String? = null, val retryAfter: Int? = null) {
    /** Nur, was der Server wirklich meldet. */
    val text: String
        get() = when (status) {
            "searching" -> "Suche passende Quelle …"
            "checking" -> "Prüfe verfügbare Dateien …"
            "ready" -> "Bereite Wiedergabe vor …"
            else -> "Einen Moment …"
        }
}

/** @param code Fester Name des Fehlers, wie ihn die Erweiterung nennt. */
class CatalogException(val code: String, val retryAfter: Int? = null) : Exception(describe(code, retryAfter)) {
    companion object {
        fun describe(code: String, retryAfter: Int? = null): String = when (code) {
            "login" -> "Deine Anmeldung bei Jellyfin gilt nicht mehr. Melde dich bitte neu an."
            "forbidden" -> "Dein Benutzer darf diesen Titel auf dem Server nicht sehen."
            "unknown" -> "Zu diesem Titel ist nichts bekannt."
            "noSource" -> "Zurzeit gibt es keine passende deutsche Quelle." + later(retryAfter)
            "timeout" -> "Die Suche hat zu lange gedauert." + later(retryAfter)
            "unavailable" -> "Die Quelle ist gerade nicht verfügbar. Versuch es später noch einmal."
            "notAired" -> "Das ist noch nicht erschienen."
            "mapping" -> "Der Server konnte diese Folge nicht eindeutig zuordnen."
            "limit" -> "Zugriffslimit erreicht." + later(retryAfter)
            "setup" -> "In Radarr oder Sonarr fehlt noch ein Ordner oder ein Qualitätsprofil."
            "offline" -> "Die Servererweiterung antwortet nicht. Ist sie auf deinem Server installiert und gestartet?"
            "missing" -> "Auf diesem Server läuft die Erweiterung „Pluuu Entdecken“ nicht."
            "upstream" -> "Der Katalog auf dem Server antwortet gerade nicht."
            else -> "Auf dem Server ist etwas schiefgegangen."
        }

        private fun later(seconds: Int?) = when {
            seconds == null || seconds <= 0 -> " Versuch es später noch einmal."
            seconds < 90 -> " Versuch es in $seconds Sekunden noch einmal."
            seconds < 5400 -> " Versuch es in etwa ${(seconds + 59) / 60} Minuten noch einmal."
            else -> " Versuch es in etwa ${(seconds + 3599) / 3600} Stunden noch einmal."
        }
    }
}

/**
 * Spricht mit der Servererweiterung „Pluuu Entdecken“, mit derselben Anmeldung wie bei Jellyfin.
 * @param address Leer: derselbe Rechner wie Jellyfin mit dem üblichen Anschluss.
 */
class CatalogClient(client: JellyfinClient, address: String? = null, http: OkHttpClient = strict) {
    @Serializable
    private data class Capabilities(val name: String? = null)

    @Serializable
    private data class Rows(val rows: List<CatalogRow> = emptyList())

    @Serializable
    private data class Episodes(val episodes: List<CatalogEpisode> = emptyList())

    @Serializable
    private data class Failure(val code: String? = null)

    val address: HttpUrl = locate(client.baseUrl, address) ?: throw CatalogException("missing")
    private val authorization = client.authorizationHeader
    private val http = http

    suspend fun check() {
        if (send<Capabilities>("GET", "capabilities").name != "pluuu-entdecken") throw CatalogException("missing")
    }

    suspend fun rows(): List<CatalogRow> = send<Rows>("GET", "discover").rows
    suspend fun row(id: String, page: Int = 1): CatalogPage = send("GET", "discover/$id", listOf("page" to "$page"))
    suspend fun search(term: String, page: Int = 1): CatalogPage = send("GET", "search", listOf("query" to term, "page" to "$page"))
    suspend fun details(item: CatalogItem): CatalogItem = send("GET", "${if (item.isMovie) "movie" else "tv"}/${item.tmdbId}")
    suspend fun episodes(tmdbId: Int, season: Int): List<CatalogEpisode> = send<Episodes>("GET", "tv/$tmdbId/season/$season").episodes
    suspend fun resolve(target: CatalogTarget): CatalogAnswer = send("POST", "resolve", body = json.encodeToString(CatalogTarget.serializer(), target))
    suspend fun status(requestId: String): CatalogAnswer = send("GET", "resolve/$requestId")
    suspend fun cancel(requestId: String) {
        send<Failure>("DELETE", "resolve/$requestId")
    }

    private suspend inline fun <reified T> send(method: String, path: String, query: Query = emptyList(), body: String? = null): T = try {
        json.decodeFromString<T>(perform(method, path, query, body))
    } catch (_: SerializationException) {
        throw CatalogException("missing")
    }

    private suspend fun perform(method: String, path: String, query: Query, body: String?): String {
        val url = address.newBuilder().addPathSegments("api/v1/$path").apply { query.forEach { (name, value) -> addQueryParameter(name, value) } }.build()
        val request = Request.Builder().url(url).header("Authorization", authorization).header("Accept", "application/json").method(method, body?.toRequestBody(JellyfinClient.jsonType)).build()
        val (status, wait, text) = try {
            val response = http.newCall(request).await()
            Triple(response.code, response.header("Retry-After")?.toIntOrNull(), response.text())
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw CatalogException("offline")
        }
        if (status in 200..299) return text
        val code = try {
            json.decodeFromString<Failure>(text).code
        } catch (_: SerializationException) {
            null
        }
        throw CatalogException(code ?: "missing", wait)
    }

    companion object {
        const val PORT = 8790
        private val json = Json {
            ignoreUnknownKeys = true
            coerceInputValues = true
        }

        /** Das Token darf nur an den eigenen Server. Deshalb keine Weiterleitungen. */
        private val strict: OkHttpClient = SharedHttp.newBuilder().followRedirects(false).followSslRedirects(false).readTimeout(40, TimeUnit.SECONDS).build()

        /** Nur derselbe Rechner wie Jellyfin, und nie unverschlüsselt, wenn Jellyfin verschlüsselt ist. Sonst käme das Token zu Fremden. */
        fun locate(server: String, address: String?): HttpUrl? {
            val own = server.toHttpUrlOrNull() ?: return null
            var text = address.orEmpty().trim().trimEnd('/')
            if (text.isEmpty()) return HttpUrl.Builder().scheme(own.scheme).host(own.host).port(PORT).build()
            if ("://" !in text) text = "${own.scheme}://$text"
            return text.toHttpUrlOrNull()?.takeIf { it.host == own.host && it.username.isEmpty() && (it.isHttps || !own.isHttps) }
        }
    }
}
