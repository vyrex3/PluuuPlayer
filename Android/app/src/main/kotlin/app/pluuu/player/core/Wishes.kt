package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.ArrClient
import app.pluuu.kit.RadarrClient
import app.pluuu.kit.SeerrClient
import app.pluuu.kit.SonarrClient
import app.pluuu.kit.WishChoice
import app.pluuu.kit.WishException
import app.pluuu.kit.WishFolder
import app.pluuu.kit.WishItem
import app.pluuu.kit.WishPage
import app.pluuu.kit.WishSeason
import app.pluuu.kit.WishState
import app.pluuu.kit.approveQuickConnect
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/**
 * Eine Reihe auf der Seite „Wünsche“.
 * @param more Lädt weitere Seiten. null: Das ist schon alles.
 */
class WishRow(val id: String, val title: String, val items: List<WishItem>, val more: (suspend (Int) -> WishPage)? = null)

/** Verbindet die App mit Seerr, Radarr und Sonarr. Ist Seerr da, laufen Wünsche darüber, sonst gehen Filme gleich an Radarr und Serien an Sonarr. */
class WishCenter(private val scope: CoroutineScope, private val client: () -> JellyfinClient?) {
    /** Liegt verschlüsselt auf dem Gerät, wie alle Anmeldungen. */
    @Serializable
    data class Connection(
        val seerr: String? = null, val seerrKey: String? = null, val seerrCookie: String? = null, val account: String? = null,
        val radarr: String? = null, val radarrKey: String? = null, val profile: Int? = null, val folder: String? = null,
        val sonarr: String? = null, val sonarrKey: String? = null, val sonarrProfile: Int? = null, val sonarrFolder: String? = null,
        /** null: derselbe Ordner wie für andere Serien. */
        val animeFolder: String? = null,
    )

    var saved by mutableStateOf(Vault.load<Connection>("wuensche") ?: Connection())
        private set
    private var seerr by mutableStateOf<SeerrClient?>(null)
    private var radarr by mutableStateOf<RadarrClient?>(null)
    private var sonarr by mutableStateOf<SonarrClient?>(null)
    val hasSeerr: Boolean get() = seerr != null
    val hasRadarr: Boolean get() = radarr != null
    val hasSonarr: Boolean get() = sonarr != null
    val isConnected: Boolean get() = hasSeerr || hasRadarr || hasSonarr

    /** Seerr kennt Titel nur mit ihrer Nummer bei TMDB. */
    fun usesSeerr(item: WishItem): Boolean = hasSeerr && item.tmdbId > 0

    /** Geht auch ohne Seerr, gleich zu Radarr oder Sonarr. */
    fun goesDirect(item: WishItem): Boolean = if (item.isMovie) hasRadarr else hasSonarr

