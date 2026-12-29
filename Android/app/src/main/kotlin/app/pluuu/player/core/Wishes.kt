package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.RadarrChoice
import app.pluuu.kit.RadarrClient
import app.pluuu.kit.RadarrFolder
import app.pluuu.kit.SeerrClient
import app.pluuu.kit.WishException
import app.pluuu.kit.WishItem
import app.pluuu.kit.WishPage
import app.pluuu.kit.WishState
import app.pluuu.kit.approveQuickConnect
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/**
 * Eine Reihe auf der Seite „Wünsche“.
 * @param more Lädt weitere Seiten. null: Das ist schon alles.
 */
class WishRow(val id: String, val title: String, val items: List<WishItem>, val more: (suspend (Int) -> WishPage)? = null)

/** Verbindet die App mit Seerr und Radarr. Ist Seerr da, laufen Wünsche darüber, sonst gehen Filme gleich an Radarr. */
class WishCenter(private val scope: CoroutineScope, private val client: () -> JellyfinClient?) {
    /** Liegt verschlüsselt auf dem Gerät, wie alle Anmeldungen. */
    @Serializable
    data class Connection(
        val seerr: String? = null, val seerrKey: String? = null, val seerrCookie: String? = null, val account: String? = null,
        val radarr: String? = null, val radarrKey: String? = null, val profile: Int? = null, val folder: String? = null,
    )

    var saved by mutableStateOf(Vault.load<Connection>("wuensche") ?: Connection())
        private set
    private var seerr by mutableStateOf<SeerrClient?>(null)
    private var radarr by mutableStateOf<RadarrClient?>(null)
    val hasSeerr: Boolean get() = seerr != null
    val hasRadarr: Boolean get() = radarr != null
    val isConnected: Boolean get() = hasSeerr || hasRadarr

    var rows by mutableStateOf<List<WishRow>>(emptyList())
        private set
    var requests by mutableStateOf<List<WishItem>>(emptyList())
        private set
    var queue by mutableStateOf<List<WishItem>>(emptyList())
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var isLoading by mutableStateOf(false)
        private set
    private val changed = mutableStateMapOf<String, WishItem>()
    private var loadedAt = 0L
    private var run = 0

    /** Zählt die Abfragen, damit eine späte alte Antwort keine neuere überschreibt. */
    private var looked = 0
    private var answered = 0

    init {
        open()
    }

    private fun open() {
        seerr = saved.seerr?.takeIf { saved.seerrKey != null || saved.seerrCookie != null }?.let { SeerrClient(it, saved.seerrKey, saved.seerrCookie) }
        radarr = saved.radarr?.let { address -> saved.radarrKey?.let { RadarrClient(address, it) } }
    }

    private fun save(connection: Connection) {
        saved = connection
        if (connection == Connection()) Vault.delete("wuensche") else Vault.save("wuensche", connection)
    }

    private fun restart(connection: Connection) {
        run++
        save(connection)
        open()
        changed.clear()
        rows = emptyList()
        requests = emptyList()
        queue = emptyList()
        failure = null
        isLoading = false
        loadedAt = 0
    }

    // Verbinden

    /** @param key null: Die App meldet sich mit dem Jellyfin-Konto an, das hier schon angemeldet ist. */
    suspend fun connectSeerr(address: String, key: String?) {
        val found = SeerrClient.find(address, key)
        if (key == null) {
            val client = client() ?: throw WishException("Melde dich erst bei Jellyfin an.")
            val (code, secret) = found.startQuickConnect()
            try {
                client.approveQuickConnect(code)
            } catch (_: JellyfinException) {
                throw WishException("Dein Jellyfin erlaubt kein Quick Connect, oder Seerr gehört zu einem anderen Jellyfin. Nimm den API-Schlüssel.")
            }
            found.finishQuickConnect(secret)
        }
        val account = try {
            found.account()
        } catch (error: WishException) {
            if (!error.needsLogin) throw error
            throw WishException(if (key == null) "Die Anmeldung bei Seerr hat nicht geklappt." else "Der Schlüssel stimmt nicht. Du findest ihn in Seerr unter Einstellungen, Allgemein.")
        }
        restart(saved.copy(seerr = found.address, seerrKey = key, seerrCookie = found.cookie, account = account))
    }

