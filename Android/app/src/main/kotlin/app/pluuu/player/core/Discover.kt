package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.DiscoverDetails
import app.pluuu.kit.DiscoverItem
import app.pluuu.kit.DiscoverPage
import app.pluuu.kit.DiscoverRow
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.TitleMatcher
import app.pluuu.kit.TrackerCatalog
import app.pluuu.kit.TrackerException
import app.pluuu.kit.TrackerFailure
import app.pluuu.kit.TrackerService
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

enum class DiscoverFilter(val title: String) { All("Alles"), Movies("Filme"), Shows("Serien") }

/** Bereich „Erkunden“: die Kataloge der Tracker und was davon auf dem eigenen Server liegt. */
class DiscoverCenter(private val trackers: TrackerCenter, private val titles: TitleIndex, private val scope: CoroutineScope) {
    @Serializable
    data class Choice(val service: TrackerService = TrackerService.Trakt, val filter: DiscoverFilter = DiscoverFilter.All, val onlyServer: Boolean = false)

    private val models = mutableMapOf<TrackerService, DiscoverModel>()
    val library = TrackerLibrary(TrackerService.Trakt, trackers)
    private var owned by mutableStateOf<TitleMatcher?>(null)
    private var indexed: List<JellyfinItem>? = null
    private var saved by mutableStateOf(Preferences.load<Choice>("erkunden") ?: Choice())

    init {
        trackers.onSession = {
            model(it).sessionChanged()
            if (it == TrackerService.Trakt) library.forget()
        }
    }

    val services: List<TrackerService> get() = TrackerCatalog.services.filter(trackers::isAvailable)

    /** Zuletzt gewählter Dienst und Filter. */
    var chosen: Choice
        get() = saved
        set(value) {
            saved = value
            background.launch { Preferences.save("erkunden", value) }
        }

    fun model(service: TrackerService) = models.getOrPut(service) { DiscoverModel(service, trackers, scope) }

    /** Ohne die Titelliste wüsste die App nicht, was davon auf dem eigenen Server liegt. */
    suspend fun prepare(client: JellyfinClient) {
        titles.open(client)
        val items = titles.items
        if (indexed === items) return
        indexed = items
        owned = withContext(Dispatchers.Default) { TitleMatcher(items) }
    }

    /** Titel auf dem Server, soweit die App ihn schon kennt. Fragt nicht nach. */
    fun onServer(item: DiscoverItem): JellyfinItem? = owned?.find(item)

    /** Sucht den Titel auf dem Server. Manche Plugins finden dabei auch, was in keiner Mediathek steht. */
    suspend fun findOnServer(item: DiscoverItem, client: JellyfinClient): JellyfinItem? {
        prepare(client)
        onServer(item)?.let { return it }
        return listOfNotNull(item.title, item.otherTitle).map { if (item.isMovie) it else TitleMatcher.seriesTitle(it) }.distinct()
            .firstNotNullOfOrNull { name -> attempt { client.lookup(name, item.isMovie) }?.let { TitleMatcher(it).find(item) } }
    }

    /** Adresse eines Bildes. Bei Prüfungen kommen auch die Bilder vom Beispielserver. */
    fun picture(url: String?): String? = trackers.stage?.let { url?.replaceFirst("https://", it) } ?: url
}

/** Die eigene Bibliothek bei Trakt: Merkliste, Sammlung, Gesehenes, Bewertungen und selbst angelegte Listen. */
class TrackerLibrary(private val service: TrackerService, private val trackers: TrackerCenter) {
    var rows by mutableStateOf<List<Pair<DiscoverRow, DiscoverPage>>>(emptyList())
        private set
    var isLoading by mutableStateOf(false)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    private var loadedAt = 0L

    suspend fun load(isForced: Boolean = false) {
        if (isLoading || !isForced && System.currentTimeMillis() - loadedAt < 10 * 60_000) return
        isLoading = true
        failure = null
        try {
            val token = trackers.token(service) ?: return
            val catalog = TrackerCatalog(trackers.client(service))
            val found = mutableListOf<Pair<DiscoverRow, DiscoverPage>>()
            // Nacheinander, denn Trakt begrenzt, wie oft man fragen darf. Jede Reihe steht da, sobald sie kommt.
            for (row in TrackerCatalog.library(service) + catalog.ownLists(token)) {
                val page = catalog.load(row, 1, token)
                if (page.items.isEmpty()) continue
                found += row to page
                if (rows.size < found.size) rows = found.toList()
            }
            rows = found
            loadedAt = System.currentTimeMillis()
        } catch (error: TrackerException) {
            failure = Formats.trackerError(error)
            if (error.failure == TrackerFailure.SignedOut) trackers.expire(service)
        } catch (error: IOException) {
            failure = Formats.trackerError(error)
        } finally {
            isLoading = false
        }
    }

