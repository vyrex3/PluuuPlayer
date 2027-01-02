package app.pluuu.kit

import java.io.IOException
import java.net.URLDecoder
import java.security.SecureRandom
import java.text.Normalizer
import java.time.Instant
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable
enum class TrackerService {
    Trakt, Simkl, WeTrakr, AniList, MyAnimeList;

    /**
     * Adresse, zu der die Anmeldeseite zurückkehrt. Muss genau so beim Dienst registriert sein. Trakt lässt nur https zu und
     * kehrt nie dorthin zurück, verlangt die Adresse beim Erneuern des Tokens aber trotzdem. Simkl und WeTrakr brauchen keine.
     */
    val redirectUrl: String
        get() = when (this) {
            Trakt -> "https://trakt.tv"
            AniList, MyAnimeList -> "$CALLBACK_SCHEME://${name.lowercase()}"
            else -> ""
        }

    val tracksOnlyAnime: Boolean get() = this == AniList || this == MyAnimeList

    /** Ob sich Handy und Fernseher eine Anmeldung teilen können. MyAnimeList erneuert sie monatlich, zwei Geräte mit derselben würden sich gegenseitig abmelden. */
    val sharesSignIn: Boolean get() = this != MyAnimeList

    /** Diese Dienste bestätigen einen Code auf ihrer Seite, die reinen Anime-Dienste kehren selbst zur App zurück. */
    val usesDeviceCode: Boolean get() = !tracksOnlyAnime

    companion object {
        const val CALLBACK_SCHEME = "pluuuplayer"

        /** Seite im Internet, zu der die Dienste nach der Anmeldung am Handy zurückkehren. Sie reicht die Antwort an den Fernseher im selben Netz weiter. Liegt auf dem Branch gh-pages. */
        const val PAGE = "https://vyrex3.github.io/PluuuPlayer/anmelden/"
    }
}

@Serializable
data class TrackerToken(val accessToken: String, val refreshToken: String? = null, val expiresAt: Long? = null) {
    /** Etwas früher als nötig, damit das Token nicht mitten in einer Anfrage abläuft. */
    fun needsRefresh(now: Long = Instant.now().epochSecond): Boolean = expiresAt != null && expiresAt - now < 3600

    override fun toString() = "TrackerToken"
}

data class DeviceCode(val code: String, val userCode: String, val verificationUrl: String, val expiresIn: Int, val interval: Int) {
    /** Adresse für den QR-Code, möglichst mit ausgefülltem Code. Trakt nimmt ihn am Ende der Adresse an, andere Dienste liefern sie schon fertig. */
    val scanUrl: String get() = if ("trakt.tv/" in verificationUrl && userCode !in verificationUrl) "${verificationUrl.trimEnd('/')}/$userCode" else verificationUrl

    /** Adresse zum Abtippen, ohne alles, was dabei stört. */
    val shortAddress: String get() = verificationUrl.substringBefore('?').removePrefix("https://").removeSuffix("/$userCode").trimEnd('/')
}

enum class TrackerFailure { NotRegistered, Denied, Expired, SignedOut, UnknownTitle, ListFull, AlreadyListed, Busy, Http, InvalidResponse }

class TrackerException(val failure: TrackerFailure, status: Int = 0) : Exception(
    when (failure) {
        TrackerFailure.NotRegistered -> "Der Dienst kennt Pluuu Player nicht. Die App muss dort neu registriert werden."
        TrackerFailure.Denied -> "Du hast die Verbindung auf der Webseite abgelehnt."
        TrackerFailure.Expired -> "Der Code ist abgelaufen. Starte die Verbindung neu."
        TrackerFailure.SignedOut -> "Die Anmeldung ist abgelaufen. Verbinde den Dienst neu."
        TrackerFailure.UnknownTitle -> "Der Dienst kennt diesen Titel nicht."
        TrackerFailure.ListFull -> "Deine Liste ist beim Dienst voll. Mehr Platz gibt es dort nur mit einem bezahlten Konto."
        TrackerFailure.AlreadyListed -> "Der Titel steht dort schon auf einer anderen Liste, zum Beispiel „Schaue ich“ oder „Fertig“."
        TrackerFailure.Busy -> "Der Dienst braucht eine kurze Pause. Versuch es in einer Minute noch einmal."
        TrackerFailure.Http -> "Der Dienst meldet einen Fehler (HTTP $status)."
        TrackerFailure.InvalidResponse -> "Der Dienst hat unerwartet geantwortet."
    },
)