    suspend fun connectRadarr(address: String, key: String) {
        val found = RadarrClient.find(address, key)
        found.version()
        val (profile, folder) = found.profiles().firstOrNull() to found.folders().firstOrNull()
        if (profile == null || folder == null) throw WishException("In Radarr fehlt noch ein Ordner oder ein Qualitätsprofil. Richte es dort erst fertig ein.")
        restart(saved.copy(radarr = found.address, radarrKey = found.key, profile = profile.id, folder = folder.path))
    }

    fun disconnectSeerr() = restart(saved.copy(seerr = null, seerrKey = null, seerrCookie = null, account = null))
    fun disconnectRadarr() = restart(saved.copy(radarr = null, radarrKey = null, profile = null, folder = null))

    /** Beim Abmelden von Jellyfin. Die Wünsche gehören zu dieser Person. */
    fun forget() = restart(Connection())

    suspend fun radarrChoices(): Pair<List<RadarrChoice>, List<RadarrFolder>> = radarr?.let { it.profiles() to it.folders() } ?: (emptyList<RadarrChoice>() to emptyList())
    fun setRadarr(profile: Int? = null, folder: String? = null) = save(saved.copy(profile = profile ?: saved.profile, folder = folder ?: saved.folder))

    // Laden

    /** Lädt alle Reihen. Nach fünf Minuten oder auf Wunsch neu. */
    fun load(isForced: Boolean = false) {
        if (!isConnected || isLoading || !isForced && System.currentTimeMillis() - loadedAt < 300_000) return
        val current = run
        isLoading = true
        failure = null
        scope.launch {
            val states = launch { loadStates(current) }
            val wanted = seerr?.let { seerr ->
                listOf<Triple<String, String, suspend (Int) -> WishPage>>(
                    Triple("angesagt", "Gerade angesagt") { seerr.trending(it) }, Triple("filme", "Beliebte Filme") { seerr.movies(it) },
                    Triple("serien", "Beliebte Serien") { seerr.shows(it) }, Triple("bald", "Bald im Kino") { seerr.upcoming(it) },
                )
            }.orEmpty()
            var problem: String? = null
            val found = wanted.map { row -> row to async { caught { row.third(1) } } }.mapNotNull { (row, answer) ->
                val (page, error) = answer.await()
                problem = error ?: problem
                page?.items?.takeIf { it.isNotEmpty() }?.let { WishRow(row.first, row.second, it, row.third) }
            }
            states.join()
            if (current != run) return@launch
            rows = found
            if (found.isEmpty()) failure = problem ?: failure
            if (failure == null) {
                loadedAt = System.currentTimeMillis()
                // Die Listen sind frisch vom Server, eigene Notizen wären jetzt älter.
                changed.clear()
            }
            isLoading = false
            keepSession()
        }
    }

    private suspend fun <T> caught(action: suspend () -> T): Pair<T?, String?> = try {
        action() to null
    } catch (error: WishException) {
        null to error.message
    }

    /** Nur was sich dauernd ändert: Wünsche und laufende Downloads. */
    suspend fun refresh() {
        if (isLoading || !isConnected) return
        loadStates(run)
    }

    private suspend fun loadStates(current: Int) {
        val known = requests.associateBy { it.key }
        val order = ++looked
        val (radarr, seerr) = radarr to seerr
        val loading: Deferred<Pair<List<WishItem>?, String?>> = scope.async { caught { radarr?.queue() } }
        val (found, problem) = caught { seerr?.requests(known = known) }
        val (now, other) = loading.await()
        // Eine späte alte Antwort soll keine neuere überschreiben.
        if (current != run || order < answered) return
        answered = order
        if (now != null) queue = now
        if (found != null) {
            requests = found
            // Was die Liste jetzt selbst weiß, braucht keine eigene Notiz mehr.
            found.forEach { changed.remove(it.key) }
        }
        failure = problem ?: other
    }

