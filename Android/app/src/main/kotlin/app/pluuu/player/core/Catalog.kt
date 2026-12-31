package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.CatalogAnswer
import app.pluuu.kit.CatalogClient
import app.pluuu.kit.CatalogEpisode
import app.pluuu.kit.CatalogException
import app.pluuu.kit.CatalogItem
import app.pluuu.kit.CatalogPage
import app.pluuu.kit.CatalogTarget
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import java.time.LocalDate
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** Eine Reihe aus dem Katalog mit ihren ersten Titeln. */
@Serializable
data class CatalogShelf(val id: String, val title: String, val items: List<CatalogItem>)

/** Sucht gerade eine Quelle. Höchstens eine zugleich. */
class CatalogSearch(val item: CatalogItem, val target: CatalogTarget) {
    var text by mutableStateOf("Einen Moment …")
        internal set
    var failure by mutableStateOf<String?>(null)
        internal set
    var isOver by mutableStateOf(false)
        internal set
    internal var job: Job? = null

    fun cancel() {
        if (!isOver) job?.cancel()
        isOver = true
    }

    /** Endet, sobald gefunden, gescheitert oder abgebrochen. */
    internal suspend fun finished() {
        job?.join()
    }
}

/** „Erweiterte Suche & Entdecken“. Ist der Schalter aus, fragt hier niemand irgendetwas. */
class CatalogCenter(
    private val scope: CoroutineScope, private val client: () -> JellyfinClient?, private val connect: (JellyfinClient, String?) -> CatalogClient = { client, address -> CatalogClient(client, address) },
) {
    @Serializable
    data class Choice(val isOn: Boolean = false, val address: String? = null)

    @Serializable
    private data class Saved(val accounts: Map<String, Choice> = emptyMap())

    private var choice by mutableStateOf(Choice())
    var shelves by mutableStateOf<List<CatalogShelf>>(emptyList())
        private set
    var failure by mutableStateOf<String?>(null)
        private set

    /** null: noch nicht gefragt. */
    var isReachable by mutableStateOf<Boolean?>(null)
        private set
    var current by mutableStateOf<CatalogSearch?>(null)
        private set

    /** Gefunden: Titel in Jellyfin und ob die Quelle schon geprüft ist. */
    var found: (JellyfinItem, Boolean) -> Unit = { _, _ -> }
    private var known: CatalogClient? = null
    private var loadedAt = 0L
    private var loading: Job? = null

    /** Welche Folge hinter einer Kennung in Jellyfin steckt, für die nächste Folge. */
    private val played = mutableMapOf<String, Triple<CatalogItem, Int, Int>>()

    init {
        restart()
    }

    // Schalter. Gilt für diesen Benutzer auf diesem Server.

    val isOn: Boolean get() = choice.isOn
    val address: String? get() = choice.address
    private val account: String? get() = client()?.let { client -> client.credentials?.let { "${client.baseUrl}|${it.userId}" } }

    fun set(isOn: Boolean) = save(choice.copy(isOn = isOn))

    /** Leer: die übliche Adresse neben Jellyfin. */
    fun changeAddress(address: String) = save(choice.copy(address = address.trim().ifEmpty { null }))

    private fun save(wanted: Choice) {
        val account = account ?: return
        if (wanted == choice) return
        Preferences.save("entdecken", Saved((Preferences.load<Saved>("entdecken") ?: Saved()).accounts + (account to wanted)))
        restart()
        load()
    }

    /** Vergisst alles Geladene, beendet, was noch läuft, und liest die Einstellung des Kontos. Ein Film im Player bleibt davon unberührt. */
    fun restart() {
        current?.cancel()
        loading?.cancel()
        current = null
        loading = null
        known = null
        shelves = emptyList()
        failure = null
        isReachable = null
        loadedAt = 0
        played.clear()
        choice = account?.let { Preferences.load<Saved>("entdecken")?.accounts?.get(it) } ?: Choice()
    }

    private fun connection(): CatalogClient {
        if (!isOn) throw CancellationException("Ausgeschaltet")
        return known ?: connect(client() ?: throw CatalogException("login"), address).also { known = it }
    }

    // Katalog

    /** Alle Reihen für die Startseite. Nach einer halben Stunde neu. */
    fun load(isForced: Boolean = false) {
        val client = client() ?: return
        if (!isOn || loading?.isActive == true || !isForced && System.currentTimeMillis() - loadedAt < 1_800_000) return
        // Die Meldung von vorhin sähe sonst aus wie die neue Antwort.
        if (isForced) {
            failure = null
            isReachable = null
        }
        loading = scope.launch {
            val key = client.cacheKey("katalog")
            if (shelves.isEmpty()) DiskCache.load<List<CatalogShelf>>(key)?.let { if (shelves.isEmpty()) shelves = it }
            try {
                val catalog = connection()
                catalog.check()
                isReachable = true
                val fresh = coroutineScope { catalog.rows().map { row -> async { attempt { catalog.row(row.id) }?.let { CatalogShelf(row.id, row.title, it.items) } } }.awaitAll() }.filterNotNull().filter { it.items.isNotEmpty() }
                failure = null
                if (fresh.isEmpty()) return@launch
                shelves = fresh
                loadedAt = System.currentTimeMillis()
                DiskCache.save(key, fresh)
            } catch (error: CatalogException) {
                failure = error.message
                isReachable = false
            }
        }
    }

    suspend fun row(id: String, page: Int): CatalogPage = connection().row(id, page)
    suspend fun search(term: String, page: Int = 1): CatalogPage = connection().search(term, page)
    suspend fun details(item: CatalogItem): CatalogItem = connection().details(item)
    suspend fun episodes(item: CatalogItem, season: Int): List<CatalogEpisode> = connection().episodes(item.tmdbId, season)

    // Abspielen

    /** Die Folge nach dieser, falls sie über den Katalog lief und Jellyfin selbst keine weitere kennt. */
    suspend fun episodeAfter(itemId: String?): Pair<CatalogItem, CatalogEpisode>? {
        val (item, season, episode) = played[itemId ?: return null]?.takeIf { isOn } ?: return null
        val today = LocalDate.now().toString()
        for (number in listOf(season, season + 1)) {
            val all = attempt { episodes(item, number) } ?: return null
            all.firstOrNull { (number > season || it.episode > episode) && !it.isUpcoming(today) }?.let { return item to it }
        }
        return null
    }

    /** Sucht eine Quelle und meldet sie mit [found]. Ein zweiter Druck auf dasselbe tut nichts. */
    fun play(item: CatalogItem, season: Int? = null, episode: Int? = null) {
        val server = client() ?: return
        if (!isOn) return
        val target = CatalogTarget(item.type, item.tmdbId, item.tvdbId, season, episode)
        current?.takeIf { !it.isOver }?.let { if (it.target == target) return else it.cancel() }
        val search = CatalogSearch(item, target)
        current = search
        search.job = scope.launch {
            var request: String? = null
            var opened: CatalogClient? = null
            try {
                val service = connection().also { opened = it }
                var answer = service.resolve(target)
                var misses = 0
                while (answer.status !in setOf("ready", "failed")) {
                    val id = answer.requestId ?: throw CatalogException("error")
                    request = id
                    search.text = answer.text
                    delay((answer.retryAfter ?: 5).coerceIn(1, 60) * 1000L)
                    answer = try {
                        service.status(id).also { misses = 0 }
                    } catch (error: CatalogException) {
                        // Ein kurzer Aussetzer im Netz beendet die Suche auf dem Server nicht.
                        if (error.code !in setOf("offline", "upstream") || ++misses > 4) throw error
                        answer
                    }
                }
                request = null
                search.text = answer.text
                val playable = server.item(answer.playable())
                if (season != null && episode != null) played[playable.id] = Triple(item, season, episode)
                search.isOver = true
                found(playable, answer.isChecked)
            } catch (error: CancellationException) {
                search.isOver = true
                throw error
            } catch (error: CatalogException) {
                search.fail(error.message)
            } catch (error: JellyfinException) {
                search.fail(Formats.errorText(error))
            } finally {
                // Auf dem Server soll danach niemand weitersuchen. Dieser Auftrag ist schon abgebrochen, deshalb ein neuer.
                val (open, service) = request to opened
                if (open != null && service != null) scope.launch { attempt { service.cancel(open) } }
            }
        }
    }

    /** Beendet die Suche und schließt ihr Fenster. */
    fun close() {
        current?.cancel()
        current = null
    }

    private fun CatalogAnswer.playable(): String = itemId?.takeIf { status == "ready" } ?: throw CatalogException(code ?: "error", retryAfter)

    private fun CatalogSearch.fail(text: String?) {
        failure = text
        isOver = true
    }
}