/**
 * Ein Film oder eine Folge mit allem, woran die Dienste den Titel erkennen. Bei Folgen gehören [title] und [ids] zur Serie.
 * Die Schlüssel in [ids] sind klein geschrieben: "imdb", "tmdb", "tvdb", "anilist" …
 */
data class TrackedItem(val title: String, val year: Int?, val ids: Map<String, String>, val episode: TrackedEpisode?, val isAnime: Boolean)

data class TrackedEpisode(val season: Int, val number: Int, val ids: Map<String, String>)

enum class TrackingEvent { Start, Pause, Stop }

/** Ein Eintrag bei AniList. Jede Staffel ist dort ein eigener Eintrag. */
@Serializable
internal data class AnimeEntry(
    val id: Int, val idMal: Int? = null, val format: String? = null, val episodes: Int? = null, val title: Names = Names(), val synonyms: List<String>? = null,
    val relations: Links? = null,
) {
    @Serializable
    data class Names(val romaji: String? = null, val english: String? = null, val native: String? = null)

    @Serializable
    data class Links(val edges: List<Edge> = emptyList())

    @Serializable
    data class Edge(val relationType: String? = null, val node: Node)

    @Serializable
    data class Node(val id: Int, val type: String? = null, val format: String? = null)

    val allNames: List<String> get() = listOfNotNull(title.romaji, title.english, title.native) + synonyms.orEmpty()

    /** Fortsetzung als Serie. Filme und Specials zählen nicht als Staffel. */
    val sequelId: Int?
        get() = relations?.edges?.firstOrNull { it.relationType == "SEQUEL" && it.node.type != "MANGA" && it.node.format in setOf("TV", "TV_SHORT", "ONA") }?.node?.id
}

/** Spricht mit Trakt, Simkl, WeTrakr, AniList und MyAnimeList. Hält selbst keine Anmeldung. */
class TrackerClient(internal val service: TrackerService, clientId: String, internal val appVersion: String, internal val http: OkHttpClient = SharedHttp) {
    internal val clientId = clientId.trim()
    private val authAddress = if (service == TrackerService.Trakt) "https://auth.trakt.tv" else "https://api.wetrakr.com"

    // Anmelden mit Code (Trakt, Simkl, WeTrakr)

    suspend fun requestDeviceCode(): DeviceCode {
        val (json, status) = send(
            if (service == TrackerService.Simkl) formRequest("https://api.simkl.com/oauth2/device", "client_id" to clientId, "scope" to "media:read media:write")
            else jsonRequest("$authAddress/oauth/device/code") { put("client_id", clientId) },
        )
        if (status != 200) throw if (status in setOf(400, 401, 403, 404)) TrackerException(TrackerFailure.NotRegistered) else TrackerException(TrackerFailure.Http, status)
        val response = read(json)
        val address = response.text("verification_uri_complete") ?: response.text("verification_url") ?: response.text("verification_uri")
        val (code, userCode) = response.text("device_code") to response.text("user_code")
        if (address?.startsWith("https://") != true || code == null || userCode == null) throw TrackerException(TrackerFailure.InvalidResponse)
        return DeviceCode(code, userCode, address, response.number("expires_in") ?: 600, maxOf(response.number("interval") ?: 5, 1))
    }

    /** Fragt nach, bis der Code auf der Webseite bestätigt oder abgelaufen ist. */
    suspend fun waitForApproval(code: DeviceCode): TrackerToken {
        val deadline = System.currentTimeMillis() + code.expiresIn * 1000L
        var interval = code.interval
        while (System.currentTimeMillis() < deadline) {
            delay(interval.seconds)
            val (json, status) = try {
                send(
                    if (service == TrackerService.Simkl) formRequest(
                        "https://api.simkl.com/oauth2/token", "grant_type" to "urn:ietf:params:oauth:grant-type:device_code", "client_id" to clientId, "device_code" to code.code,
                    ) else jsonRequest("$authAddress/oauth/device/token") {
                        put(if (service == TrackerService.Trakt) "code" else "device_code", code.code)
                        put("client_id", clientId)
                    },
                )
            } catch (_: IOException) {
                // Ein kurzer Netzausfall beim Warten ist kein Grund aufzugeben.
                continue
            }
            if (status == 200) return readToken(json)
            when (val approval = approval(service, status, json)) {
                Approval.Pending -> Unit
                Approval.SlowDown -> interval += 5
                is Approval.Failed -> throw TrackerException(approval.failure, status)
            }
        }
        throw TrackerException(TrackerFailure.Expired)
    }