    fun forget() {
        rows = emptyList()
        loadedAt = 0
    }
}

/** Reihen eines Dienstes. Bleibt im Speicher, damit der Wechsel zwischen den Diensten sofort geht. */
class DiscoverModel(val service: TrackerService, private val trackers: TrackerCenter, private val scope: CoroutineScope) {
    @Serializable
    data class Saved(val pages: Map<String, DiscoverPage> = emptyMap(), val isConnected: Boolean = false)

    val rows = TrackerCatalog.rows(service)
    private val pages = mutableStateMapOf<String, DiscoverPage>()
    private val cacheKey = "erkunden-$service"
    private var loadedAt = 0L
    private var run = 0

    /** Ob die Seite gerade zu sehen ist. */
    var isShown = false

    var isLoading by mutableStateOf(false)
        private set

    /** Warum gar nichts zu sehen ist. Fehlt nur eine Reihe, bleibt sie einfach weg. */
    var failure by mutableStateOf<String?>(null)
        private set

    val isConnected: Boolean get() = trackers.isConnected(service)
    private val catalog get() = TrackerCatalog(trackers.client(service))

    fun page(row: DiscoverRow): DiscoverPage? = if (row.needsLogin && !isConnected) null else pages[row.id]
    fun isOnWatchlist(item: DiscoverItem) = pages[DiscoverRow.WATCHLIST]?.items?.any { it.key == item.key } == true

    /** Nach dem An- oder Abmelden gelten die eigenen Listen nicht mehr. Was noch unterwegs ist, gehört zum alten Stand. */
    fun sessionChanged() {
        run++
        isLoading = false
        loadedAt = 0
        for (row in rows) if (row.needsLogin) pages.remove(row.id)
        save()
        if (isShown) open()
    }

    fun open(isForced: Boolean = false) {
        if (isLoading || !isForced && System.currentTimeMillis() - loadedAt < 15 * 60_000) return
        val mine = ++run
        isLoading = true
        failure = null
        scope.launch {
            // Die Listen vom letzten Mal stehen sofort da. Im Hintergrund kommen die neuen.
            if (pages.isEmpty()) {
                val saved = DiskCache.load<Saved>(cacheKey)
                if (mine == run && saved != null) for (row in rows) if (!row.needsLogin || saved.isConnected && isConnected) saved.pages[row.id]?.let { pages[row.id] = it }
            }
            var problem: String? = null
            var isAny = false
            try {
                catalog.loadAll(rows, trackers.token(service)) { row, page, error ->
                    if (mine != run) return@loadAll
                    if (page != null) {
                        isAny = true
                        pages[row.id] = page
                    } else {
                        problem = problem ?: Formats.trackerError(error)
                        if ((error as? TrackerException)?.failure == TrackerFailure.SignedOut) trackers.expire(service)
                    }
                }
            } catch (error: TrackerException) {
                problem = Formats.trackerError(error)
            } catch (error: IOException) {
                problem = Formats.trackerError(error)
            }
            if (mine != run) return@launch
            isLoading = false
            if (pages.values.all { it.items.isEmpty() }) failure = problem
            if (isAny) {
                loadedAt = System.currentTimeMillis()
                save()
            }
        }
    }

    private fun save() = Saved(pages.toMap(), isConnected).let { DiskCache.save(cacheKey, it) }

    /** Weitere Seiten einer Reihe für „Alle anzeigen“. */
    suspend fun load(row: DiscoverRow, page: Int): DiscoverPage = catalog.load(row, page, if (row.needsLogin) trackers.token(service) else null)
    suspend fun search(term: String, page: Int): DiscoverPage = catalog.search(term, page, if (TrackerCatalog.searchNeedsLogin(service)) trackers.token(service) else null)
    suspend fun details(item: DiscoverItem): DiscoverDetails = catalog.details(item)

    suspend fun setWatchlist(item: DiscoverItem, isOn: Boolean) {
        catalog.setWatchlist(item, isOn, trackers.token(service) ?: return)
        val others = pages[DiscoverRow.WATCHLIST]?.items.orEmpty().filter { it.key != item.key }
        val items = if (isOn) listOf(item.copy(note = null, date = null, episode = null)) + others else others
        pages[DiscoverRow.WATCHLIST] = DiscoverPage(items, items.size)
        save()
    }

    suspend fun rate(item: DiscoverItem, stars: Int) {
        trackers.token(service)?.let { catalog.rate(item, stars, it) }
    }

    /** Irgendein Titel aus den geladenen Reihen. */
    fun surprise(isWanted: (DiscoverItem) -> Boolean): DiscoverItem? = pages.values.flatMap { it.items }.distinctBy { it.key }.filter(isWanted).randomOrNull()
}
