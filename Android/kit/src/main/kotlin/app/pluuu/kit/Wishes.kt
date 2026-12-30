package app.pluuu.kit

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.math.ceil
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Wo ein gewünschter Titel gerade steht. */
enum class WishState { None, Pending, Declined, Failed, Searching, Loading, Partly, Available }

/** @param episodes 0, wenn der Dienst es noch nicht weiß. */
data class WishSeason(val number: Int, val episodes: Int, val state: WishState) {
    /** Lässt sich noch wünschen. */
    val isOpen: Boolean get() = state == WishState.None || state == WishState.Declined || state == WishState.Partly
}

/**
 * Ein Film oder eine Serie aus Seerr, Radarr oder Sonarr. Erkannt wird er überall an seiner Nummer bei TMDB.
 * @param tmdbId 0, wenn Sonarr zu einer Serie nur die Nummer bei TheTVDB kennt.
 */
data class WishItem(
    val tmdbId: Int, val isMovie: Boolean, val title: String, val otherTitle: String? = null, val year: Int? = null, val poster: String? = null, val backdrop: String? = null, val overview: String? = null,
    /** Von 0 bis 10. */
    val rating: Double? = null, val state: WishState = WishState.None,
    /** Wie viel schon geladen ist, von 0 bis 1. */
    val progress: Double? = null,
    /** Restzeit des Downloads in Minuten. */
    val minutesLeft: Int? = null, val seasons: List<WishSeason> = emptyList(),
    /** Nummer der Anfrage bei Seerr, um sie zurückzunehmen. */
    val requestId: Int? = null,
    /** Wer es sich gewünscht hat. */
    val by: String? = null,
    /** Nur bei Serien. Danach sortiert Sonarr. */
    val tvdbId: Int? = null,
) {
    val key: String get() = if (isMovie) "film-$tmdbId" else if (tmdbId > 0) "serie-$tmdbId" else "serie-tvdb-$tvdbId"

    /** Lässt sich noch wünschen. Bei Serien fehlen vielleicht nur einzelne Staffeln. */
    val isOpen: Boolean get() = state == WishState.None || state == WishState.Declined || !isMovie && (state == WishState.Partly || state != WishState.Available && seasons.any { it.isOpen })

    /** Derselbe Titel, auch wenn einer der Dienste nur die Nummer bei TheTVDB kennt. */
    fun matches(other: WishItem): Boolean = key == other.key || !isMovie && !other.isMovie && (tvdbId ?: 0) > 0 && tvdbId == other.tvdbId
}

data class WishPage(val items: List<WishItem>, val hasMore: Boolean)

/**
 * Meldung, die der Nutzer so lesen kann.
 * @param needsLogin Die Anmeldung gilt nicht mehr.
 */
class WishException(message: String, val needsLogin: Boolean = false) : Exception(message)

// Lesen, ohne über unerwartete Antworten zu stolpern

private operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.get(name)
private fun JsonElement?.text(name: String): String? = (this[name] as? JsonPrimitive)?.takeIf { it.isString && it.content.isNotEmpty() }?.content
private fun JsonElement?.number(name: String): Double? = (this[name] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
private fun JsonElement?.whole(name: String): Int? = number(name)?.takeIf { it < Int.MAX_VALUE && it > Int.MIN_VALUE }?.toInt()
private fun JsonElement?.flag(name: String): Boolean = (this[name] as? JsonPrimitive)?.booleanOrNull == true
private fun JsonElement?.list(name: String): List<JsonElement> = (this[name] as? JsonArray).orEmpty()
private fun yearOf(date: String?): Int? = date?.take(4)?.toIntOrNull()?.takeIf { it > 1800 }

/** „1.02:03:04“ oder „02:03:04“ in Minuten. */
internal fun minutesOf(time: String?): Int? {
    val match = Regex("(?:(\\d+)\\.)?(\\d+):(\\d+):(\\d+)(?:\\.\\d+)?").matchEntire(time ?: return null) ?: return null
    val (days, hours, minutes, seconds) = match.destructured
    return ceil(((days.toIntOrNull() ?: 0) * 86_400 + hours.toInt() * 3600 + minutes.toInt() * 60 + seconds.toInt()) / 60.0).toInt()
}

/** Findet den Dienst hinter einer eingetippten Adresse und spricht mit ihm. */
internal class WishServer(address: String, val key: String?, var cookie: String?, http: OkHttpClient?) {
    val address = address.trimEnd('/')
    private val http = http ?: shared

    suspend fun send(method: String, path: String, body: JsonElement? = null): Pair<JsonElement?, Int> {
        if (key?.any { it !in '!'..'~' } == true) throw WishException("Im Schlüssel steht ein Zeichen, das dort nicht hingehört. Kopiere ihn noch einmal.")
        val request = Request.Builder().url(address + path).header("Accept", "application/json")
        val login = cookie
        if (key != null) request.header("X-Api-Key", key) else if (login != null) request.header("Cookie", login)
        request.method(method, (body?.toString() ?: if (method == "POST") "" else null)?.toRequestBody("application/json; charset=utf-8".toMediaType()))
        try {
            val response = http.newCall(request.build()).await()
            if (key == null) response.headers("Set-Cookie").firstOrNull { it.startsWith("connect.sid=") }?.let { cookie = it.substringBefore(';') }
            val status = response.code
            return parsed(response.text()) to status
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw WishException("${address.toHttpUrlOrNull()?.host} antwortet gerade nicht.")
        }
    }

    companion object {
        // Zugangsdaten gehen nur an die geprüfte Adresse. Deshalb folgt die App keiner Weiterleitung von selbst.
        val shared: OkHttpClient = SharedHttp.newBuilder().followRedirects(false).followSslRedirects(false).callTimeout(30, TimeUnit.SECONDS).build()
        private val browserPath = Regex("/(login|setup|settings|requests|issues|users|discover|movies?|tv|series|profile|calendar|activity|wanted|system|add|queue)(/.*)?$", RegexOption.IGNORE_CASE)
        private val numbers = Regex("[0-9.]+")

        private fun parsed(text: String): JsonElement? = try {
            Json.parseToJsonElement(text)
        } catch (_: SerializationException) {
            null
        }

        /**
         * Macht aus einer Eingabe wie „192.168.1.5“ die Adressen, die der Reihe nach probiert werden.
         * @param port Üblicher Anschluss des Dienstes, falls keiner dabeisteht.
         */
        fun candidates(input: String, port: Int): List<String> {
            var text = input.trim().substringBefore('?').substringBefore('#').trimEnd('/')
            val start = text.indexOf("://")
            // Aus dem Browser kopierte Adressen enden oft auf einer Seite des Dienstes.
            val slash = text.indexOf('/', if (start < 0) 0 else start + 3)
            if (slash > 0) text = text.take(slash) + browserPath.replace(text.substring(slash), "").trimEnd('/')
            if (text.isEmpty() || ' ' in text) return emptyList()
            val host = text.substringBefore('/')
            val path = if (start < 0 && '/' in text) "/" + text.substringAfter('/') else ""
            val addresses = when {
                start >= 0 -> listOf(text)
                ':' in host -> listOf("http://$text", "https://$text")
                numbers.matches(host) || '.' !in host || host.endsWith(".local", ignoreCase = true) -> listOf("http://$host:$port$path", "http://$text", "https://$text")
                else -> listOf("https://$text", "http://$host:$port$path", "http://$text")
            }
            return addresses.filter { it.toHttpUrlOrNull() != null }
        }

        /** Probiert die Adressen durch, noch ohne Schlüssel. Liefert die Adresse nach allen Weiterleitungen. */
        suspend fun find(input: String, port: Int, path: String, name: String, http: OkHttpClient?, isRight: (JsonElement?) -> Boolean): String {
            val candidates = candidates(input, port).ifEmpty { throw WishException("Das ist keine gültige Adresse.") }
            val quick = (http ?: shared).newBuilder().followRedirects(false).followSslRedirects(false).callTimeout(8, TimeUnit.SECONDS).build()
            var hasAnswered = false
            for (candidate in candidates) try {
                var url = (candidate + path).toHttpUrlOrNull() ?: continue
                for (step in 0 until 4) {
                    val response = quick.newCall(Request.Builder().url(url).build()).await()
                    val next = response.header("Location")?.takeIf { response.code in 300..399 }?.let(url::resolve)
                    val status = response.code
                    val text = response.text()
                    if (next != null) {
                        url = next
                        continue
                    }
                    hasAnswered = true
                    if (status !in 200..299 || !isRight(parsed(text))) break
                    val found = url.newBuilder().query(null).build().toString()
                    return if (found.endsWith(path, ignoreCase = true)) found.dropLast(path.length) else candidate
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: IOException) {
            }
            throw WishException(
                if (hasAnswered) "Unter dieser Adresse antwortet etwas, aber nicht $name."
                else "Unter dieser Adresse antwortet kein $name. Ist dein Gerät im selben Netz, oder ist $name von außen erreichbar?",
            )
        }
    }
}

/** Seerr, auch Jellyseerr und Overseerr: Wünsche für Filme und Serien. */
class SeerrClient(address: String, key: String? = null, cookie: String? = null, http: OkHttpClient? = null) {
    private val server = WishServer(address, key, cookie, http)
    val address: String get() = server.address
    val key: String? get() = server.key

    /** Sitzung nach der Anmeldung über Jellyfin. */
    val cookie: String? get() = server.cookie

    // Anmelden über Jellyfin. Die App bestätigt den Code selbst, denn sie ist dort schon angemeldet.

    /** @return Code und Geheimnis. */
    suspend fun startQuickConnect(): Pair<String, String> {
        val (json, status) = server.send("POST", "/api/v1/auth/jellyfin/quickconnect/initiate")
        val (code, secret) = json.text("code") to json.text("secret")
        if (code != null && secret != null) return code to secret
        throw WishException(if (status == 404) "Dieses Seerr ist zu alt für die Anmeldung über Jellyfin. Nimm den API-Schlüssel." else "Dieses Seerr nimmt keine Anmeldung über Jellyfin an. Nimm den API-Schlüssel.")
    }

    suspend fun finishQuickConnect(secret: String) {
        val (_, status) = server.send("POST", "/api/v1/auth/jellyfin/quickconnect/authenticate", buildJsonObject { put("secret", secret) })
        if (status != 200 || cookie == null)
            throw WishException(if (status == 403) "Seerr lässt dein Jellyfin-Konto nicht hinein. Der Verwalter muss dich dort erst eintragen." else "Die Anmeldung bei Seerr hat nicht geklappt.")
    }

    /** Name des Kontos. Zeigt zugleich, ob die Anmeldung noch gilt. */
    suspend fun account(): String {
        val json = check(server.send("GET", "/api/v1/auth/me"))
        return json.text("displayName") ?: json.text("jellyfinUsername") ?: json.text("username") ?: "Seerr"
    }

    // Listen

    suspend fun trending(page: Int = 1) = page("/api/v1/discover/trending?", page, null)
    suspend fun movies(page: Int = 1) = page("/api/v1/discover/movies?", page, true)
    suspend fun shows(page: Int = 1) = page("/api/v1/discover/tv?", page, false)
    suspend fun upcoming(page: Int = 1) = page("/api/v1/discover/movies/upcoming?", page, true)
    suspend fun search(term: String, page: Int = 1) = page("/api/v1/search?query=${encoded(term)}&", page, null)

    private suspend fun page(path: String, page: Int, isMovie: Boolean?): WishPage {
        val json = check(server.send("GET", "${path}page=$page&language=de"))
        return WishPage(json.list("results").mapNotNull { read(it, isMovie) }.distinctBy { it.key }, page < (json.whole("totalPages") ?: 1))
    }

    /** Alles zu einem Titel, bei Serien auch die Staffeln. */
    suspend fun details(item: WishItem): WishItem = read(check(server.send("GET", "/api/v1/${if (item.isMovie) "movie" else "tv"}/${item.tmdbId}?language=de")), item.isMovie) ?: item

    /** Die letzten Wünsche. Seerr nennt nur Nummern, Titel und Bild kommen einzeln dazu. */
    suspend fun requests(count: Int = 20, known: Map<String, WishItem> = emptyMap()): List<WishItem> = coroutineScope {
        val json = check(server.send("GET", "/api/v1/request?take=$count&skip=0&sort=added"))
        json.list("results").map { entry ->
            async {
                val media = entry["media"]
                val id = media.whole("tmdbId") ?: return@async null
                val bare = WishItem(id, (entry.text("type") ?: media.text("mediaType")) == "movie", "")
                val item = known[bare.key] ?: try {
                    details(bare)
                } catch (error: WishException) {
                    if (error.needsLogin) throw error
                    return@async null
                }
                val (progress, minutes) = loaded(media)
                item.copy(state = stateOf(media.whole("status"), entry.whole("status"), media), progress = progress, minutesLeft = minutes, requestId = entry.whole("id"), by = entry["requestedBy"].text("displayName"))
            }
        }.awaitAll().filterNotNull().filter { it.title.isNotEmpty() }.distinctBy { it.key }
    }

    // Wünschen

    /**
     * @param seasons Nur bei Serien. null: alle, die noch fehlen.
     * @return Der neue Stand.
     */
    suspend fun request(item: WishItem, seasons: List<Int>? = null): WishState {
        val body = buildJsonObject {
            put("mediaType", if (item.isMovie) "movie" else "tv")
            put("mediaId", item.tmdbId)
            if (!item.isMovie) put("seasons", seasons?.let { list -> JsonArray(list.map { JsonPrimitive(it) }) } ?: JsonPrimitive("all"))
        }
        val (json, status) = server.send("POST", "/api/v1/request", body)
        val reason = json.text("message") ?: json.text("error") ?: ""
        if (status == 202) throw WishException("Davon ist schon alles da oder gewünscht.")
        if (status == 409) throw WishException("Das ist schon gewünscht.")
        if (status == 403 && reason.contains("quota", ignoreCase = true)) throw WishException("Du hast dein Kontingent bei Seerr für diese Zeit aufgebraucht.")
        if (status == 403 && reason.contains("csrf", ignoreCase = true)) throw WishException("In deinem Seerr ist der CSRF-Schutz eingeschaltet. Damit können andere Apps nichts wünschen.")
        if (status == 403 && reason.isNotEmpty() && "endpoint" !in reason) throw WishException("Dein Konto darf sich bei Seerr nichts wünschen. Der Verwalter kann das dort freischalten.")
        check(json to status)
        return stateOf(json["media"].whole("status"), json.whole("status"), json["media"])
    }

    suspend fun withdraw(requestId: Int) {
        val answer = server.send("DELETE", "/api/v1/request/$requestId")
        if (answer.second !in setOf(200, 204, 404)) check(answer)
    }

    private fun check(answer: Pair<JsonElement?, Int>): JsonElement? = when (answer.second) {
        in 200..299 -> answer.first
        401, 403 -> throw WishException("Seerr nimmt die Anmeldung nicht mehr an. Verbinde es neu.", needsLogin = true)
        else -> throw WishException("Seerr meldet einen Fehler (${answer.second}).")
    }

    companion object {
        suspend fun find(input: String, key: String? = null, http: OkHttpClient? = null) =
            SeerrClient(WishServer.find(input, 5055, "/api/v1/settings/public", "Seerr", http) { it["initialized"] != null }, key, null, http)

        internal fun read(json: JsonElement?, isMovie: Boolean?): WishItem? {
            val kind = json.text("mediaType")
            val id = json.whole("id") ?: return null
            if (kind == "person" || kind == "collection" || kind == null && isMovie == null) return null
            val movie = if (kind == null) isMovie == true else kind == "movie"
            val title = json.text(if (movie) "title" else "name") ?: return null
            val info = json["mediaInfo"]
            val (progress, minutes) = loaded(info)
            // Was schon gewünscht ist, steht einmal am Titel und einmal an der Anfrage.
            val known = mutableMapOf<Int, WishState>()
            val requests = info.list("requests").filter { it.whole("status") != 3 }
            for (request in requests) for (season in request.list("seasons")) season.whole("seasonNumber")?.let { known[it] = stateOf(null, request.whole("status"), null) }
            for (season in info.list("seasons")) stateOf(season.whole("status"), null, null).takeIf { it != WishState.None }?.let { state -> season.whole("seasonNumber")?.let { known[it] = state } }
            return WishItem(
                id, movie, title, json.text(if (movie) "originalTitle" else "originalName")?.takeIf { it != title }, yearOf(json.text(if (movie) "releaseDate" else "firstAirDate")),
                picture(json, "posterPath", "w500"), picture(json, "backdropPath", "w1280"), json.text("overview"), json.number("voteAverage")?.takeIf { it > 0 }, stateOf(info.whole("status"), null, info), progress, minutes,
                json.list("seasons").mapNotNull { season -> season.whole("seasonNumber")?.takeIf { it > 0 }?.let { WishSeason(it, season.whole("episodeCount") ?: 0, known[it] ?: WishState.None) } },
                requests.singleOrNull()?.whole("id"), tvdbId = if (movie) null else json["externalIds"].whole("tvdbId") ?: info.whole("tvdbId"),
            )
        }

        private fun picture(json: JsonElement?, name: String, size: String) = json.text(name)?.takeIf { it.startsWith('/') }?.let { "https://image.tmdb.org/t/p/$size$it" }

        /** Titel: 2 wartet, 3 in Arbeit, 4 teilweise da, 5 da. Anfrage: 1 wartet, 2 angenommen, 3 abgelehnt, 4 fehlgeschlagen, 5 fertig. */
        internal fun stateOf(media: Int?, request: Int?, info: JsonElement?): WishState = when {
            media == 5 -> WishState.Available
            media == 4 -> WishState.Partly
            request == 3 -> WishState.Declined
            request == 4 -> WishState.Failed
            request == 1 -> WishState.Pending
            media == 3 || request == 2 -> if (loaded(info).first == null) WishState.Searching else WishState.Loading
            media == 2 -> WishState.Pending
            else -> WishState.None
        }

        private fun loaded(info: JsonElement?): Pair<Double?, Int?> {
            val parts = info.list("downloadStatus").filter { (it.number("size") ?: 0.0) > 0 }
            if (parts.isEmpty()) return null to null
            val (size, left) = parts.sumOf { it.number("size") ?: 0.0 } to parts.sumOf { it.number("sizeLeft") ?: 0.0 }
            return (1 - left / size).coerceIn(0.0, 1.0) to parts.mapNotNull { minutesOf(it.text("timeLeft")) }.maxOrNull()
        }
    }
}

data class WishChoice(val id: Int, val name: String)

/** @param freeGigabytes Freier Platz, falls der Dienst ihn kennt. */
data class WishFolder(val path: String, val freeGigabytes: Double?)

/** Was Radarr und Sonarr gemeinsam haben. Beide haben dieselbe Schnittstelle, nur für Filme und Serien. */
abstract class ArrClient internal constructor(address: String, val key: String, private val name: String, http: OkHttpClient?) {
    private val server = WishServer(address, key, null, http)
    val address: String get() = server.address

    /** Prüft den Schlüssel und ob wirklich der richtige Dienst antwortet. Radarr und Sonarr sehen sonst gleich aus. */
    suspend fun version(): String {
        val json = get("/api/v3/system/status")
        json.text("appName")?.takeIf { it != name }?.let { throw WishException("Unter dieser Adresse läuft $it, nicht $name.") }
        return json.text("version").orEmpty()
    }

    suspend fun profiles(): List<WishChoice> = all("/api/v3/qualityprofile").mapNotNull { entry -> entry.whole("id")?.let { WishChoice(it, entry.text("name") ?: "$it") } }
    suspend fun folders(): List<WishFolder> = all("/api/v3/rootfolder").mapNotNull { entry -> entry.text("path")?.let { WishFolder(it, entry.number("freeSpace")?.div(1e9)) } }

    internal suspend fun get(path: String): JsonElement? {
        val (json, status) = server.send("GET", path)
        return when (status) {
            in 200..299 -> json
            401, 403 -> throw WishException("Der Schlüssel stimmt nicht. Du findest ihn in $name unter Settings, General, Security.", needsLogin = true)
            else -> throw WishException("$name meldet einen Fehler ($status).")
        }
    }

    internal suspend fun all(path: String): List<JsonObject> = (get(path) as? JsonArray).orEmpty().filterIsInstance<JsonObject>()

    /** @param what „den Film“ oder „die Serie“. */
    internal suspend fun change(method: String, path: String, body: JsonElement, what: String) {
        val (json, status) = server.send(method, path, body)
        if (status in 200..299) return
        val reason = (json as? JsonArray)?.firstOrNull().text("errorMessage") ?: json.text("message")
        if (status == 400 && reason?.contains("already been added", ignoreCase = true) == true) throw WishException("Das steht schon in $name.")
        val isLocked = status == 401 || status == 403
        throw WishException(if (isLocked) "$name nimmt den Schlüssel nicht mehr an." else "$name wollte $what nicht" + (reason?.let { ": $it" } ?: " ($status)."), isLocked)
    }
}

private fun secure(address: String?) = address?.takeIf { it.startsWith("https://") }
private fun JsonElement?.image(kind: String) = secure(list("images").firstOrNull { it.text("coverType") == kind }.text("remoteUrl"))
private fun JsonElement.isStuck() = text("trackedDownloadStatus") == "error" || text("status") == "failed"

/** Radarr: Filme direkt hinzufügen und sehen, was gerade lädt. */
class RadarrClient(address: String, key: String, http: OkHttpClient? = null) : ArrClient(address, key, "Radarr", http) {
    suspend fun search(term: String): List<WishItem> = all("/api/v3/movie/lookup?term=${encoded(term)}").mapNotNull(::read).distinctBy { it.key }

    /** Wie Radarr einen Film kennt. null, wenn er dort nicht steht. */
    suspend fun movie(tmdbId: Int): WishItem? = all("/api/v3/movie?tmdbId=$tmdbId").firstNotNullOfOrNull(::read)

    /** Fügt den Film hinzu und lässt ihn sofort suchen. */
    suspend fun add(tmdbId: Int, profile: Int, folder: String) {
        val movie = get("/api/v3/movie/lookup/tmdb?tmdbId=$tmdbId") as? JsonObject ?: throw WishException("Radarr kennt diesen Film nicht.")
        if ((movie.whole("id") ?: 0) > 0) throw WishException("Der Film steht schon in Radarr.")
        val wanted = buildJsonObject {
            movie.forEach { (name, value) -> put(name, value) }
            put("qualityProfileId", profile)
            put("rootFolderPath", folder)
            put("monitored", true)
            put("minimumAvailability", "released")
            put("addOptions", buildJsonObject {
                put("searchForMovie", true)
                put("monitor", "movieOnly")
            })
        }
        change("POST", "/api/v3/movie", wanted, "den Film")
    }

    /** Was gerade lädt, mit Fortschritt. */
    suspend fun queue(): List<WishItem> = get("/api/v3/queue?page=1&pageSize=50&includeMovie=true").list("records").mapNotNull { entry ->
        val movie = read(entry["movie"]) ?: return@mapNotNull null
        val size = entry.number("size") ?: 0.0
        movie.copy(state = if (entry.isStuck()) WishState.Failed else WishState.Loading, progress = if (size > 0) (1 - (entry.number("sizeleft") ?: 0.0) / size).coerceIn(0.0, 1.0) else null, minutesLeft = minutesOf(entry.text("timeleft")))
    }.distinctBy { it.key }

    companion object {
        suspend fun find(input: String, key: String, http: OkHttpClient? = null) = RadarrClient(WishServer.find(input, 7878, "/ping", "Radarr", http) { it.text("status") != null }, key.trim(), http)

        internal fun read(json: JsonElement?): WishItem? {
            val id = json.whole("tmdbId")?.takeIf { it > 0 } ?: return null
            val title = json.text("title") ?: return null
            return WishItem(
                id, true, title, json.text("originalTitle")?.takeIf { it != title }, json.whole("year")?.takeIf { it > 0 }, secure(json.text("remotePoster")) ?: json.image("poster"), json.image("fanart"),
                json.text("overview"), json["ratings"]["tmdb"].number("value")?.takeIf { it > 0 }, if ((json.whole("id") ?: 0) <= 0) WishState.None else if (json.flag("hasFile")) WishState.Available else WishState.Searching,
            )
        }
    }
}

/** Sonarr: Serien direkt hinzufügen, auch nur einzelne Staffeln, und sehen, was gerade lädt. */
class SonarrClient(address: String, key: String, http: OkHttpClient? = null) : ArrClient(address, key, "Sonarr", http) {
    suspend fun search(term: String): List<WishItem> = coroutineScope {
        all("/api/v3/series/lookup?term=${encoded(term)}").map { async { whole(it) } }.awaitAll().mapNotNull(::read).distinctBy { it.key }
    }

    /** Alles zu einer Serie, auch die Staffeln. null, wenn Sonarr sie nicht findet. */
    suspend fun show(item: WishItem): WishItem? = read(lookup(item))

    private suspend fun lookup(item: WishItem): JsonObject? {
        val tvdb = item.tvdbId ?: 0
        if (tvdb > 0) return all("/api/v3/series?tvdbId=$tvdb").firstOrNull() ?: all("/api/v3/series/lookup?term=tvdb:$tvdb").firstOrNull()
        var found = if (item.tmdbId > 0) all("/api/v3/series/lookup?term=tmdb:${item.tmdbId}") else emptyList()
        // Findet Sonarr die Nummer nicht, hilft der Name. Dann muss aber die Nummer oder das Jahr stimmen.
        var show = found.firstOrNull { it.whole("tmdbId") == item.tmdbId } ?: found.singleOrNull()
        for (name in listOfNotNull(item.otherTitle, item.title).filter { it.isNotEmpty() }) {
            if (show != null) break
            found = all("/api/v3/series/lookup?term=${encoded(name)}")
            show = found.firstOrNull { item.tmdbId > 0 && it.whole("tmdbId") == item.tmdbId }
                ?: found.firstOrNull { (it.whole("tmdbId") ?: 0) == 0 && it.text("title").equals(name, ignoreCase = true) && item.year != null && it.whole("year") == item.year }
        }
        return show?.let { whole(it) }
    }

    /** In der Suche fehlt bei Serien, die schon in Sonarr stehen, was davon da ist. */
    private suspend fun whole(show: JsonObject): JsonObject {
        val id = show.whole("id")?.takeIf { it > 0 } ?: return show
        return get("/api/v3/series/$id") as? JsonObject ?: show
    }

    /**
     * Fügt die Serie hinzu, oder die Staffeln zu einer, die schon in Sonarr steht. Danach sucht Sonarr sofort.
     * @param seasons null: alle, die noch fehlen.
     * @param animeFolder Eigener Ordner für Anime. null: derselbe wie für alle.
     */
    suspend fun add(item: WishItem, seasons: List<Int>?, profile: Int, folder: String, animeFolder: String? = null) {
        val show = lookup(item)
        val known = read(show)
        if (show == null || known == null) throw WishException("Sonarr kennt diese Serie nicht.")
        val wanted = known.seasons.filter { if (seasons == null) it.isOpen else it.number in seasons }.map { it.number }.toSet()
        if (seasons != null && wanted.isEmpty()) throw WishException("Sonarr zählt die Staffeln dieser Serie anders. Wünsch dir alle.")
        val id = show.whole("id") ?: 0
        if (id > 0 && wanted.isEmpty()) throw WishException("Davon ist schon alles da oder gewünscht.")
        // Bei Anime zählt Sonarr die Folgen durch, sonst findet es viele nicht.
        val isAnime = (show["genres"] as? JsonArray).orEmpty().any { (it as? JsonPrimitive)?.content.equals("Anime", ignoreCase = true) }
        val body = buildJsonObject {
            show.forEach { (name, value) -> put(name, value) }
            // Was in Sonarr schon überwacht wird, bleibt so.
            put("seasons", JsonArray(show.list("seasons").map { season -> JsonObject((season as? JsonObject).orEmpty() + ("monitored" to JsonPrimitive(season.whole("seasonNumber") in wanted || id > 0 && season.flag("monitored")))) }))
            put("monitored", true)
            if (id > 0) return@buildJsonObject
            if (isAnime) put("seriesType", "anime")
            put("qualityProfileId", profile)
            put("rootFolderPath", if (isAnime) animeFolder ?: folder else folder)
            put("seasonFolder", true)
            put("monitorNewItems", if (seasons == null) "all" else "none")
            put("addOptions", buildJsonObject { put("searchForMissingEpisodes", true) })
        }
        if (id <= 0) return change("POST", "/api/v3/series", body, "die Serie")
        change("PUT", "/api/v3/series/$id", body, "die Serie")
        // Einzelne Folgen können abgeschaltet sein, etwa weil sie schon einmal da waren und gelöscht wurden.
        val episodes = all("/api/v3/episode?seriesId=$id").filter { it.whole("seasonNumber") in wanted && !it.flag("hasFile") && !it.flag("monitored") }.mapNotNull { it.whole("id") }
        if (episodes.isNotEmpty()) change("PUT", "/api/v3/episode/monitor", buildJsonObject {
            put("episodeIds", JsonArray(episodes.map { JsonPrimitive(it) }))
            put("monitored", true)
        }, "die Folgen")
        change("POST", "/api/v3/command", buildJsonObject {
            put("name", "MissingEpisodeSearch")
            put("seriesId", id)
        }, "die Suche")
    }

    /** Was gerade lädt, je Serie zusammengezählt. */
    suspend fun queue(): List<WishItem> = get("/api/v3/queue?page=1&pageSize=200&includeSeries=true").list("records")
        .mapNotNull { entry -> read(entry["series"])?.let { it to entry } }.groupBy { it.first.key }.values.map { group ->
            // Eine ganze Staffel steht einmal je Folge da, jedes Mal mit der vollen Größe.
            val running = group.map { it.second }.distinctBy { it.text("downloadId") ?: "${it.whole("id")}" }.filter { !it.isStuck() }
            val size = running.sumOf { it.number("size") ?: 0.0 }
            group[0].first.copy(
                state = if (running.isEmpty()) WishState.Failed else WishState.Loading, progress = if (size > 0) (1 - running.sumOf { it.number("sizeleft") ?: 0.0 } / size).coerceIn(0.0, 1.0) else null,
                minutesLeft = running.mapNotNull { minutesOf(it.text("timeleft")) }.maxOrNull(),
            )
        }

    companion object {
        suspend fun find(input: String, key: String, http: OkHttpClient? = null) = SonarrClient(WishServer.find(input, 8989, "/ping", "Sonarr", http) { it.text("status") != null }, key.trim(), http)

        internal fun read(json: JsonElement?): WishItem? {
            val id = json.whole("tvdbId")?.takeIf { it > 0 } ?: return null
            val title = json.text("title") ?: return null
            val isKnown = (json.whole("id") ?: 0) > 0
            val seasons = json.list("seasons").mapNotNull { season ->
                val number = season.whole("seasonNumber")?.takeIf { it > 0 } ?: return@mapNotNull null
                val (files, total) = (season["statistics"].whole("episodeFileCount") ?: 0) to (season["statistics"].whole("totalEpisodeCount") ?: 0)
                val state = when {
                    !isKnown -> WishState.None
                    files > 0 -> if (files >= total) WishState.Available else WishState.Partly
                    season.flag("monitored") && json.flag("monitored") -> WishState.Searching
                    else -> WishState.None
                }
                WishSeason(number, total, state)
            }.sortedBy { it.number }
            // Angekündigte Staffeln ohne Folgen zählen nicht mit.
            val states = seasons.filter { it.episodes > 0 }.map { it.state }.toSet()
            val state = when {
                states == setOf(WishState.Available) -> WishState.Available
                WishState.Available in states || WishState.Partly in states -> WishState.Partly
                seasons.any { it.state == WishState.Searching } -> WishState.Searching
                else -> WishState.None
            }
            return WishItem(
                json.whole("tmdbId") ?: 0, false, title, null, json.whole("year")?.takeIf { it > 0 }, secure(json.text("remotePoster")) ?: json.image("poster"), json.image("fanart"),
                json.text("overview"), json["ratings"].number("value")?.takeIf { it > 0 }, state, seasons = seasons, tvdbId = id,
            )
        }
    }
}