    internal sealed interface Approval {
        data object Pending : Approval
        data object SlowDown : Approval
        data class Failed(val failure: TrackerFailure) : Approval
    }

    // Anmelden im Browser (AniList, MyAnimeList)

    // MyAnimeList unterstützt nur das Verfahren "plain".
    fun authorizationUrl(verifier: String, state: String, returnTo: String = service.redirectUrl): String =
        if (service == TrackerService.AniList) "https://anilist.co/api/v2/oauth/authorize?" + form("client_id" to clientId, "response_type" to "token")
        else "https://myanimelist.net/v1/oauth2/authorize?" + form(
            "response_type" to "code", "client_id" to clientId, "state" to state, "redirect_uri" to returnTo, "code_challenge" to verifier,
            "code_challenge_method" to "plain",
        )

    suspend fun tokenFromCallback(url: String, verifier: String, state: String, returnTo: String = service.redirectUrl): TrackerToken {
        val values = callbackValues(url)
        if (values["error"] == "access_denied") throw TrackerException(TrackerFailure.Denied)
        if (service == TrackerService.AniList) {
            val token = values["access_token"] ?: throw TrackerException(TrackerFailure.InvalidResponse)
            return TrackerToken(token, expiresAt = values["expires_in"]?.toLongOrNull()?.let { Instant.now().epochSecond + it })
        }
        val code = values["code"]?.takeIf { values["state"] == state } ?: throw TrackerException(TrackerFailure.InvalidResponse)
        val (json, status) = send(
            formRequest(
                "https://myanimelist.net/v1/oauth2/token", "client_id" to clientId, "grant_type" to "authorization_code", "code" to code,
                "redirect_uri" to returnTo, "code_verifier" to verifier,
            ),
        )
        if (status != 200) throw if (status == 401) TrackerException(TrackerFailure.NotRegistered) else TrackerException(TrackerFailure.Http, status)
        return readToken(json)
    }

    // Token erneuern

    suspend fun refresh(token: TrackerToken): TrackerToken {
        val refresh = token.refreshToken?.takeIf { service != TrackerService.AniList } ?: throw TrackerException(TrackerFailure.SignedOut)
        val (json, status) = send(
            when (service) {
                TrackerService.Trakt -> jsonRequest("https://auth.trakt.tv/oauth/token") {
                    put("refresh_token", refresh)
                    put("client_id", clientId)
                    put("redirect_uri", service.redirectUrl)
                    put("grant_type", "refresh_token")
                }
                TrackerService.WeTrakr -> jsonRequest("$authAddress/oauth/token/refresh") { put("refresh_token", refresh) }
                else -> formRequest(
                    if (service == TrackerService.Simkl) "https://api.simkl.com/oauth2/token" else "https://myanimelist.net/v1/oauth2/token",
                    "grant_type" to "refresh_token", "refresh_token" to refresh, "client_id" to clientId,
                )
            },
        )
        if (status != 200) throw if (status in 400..499) TrackerException(TrackerFailure.SignedOut) else TrackerException(TrackerFailure.Http, status)
        val fresh = readToken(json)
        return if (fresh.refreshToken == null) fresh.copy(refreshToken = refresh) else fresh
    }

    private fun readToken(json: String): TrackerToken {
        val response = read(json)
        return TrackerToken(
            response.text("access_token") ?: throw TrackerException(TrackerFailure.InvalidResponse), response.text("refresh_token"),
            response.number("expires_in")?.let { Instant.now().epochSecond + it },
        )
    }

    // Wiedergabe melden (Trakt, Simkl, WeTrakr)

    /** Einmal pro Aktion des Benutzers aufrufen, nie regelmäßig. Die Dienste rechnen selbst weiter. */
    suspend fun scrobble(action: TrackingEvent, item: TrackedItem, progress: Double, token: TrackerToken) {
        val (_, status) = send(scrobbleRequest(action, item, progress, token))
        // 409: gerade eben schon eingetragen. 422: weniger als ein Prozent gesehen.
        if (status in 200..299 || status == 409 || status == 422) return
        throw when (status) {
            401 -> TrackerException(TrackerFailure.SignedOut)
            404 -> TrackerException(TrackerFailure.UnknownTitle)
            else -> TrackerException(TrackerFailure.Http, status)
        }
    }