    var rows by mutableStateOf<List<WishRow>>(emptyList())
        private set
    var requests by mutableStateOf<List<WishItem>>(emptyList())
        private set
    private var movies by mutableStateOf<List<WishItem>>(emptyList())
    private var shows by mutableStateOf<List<WishItem>>(emptyList())
    val queue: List<WishItem> get() = movies + shows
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
        sonarr = saved.sonarr?.let { address -> saved.sonarrKey?.let { SonarrClient(address, it) } }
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
        movies = emptyList()
        shows = emptyList()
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
        val (profiles, folders) = ready(found, "Radarr")
        restart(saved.copy(radarr = found.address, radarrKey = found.key, profile = profiles[0].id, folder = folders[0].path))
    }

    suspend fun connectSonarr(address: String, key: String) {
        val found = SonarrClient.find(address, key)
        val (profiles, folders) = ready(found, "Sonarr")
        // Ein eigener Ordner für Anime heißt meistens auch so.
        val anime = folders.firstOrNull { it.path.contains("anime", ignoreCase = true) }
        restart(saved.copy(sonarr = found.address, sonarrKey = found.key, sonarrProfile = profiles[0].id, sonarrFolder = (folders.firstOrNull { it != anime } ?: folders[0]).path, animeFolder = anime?.path))
    }

    private suspend fun ready(found: ArrClient, name: String): Pair<List<WishChoice>, List<WishFolder>> {
        found.version()
        val (profiles, folders) = found.profiles() to found.folders()
        if (profiles.isEmpty() || folders.isEmpty()) throw WishException("In $name fehlt noch ein Ordner oder ein Qualitätsprofil. Richte es dort erst fertig ein.")
        return profiles to folders
    }

    fun disconnectSeerr() = restart(saved.copy(seerr = null, seerrKey = null, seerrCookie = null, account = null))
    fun disconnectRadarr() = restart(saved.copy(radarr = null, radarrKey = null, profile = null, folder = null))
    fun disconnectSonarr() = restart(saved.copy(sonarr = null, sonarrKey = null, sonarrProfile = null, sonarrFolder = null, animeFolder = null))

    /** Beim Abmelden von Jellyfin. Die Wünsche gehören zu dieser Person. */
    fun forget() = restart(Connection())

    suspend fun radarrChoices() = choices(radarr)
    suspend fun sonarrChoices() = choices(sonarr)
    private suspend fun choices(service: ArrClient?): Pair<List<WishChoice>, List<WishFolder>> = service?.let { it.profiles() to it.folders() } ?: (emptyList<WishChoice>() to emptyList())
    fun setRadarr(profile: Int? = null, folder: String? = null) = save(saved.copy(profile = profile ?: saved.profile, folder = folder ?: saved.folder))
    fun setSonarr(profile: Int? = null, folder: String? = null, anime: String? = null) =
        save(saved.copy(sonarrProfile = profile ?: saved.sonarrProfile, sonarrFolder = folder ?: saved.sonarrFolder, animeFolder = anime ?: saved.animeFolder))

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
        val (radarr, sonarr, seerr) = Triple(radarr, sonarr, seerr)
        val loading: List<Deferred<Pair<List<WishItem>?, String?>>> = listOf(scope.async { caught { radarr?.queue() } }, scope.async { caught { sonarr?.queue() } })
        val (found, problem) = caught { seerr?.requests(known = known) }
        val (films, series) = loading.map { it.await() }
        // Eine späte alte Antwort soll keine neuere überschreiben.
        if (current != run || order < answered) return
        answered = order
        films.first?.let { movies = it }
        series.first?.let { shows = it }
        if (found != null) {
            requests = found
            // Was die Liste jetzt selbst weiß, braucht keine eigene Notiz mehr.
            found.forEach { changed.remove(it.key) }
        }
        failure = problem ?: films.second ?: series.second
    }

    /** Seerr gibt manchmal eine neue Sitzung aus. */
    private fun keepSession() {
        val cookie = seerr?.takeIf { it.key == null }?.cookie ?: return
        if (cookie != saved.seerrCookie) save(saved.copy(seerrCookie = cookie))
    }

    suspend fun search(term: String, page: Int): WishPage = seerr?.search(term, page) ?: if (page == 1) searchDirect(term) else WishPage(emptyList(), false)

    /** Filme und Serien abwechselnd. Antwortet nur einer der beiden, reichen seine Treffer. */
    private suspend fun searchDirect(term: String): WishPage = coroutineScope {
        val (radarr, sonarr) = radarr to sonarr
        val found = listOf(async { caught { radarr?.search(term) } }, async { caught { sonarr?.search(term) } }).awaitAll()
        val lists = found.map { it.first.orEmpty() }
        val problem = found.firstNotNullOfOrNull { it.second }
        if (problem != null && lists.all { it.isEmpty() }) throw WishException(problem)
        WishPage((0 until lists.maxOf { it.size }).flatMap { index -> lists.mapNotNull { it.getOrNull(index) } }, false)
    }

    suspend fun details(item: WishItem): WishItem {
        val seerr = seerr?.takeIf { usesSeerr(item) }
        val shown = seerr?.details(item) ?: (if (item.isMovie) radarr?.movie(item.tmdbId) else sonarr?.show(item)) ?: item
        // Radarr und Sonarr wissen weniger als die Liste, aus der man kam. Dort kann der Titel auch auf Deutsch stehen.
        return shown.copy(
            tmdbId = if (shown.tmdbId > 0) shown.tmdbId else item.tmdbId, tvdbId = shown.tvdbId ?: item.tvdbId, title = if (seerr != null) shown.title else item.title,
            overview = if (seerr != null) shown.overview ?: item.overview else item.overview ?: shown.overview, poster = shown.poster ?: item.poster, backdrop = shown.backdrop ?: item.backdrop, requestId = shown.requestId ?: item.requestId,
        )
    }

    /** Der Titel mit dem neuesten Stand, egal aus welcher Liste er kam. */
    fun latest(item: WishItem): WishItem {
        queue.firstOrNull(item::matches)?.let { return item.copy(state = it.state, progress = it.progress, minutesLeft = it.minutesLeft) }
        changed[item.key]?.let { return item.copy(state = it.state, requestId = it.requestId, progress = null, minutesLeft = null) }
        requests.firstOrNull { it.key == item.key }?.let { return item.copy(state = it.state, progress = it.progress, minutesLeft = it.minutesLeft, requestId = it.requestId) }
        return item
    }

    // Wünschen

    suspend fun wish(item: WishItem, seasons: List<Int>? = null) {
        val seerr = seerr?.takeIf { usesSeerr(item) }
        if (seerr != null) changed[item.key] = item.copy(state = seerr.request(item, seasons), requestId = null) else addDirectly(item, seasons)
        keepSession()
        refresh()
    }

    /** Am Wunsch vorbei gleich zu Radarr oder Sonarr. */
    suspend fun addDirectly(item: WishItem, seasons: List<Int>? = null) {
        val (radarr, sonarr) = radarr to sonarr
        val (profile, folder) = if (item.isMovie) saved.profile to saved.folder else saved.sonarrProfile to saved.sonarrFolder
        if (profile == null || folder == null) throw WishException(WishTexts.missing(item))
        if (item.isMovie && radarr != null) radarr.add(item.tmdbId, profile, folder)
        else if (!item.isMovie && sonarr != null) sonarr.add(item, seasons, profile, folder, saved.animeFolder)
        else throw WishException(WishTexts.missing(item))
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
    fun missing(item: WishItem): String = if (item.isMovie) "Für Filme brauchst du Seerr oder Radarr" else "Für Serien brauchst du Seerr oder Sonarr"

    /** Steht ohne Seerr auf der leeren Seite. */
    fun hint(hasRadarr: Boolean, hasSonarr: Boolean): String =
        "Such oben nach ${if (hasRadarr && hasSonarr) "einem Film oder einer Serie" else if (hasSonarr) "einer Serie" else "einem Film"}. Was gerade lädt, siehst du dann hier."

    fun season(season: WishSeason): String = "Staffel ${season.number}" + (state(season.state) ?: season.episodes.takeIf { it > 0 }?.let { "$it Folgen" })?.let { " · $it" }.orEmpty()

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