    /** Seerr gibt manchmal eine neue Sitzung aus. */
    private fun keepSession() {
        val cookie = seerr?.takeIf { it.key == null }?.cookie ?: return
        if (cookie != saved.seerrCookie) save(saved.copy(seerrCookie = cookie))
    }

    suspend fun search(term: String, page: Int): WishPage = seerr?.search(term, page) ?: WishPage(if (page == 1) radarr?.search(term).orEmpty() else emptyList(), false)

    suspend fun details(item: WishItem): WishItem {
        val shown = seerr?.details(item) ?: (if (item.isMovie) radarr?.movie(item.tmdbId) else null) ?: item
        // Radarr weiß weniger als die Liste, aus der man kam.
        return shown.copy(overview = shown.overview ?: item.overview, poster = shown.poster ?: item.poster, backdrop = shown.backdrop ?: item.backdrop, requestId = shown.requestId ?: item.requestId)
    }

    /** Der Titel mit dem neuesten Stand, egal aus welcher Liste er kam. */
    fun latest(item: WishItem): WishItem {
        queue.firstOrNull { it.key == item.key }?.let { return item.copy(state = it.state, progress = it.progress, minutesLeft = it.minutesLeft) }
        changed[item.key]?.let { return item.copy(state = it.state, requestId = it.requestId, progress = null, minutesLeft = null) }
        requests.firstOrNull { it.key == item.key }?.let { return item.copy(state = it.state, progress = it.progress, minutesLeft = it.minutesLeft, requestId = it.requestId) }
        return item
    }

    // Wünschen

    suspend fun wish(item: WishItem, seasons: List<Int>? = null) {
        val seerr = seerr
        if (seerr != null) changed[item.key] = item.copy(state = seerr.request(item, seasons), requestId = null) else addToRadarr(item)
        keepSession()
        refresh()
    }

    /** Am Wunsch vorbei gleich zu Radarr. */
    suspend fun addToRadarr(item: WishItem) {
        val (radarr, profile, folder) = Triple(radarr, saved.profile, saved.folder)
        if (!item.isMovie) throw WishException("Radarr kennt nur Filme. Für Serien brauchst du Seerr.")
        if (radarr == null || profile == null || folder == null) throw WishException("Verbinde zuerst Seerr oder Radarr.")
        radarr.add(item.tmdbId, profile, folder)
        changed[item.key] = item.copy(state = WishState.Searching, requestId = null)
    }

    suspend fun withdraw(item: WishItem) {
        val (seerr, id) = (seerr ?: return) to (item.requestId ?: return)
        seerr.withdraw(id)
        requests = requests.filter { it.key != item.key }
        changed[item.key] = item.copy(state = WishState.None, requestId = null)
        refresh()
    }
}

/** Was auf Kacheln und Seiten über einen Wunsch steht. */
object WishTexts {
    fun state(item: WishItem): String? = state(item.state, item.progress)

    fun state(state: WishState, progress: Double? = null): String? = when (state) {
        WishState.Pending -> "Wartet auf Freigabe"
        WishState.Declined -> "Abgelehnt"
        WishState.Failed -> "Fehlgeschlagen"
        WishState.Searching -> "Wird gesucht"
        WishState.Loading -> if (progress == null) "Lädt" else "Lädt · ${(progress * 100).toInt()} %"
        WishState.Partly -> "Teilweise da"
        WishState.Available -> "Ist da"
        WishState.None -> null
    }

    fun left(item: WishItem): String? {
        val minutes = item.minutesLeft?.takeIf { item.state == WishState.Loading } ?: return null
        return when {
            minutes == 0 -> "gleich fertig"
            minutes < 60 -> "noch etwa $minutes Min."
            minutes < 1440 -> "noch etwa ${minutes / 60} Std. ${minutes % 60} Min."
            else -> "noch länger als einen Tag"
        }
    }
}