    internal fun scrobbleRequest(action: TrackingEvent, item: TrackedItem, progress: Double, token: TrackerToken): Request {
        val name = action.name.lowercase()
        val address = when (service) {
            TrackerService.Simkl -> "https://api.simkl.com/scrobble/$name?" + form("client_id" to clientId, "app-name" to "pluuu-player", "app-version" to appVersion)
            TrackerService.Trakt -> "https://api.trakt.tv/scrobble/$name"
            else -> "https://api.wetrakr.com/scrobble/$name"
        }
        return jsonRequest(address, token) {
            put("progress", Math.round(progress.coerceIn(0.0, 100.0) * 100) / 100.0)
            val key = when {
                item.episode == null -> "movie"
                service == TrackerService.Simkl && item.isAnime -> "anime"
                else -> "show"
            }
            putJsonObject(key) {
                put("title", item.title)
                item.year?.let { put("year", it) }
                put("ids", jsonIds(item.ids))
            }
            item.episode?.let { episode ->
                putJsonObject("episode") {
                    put("season", episode.season)
                    put("number", episode.number)
                    val ids = jsonIds(episode.ids)
                    if (service == TrackerService.Trakt && ids.isNotEmpty()) put("ids", ids)
                }
            }
        }
    }

    /** Nur Kennungen, die alle Dienste verstehen. Zahlen müssen auch als Zahlen ankommen. */
    internal fun jsonIds(ids: Map<String, String>): JsonObject = buildJsonObject {
        ids["imdb"]?.takeIf { it.startsWith("tt") }?.let { put("imdb", it) }
        for (name in listOf("tmdb", "tvdb")) ids[name]?.toIntOrNull()?.let { put(name, it) }
    }

    // Gesehene Folgen eintragen (AniList, MyAnimeList)

    /** Trägt eine gesehene Folge ein. false, wenn sich der Titel nicht sicher zuordnen ließ oder schon weiter eingetragen ist. */
    suspend fun markWatched(item: TrackedItem, token: TrackerToken): Boolean {
        if (!item.isAnime) return false
        val (entry, number) = findEntry(item) ?: return false
        return if (service == TrackerService.AniList) updateAniList(entry, number, token) else updateMyAnimeList(entry, number, token)
    }

    /** Sucht den Eintrag zur richtigen Staffel. Die Suche bei AniList geht ohne Anmeldung. */
    private suspend fun findEntry(item: TrackedItem): Pair<AnimeEntry, Int>? {
        var entry = item.ids["anilist"]?.toIntOrNull()?.let { entry(it) } ?: AnimeMatcher.exactMatch(item.title, item.episode == null, search(item.title)) ?: return null
        val episode = item.episode ?: return entry to 1
        // Staffel 0 sind Extras, die gibt es dort nicht als Folge.
        if (episode.season <= 0) return null
        if (episode.season > 1) {
            var isFound = false
            var step = 0
            while (step++ < 12 && !isFound) {
                entry = entry.sequelId?.let { entry(it) } ?: return null
                isFound = entry.allNames.any { AnimeMatcher.seasonNumber(it) == episode.season }
            }
            if (!isFound) return null
        }
        // Zweigeteilte Staffeln sind bei AniList zwei Einträge.
        var number = episode.number
        while (true) {
            val count = entry.episodes ?: break
            if (number <= count) break
            number -= count
            entry = entry.sequelId?.let { entry(it) } ?: return null
        }
        return entry to number
    }

    private suspend fun search(title: String): List<AnimeEntry> {
        val data = graphQl("query(\$t:String){ Page(perPage:10){ media(search:\$t, type:ANIME){ $ENTRY_FIELDS } } }") { put("t", title) }
        return (data["Page"]["media"]).decode<List<AnimeEntry>>().orEmpty()
    }

    private suspend fun entry(id: Int): AnimeEntry? =
        graphQl("query(\$id:Int){ Media(id:\$id, type:ANIME){ $ENTRY_FIELDS } }") { put("id", id) }["Media"].decode<AnimeEntry>()

    private suspend fun updateAniList(entry: AnimeEntry, episode: Int, token: TrackerToken): Boolean {
        val known = graphQl("query(\$id:Int){ Media(id:\$id){ mediaListEntry { progress status } } }", token) { put("id", entry.id) }["Media"]["mediaListEntry"]
        // Beim zweiten Ansehen nie einen fertigen oder weiteren Stand überschreiben.
        if (known.text("status") == "COMPLETED" || episode <= (known.number("progress") ?: 0)) return false
        val saved = graphQl("mutation(\$id:Int,\$p:Int,\$s:MediaListStatus){ SaveMediaListEntry(mediaId:\$id, progress:\$p, status:\$s){ id } }", token) {
            put("id", entry.id)
            put("p", episode)
            put("s", if (episode == entry.episodes) "COMPLETED" else "CURRENT")
        }
        return saved["SaveMediaListEntry"] != null
    }

    /** Ob der Dienst dieses Token annimmt. Nur für AniList, dort setzt es jemand von Hand ein. */
    suspend fun accepts(token: TrackerToken): Boolean = try {
        (graphQl("{ Viewer { id } }", token) {} as? JsonObject)?.get("Viewer") is JsonObject
    } catch (_: TrackerException) {
        false
    }

    internal suspend fun graphQl(query: String, token: TrackerToken? = null, variables: JsonObjectBuilder.() -> Unit): JsonElement? {
        val (json, status) = send(
            jsonRequest("https://graphql.anilist.co", token) {
                put("query", query)
                putJsonObject("variables", variables)
            },
        )
        return when {
            status == 200 -> read(json)["data"]
            status == 404 -> null
            status == 401 || status == 400 && token != null -> throw TrackerException(TrackerFailure.SignedOut)
            status == 429 -> throw TrackerException(TrackerFailure.Busy)
            else -> throw TrackerException(TrackerFailure.Http, status)
        }
    }

    private suspend fun updateMyAnimeList(entry: AnimeEntry, episode: Int, token: TrackerToken): Boolean {
        fun failure(status: Int) = TrackerException(if (status == 401) TrackerFailure.SignedOut else TrackerFailure.Http, status)
        val address = "https://api.myanimelist.net/v2/anime/${entry.idMal ?: return false}"
        val (json, status) = send(request("$address?fields=my_list_status", token).get().build())
        if (status != 200) throw failure(status)
        val known = read(json)["my_list_status"]
        if (known.text("status") == "completed" || episode <= (known.number("num_episodes_watched") ?: 0)) return false
        val body = form("num_watched_episodes" to "$episode", "status" to if (episode == entry.episodes) "completed" else "watching")
        val (_, written) = send(request("$address/my_list_status", token).put(body.toRequestBody(FORM)).build())
        if (written !in 200..299) throw failure(written)
        return true
    }

    // Anfragen

    internal fun jsonRequest(address: String, token: TrackerToken? = null, body: JsonObjectBuilder.() -> Unit): Request =
        request(address, token).post(buildJsonObject(body).toString().toRequestBody(JellyfinClient.jsonType)).build()

    internal fun formRequest(address: String, vararg fields: Pair<String, String>): Request = request(address, null).post(form(*fields).toRequestBody(FORM)).build()

    internal fun request(address: String, token: TrackerToken?): Request.Builder = Request.Builder().url(address).apply {
        header("Accept", "application/json")
        header("User-Agent", "pluuu-player/$appVersion")
        token?.let { header("Authorization", "Bearer ${it.accessToken}") }
        if (service == TrackerService.Trakt) {
            header("trakt-api-version", "2")
            header("trakt-api-key", clientId)
        } else if (service == TrackerService.WeTrakr) {
            header("wetrakr-api-version", "1")
            header("wetrakr-api-key", clientId)
            header("wetrakr-api-language", "de-DE")
            header("wetrakr-api-country", "DE")
        }
    }

    internal suspend fun send(request: Request): Pair<String, Int> {
        val response = http.newCall(request).await()
        return response.text() to response.code
    }

    companion object {
        private val FORM = "application/x-www-form-urlencoded".toMediaType()
        private val lenient = Json { ignoreUnknownKeys = true; explicitNulls = false; coerceInputValues = true }
        private const val ENTRY_FIELDS =
            "id idMal format episodes title { romaji english native } synonyms relations { edges { relationType node { id type format } } }"

        fun makeVerifier(): String {
            val letters = ('A'..'Z') + ('a'..'z') + ('0'..'9')
            val random = SecureRandom()
            return String(CharArray(96) { letters[random.nextInt(letters.size)] })
        }

        internal fun form(vararg fields: Pair<String, String>) = fields.joinToString("&") { (name, value) -> "${encoded(name)}=${encoded(value)}" }

        /** Liest die Antwort aus Abfrage und Fragment. AniList schickt das Token hinter dem "#". */
        internal fun callbackValues(url: String): Map<String, String> = url.split('?', '#').drop(1).flatMap { it.split('&') }.mapNotNull { pair ->
            if ('=' !in pair) null else URLDecoder.decode(pair.substringBefore('='), "UTF-8") to URLDecoder.decode(pair.substringAfter('='), "UTF-8")
        }.reversed().toMap()

        internal fun approval(service: TrackerService, status: Int, json: String): Approval {
            val error = runCatching { read(json).text("error") }.getOrNull()
            fun failed(failure: TrackerFailure) = Approval.Failed(failure)
            if (service != TrackerService.Simkl) return when (status) {
                // Trakt antwortet beim Warten ohne Text, WeTrakr nennt den Grund.
                400 -> if (service == TrackerService.Trakt || error == "authorization_pending") Approval.Pending else failed(TrackerFailure.Http)
                429 -> Approval.SlowDown
                418 -> failed(TrackerFailure.Denied)
                404, 409, 410 -> failed(TrackerFailure.Expired)
                else -> if (status >= 500) Approval.Pending else failed(TrackerFailure.Http)
            }
            return when (error) {
                "authorization_pending" -> Approval.Pending
                "slow_down" -> Approval.SlowDown
                "access_denied" -> failed(TrackerFailure.Denied)
                "expired_token" -> failed(TrackerFailure.Expired)
                "invalid_client", "unauthorized_client" -> failed(TrackerFailure.NotRegistered)
                else -> if (status >= 500) Approval.Pending else failed(TrackerFailure.Http)
            }
        }

        internal fun read(json: String): JsonElement? = try {
            lenient.parseToJsonElement(json)
        } catch (_: SerializationException) {
            throw TrackerException(TrackerFailure.InvalidResponse)
        }

        private operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.get(name).takeIf { it !is JsonNull }
        private fun JsonElement?.text(name: String): String? = (this[name] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
        private fun JsonElement?.number(name: String): Int? = (this[name] as? JsonPrimitive)?.doubleOrNull?.toInt()
        private inline fun <reified T> JsonElement?.decode(): T? = this?.let {
            try {
                lenient.decodeFromJsonElement<T>(it)
            } catch (_: SerializationException) {
                throw TrackerException(TrackerFailure.InvalidResponse)
            }
        }
    }
}

internal object AnimeMatcher {
    fun normalized(title: String): String = Normalizer.normalize(title, Normalizer.Form.NFKD).filter(Char::isLetterOrDigit).lowercase()

    /** Nur eine genaue Übereinstimmung zählt. Lieber nichts eintragen als den falschen Anime. */
    fun exactMatch(title: String, isMovie: Boolean, entries: List<AnimeEntry>): AnimeEntry? {
        val wanted = normalized(title)
        return entries.firstOrNull { entry -> (entry.format == "MOVIE") == isMovie && entry.allNames.any { normalized(it) == wanted } }
    }

    /** Staffelnummer aus Titeln wie "… Season 2", "… 2nd Season", "… II" oder "… 3". */
    fun seasonNumber(title: String): Int? {
        val words = title.lowercase().map { if (it.isLetterOrDigit()) it else ' ' }.joinToString("").split(' ').filter(String::isNotEmpty)
        for ((index, word) in words.withIndex()) {
            if (word != "season") continue
            words.getOrNull(index + 1)?.toIntOrNull()?.let { return it }
            words.getOrNull(index - 1)?.takeWhile { it in '0'..'9' }?.toIntOrNull()?.let { return it }
        }
        if (words.size < 2) return null
        return when (val last = words.last()) {
            "ii" -> 2
            "iii" -> 3
            "iv" -> 4
            "v" -> 5
            else -> last.toIntOrNull()?.takeIf { it in 2..20 }
        }
    }
}
