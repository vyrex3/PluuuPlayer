package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.FilterChoices
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.SearchRanking
import app.pluuu.kit.TitleFilter
import app.pluuu.kit.TitlePager
import app.pluuu.kit.TitleQuery
import app.pluuu.kit.TitleSort
import app.pluuu.kit.WatchState
import app.pluuu.kit.filterChoices
import app.pluuu.kit.lists
import app.pluuu.kit.playlistItems
import app.pluuu.kit.resolved
import app.pluuu.kit.startedSeries
import app.pluuu.player.design.StyleWords
import app.pluuu.player.design.Symbols
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** Bereiche, nach denen die App alle Mediatheken sortiert. */
@Serializable
enum class Category(val title: String, val symbol: String, val types: List<String>) {
    Movies("Filme", Symbols.Film, listOf("Movie")), Series("Serien", Symbols.Television, listOf("Series")), Anime("Anime", Symbols.SparklesTv, listOf("Series", "Movie")),
    Live("Live-TV", Symbols.Broadcast, emptyList()), Favorites("Favoriten", Symbols.Heart, emptyList());

    /**
     * Ob ein Suchtreffer in diesen Bereich gehört.
     * @param anime Kennungen der Titel, die Anime sind. An einer Folge selbst steht das nicht.
     */
    fun includes(item: JellyfinItem, anime: Set<String>): Boolean {
        val isAnime = item.isAnime || item.id in anime || item.seriesId in anime
        return when (this) {
            Movies -> item.kind == ItemKind.Movie && !isAnime
            Series -> item.kind in setOf(ItemKind.Series, ItemKind.Season, ItemKind.Episode) && !isAnime
            Anime -> isAnime && item.kind != ItemKind.Collection
            Live, Favorites -> false
        }
    }
}

val TitleSort.title: String
    get() = when (this) {
        TitleSort.Name -> "Name"
        TitleSort.Newest -> "Neu dazugekommen"
        TitleSort.Rating -> "Bewertung"
        TitleSort.Year -> "Erscheinungsjahr"
    }

@Serializable
enum class ShelfKind { Resume, NextUp, Latest, Named }

/** Eine Reihe auf der Startseite oder in einer Kategorie. */
@Serializable
data class Shelf(val id: String, val kind: ShelfKind, val items: List<JellyfinItem>, val name: String = "", val isWide: Boolean = false) {
    fun title(words: StyleWords) = when (kind) {
        ShelfKind.Resume -> words.resume
        ShelfKind.NextUp -> words.nextUp
        ShelfKind.Latest -> words.latest.replace("{0}", name)
        ShelfKind.Named -> name
    }
}

/** Führt etwas aus und liefert bei Fehlern null. Ein Abbruch bleibt ein Abbruch. */
suspend fun <T> attempt(action: suspend () -> T): T? = try {
    action()
} catch (error: CancellationException) {
    throw error
} catch (_: Exception) {
    null
}

/** Dieselben Titel mit frischem Stand, damit Häkchen und Balken nach dem Anschauen stimmen. */
suspend fun JellyfinClient.withFreshStates(items: List<JellyfinItem>): List<JellyfinItem> {
    val states = if (items.isEmpty()) null else attempt { states(items.map { it.id }) }
    return if (states == null) items else items.map { if (it.id in states) it.copy(userData = states[it.id]) else it }
}

/** Startseite. Bleibt im Speicher, damit der Weg zurück sofort geht. */
class HomeModel(private val client: JellyfinClient) {
    var shelves by mutableStateOf<List<Shelf>?>(null)
        private set
    var isComplete by mutableStateOf(false)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    private var loadedVersion: Int? = null

    suspend fun load(version: Int, isForced: Boolean = false) {
        if (loadedVersion == version && !isForced && failure == null) return
        loadedVersion = version
        failure = null
        val key = client.cacheKey("start")
        // Die Seite vom letzten Mal steht sofort da. Im Hintergrund holt die App den neuen Stand.
        if (shelves == null) DiskCache.load<List<Shelf>>(key)?.takeIf { it.isNotEmpty() }?.let {
            shelves = it
            isComplete = true
        }
        try {
            coroutineScope {
                val (resume, nextUp) = async { client.resumeItems() } to async { client.nextUp() }
                val libraries = client.libraries().filter { it.isVideoLibrary }
                val top = listOf(Shelf("resume", ShelfKind.Resume, resume.await(), isWide = true), Shelf("nextUp", ShelfKind.NextUp, nextUp.await(), isWide = true)).filter { it.items.isNotEmpty() }
                // Beim ersten Öffnen erscheint jede Reihe, sobald sie da ist. Beim Auffrischen bleibt die alte Seite stehen, bis alles geladen ist.
                val isFirst = shelves == null
                if (isFirst) shelves = top
                val loaded = arrayOfNulls<Shelf>(libraries.size)
                libraries.mapIndexed { index, library ->
                    async {
                        loaded[index] = row(library)?.takeIf { it.items.isNotEmpty() }
                        if (isFirst) shelves = top + loaded.filterNotNull()
                    }
                }.forEach { it.await() }
                val complete = top + loaded.filterNotNull()
                shelves = complete
                isComplete = true
                DiskCache.save(key, complete)
            }
        } catch (error: Exception) {
            loadedVersion = null
            if (error is CancellationException) throw error
            if (shelves == null) failure = Formats.errorText(error)
        }
    }

    /** Mediatheken aus Plugins kennen oft kein „Neu hinzugefügt". Dann zeigt die Reihe ihre ersten Titel. */
    private suspend fun row(library: JellyfinItem): Shelf? =
        attempt { client.latest(library.id) }?.takeIf { it.isNotEmpty() }?.let { Shelf(library.id, ShelfKind.Latest, it, library.title) }
            ?: attempt { Shelf(library.id, ShelfKind.Named, client.titles(library, limit = 20).items, library.title) }
}

/** Sortierung und Filter einer Liste. */
data class ListChoice(val sort: TitleSort = TitleSort.Name, val isReversed: Boolean = false, val genre: String? = null, val filter: TitleFilter = TitleFilter()) {
    val isFiltered: Boolean get() = filter.isActive || genre != null
}

/** Inhalt einer Kategorie. Bleibt im Speicher, damit der Wechsel zwischen Kategorien sofort geht. */
class CategoryModel(val category: Category, private val client: JellyfinClient, private val scope: CoroutineScope) {
    var shelves by mutableStateOf<List<Shelf>>(emptyList())
        private set
    var genres by mutableStateOf<List<String>>(emptyList())
        private set
    var items by mutableStateOf<List<JellyfinItem>>(emptyList())
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var isFinished by mutableStateOf(false)
        private set
    var choice by mutableStateOf(ListChoice())
        private set
    var choices by mutableStateOf(FilterChoices())
        private set

    private var pager: TitlePager? = null
    private var animeLibraries: List<String>? = null
    private var loading: Job? = null
    private var loadedVersion: Int? = null
    private val cacheKey = client.cacheKey("kategorie-$category")

    /** Lädt beim ersten Mal alles und danach nur, wenn sich auf dem Server etwas geändert hat. */
    fun open(version: Int) {
        if (loadedVersion == version) return
        val isFirst = loadedVersion == null
        loadedVersion = version
        if (items.isEmpty()) loadMore() else scope.launch {
            val before = items
            val fresh = client.withFreshStates(before)
            // Inzwischen dazugekommene Titel kommen ohnehin frisch vom Server.
            if (items.take(before.size) == before) items = fresh + items.drop(before.size)
        }
        scope.launch {
            if (isFirst) DiskCache.load<List<Shelf>>(cacheKey)?.let { if (shelves.isEmpty()) shelves = it }
            val found = async { attempt { client.genres(category.types) } }
            val filters = async { attempt { client.filterChoices(null, category.types) } }
            loadShelves()
            filters.await()?.let { choices = it }
            found.await()?.let { all -> genres = all.filter { !it.contains("anime", ignoreCase = true) } }
        }
    }

    /** Ob ein Titel in dieser Kategorie steht, soweit sie schon geladen ist. */
    fun knows(id: String) = items.any { it.id == id } || shelves.any { shelf -> shelf.items.any { it.id == id } }

    fun show(wanted: ListChoice) {
        if (wanted == choice) return
        choice = wanted
        loading?.cancel()
        loading = null
        pager = null
        items = emptyList()
        isFinished = false
        loadMore()
    }

    fun loadMore() {
        if (loading?.isActive == true || isFinished) return
        failure = null
        loading = scope.launch {
            try {
                val pager = pager ?: wantedPager(choice).also { pager = it }
                val page = pager.next(client::titles)
                items = items + page
                isFinished = pager.isFinished || page.isEmpty()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
        }
    }

    /** Die Titel mit allem, was gerade ausgewählt ist. */
    private suspend fun wantedPager(choice: ListChoice): TitlePager {
        val (queries, includes) = selection(choice.sort, choice.genre)
        return TitlePager(client.resolved(queries.map { it.copy(isReversed = choice.isReversed, filter = choice.filter) }), includes = includes)
    }

    private suspend fun selection(sort: TitleSort, genre: String?): Pair<List<TitleQuery>, (JellyfinItem) -> Boolean> {
        val types = category.types
        // Anime hat eine eigene Kategorie und soll bei Filmen und Serien nicht noch einmal auftauchen.
        if (category != Category.Anime) return listOf(TitleQuery(types, genre = genre, sort = sort)) to { !it.isAnime }
        if (animeLibraries == null) animeLibraries = attempt { client.libraries().filter { it.isVideoLibrary && it.title.contains("anime", ignoreCase = true) }.map { it.id } }
        val own = animeLibraries.orEmpty().sorted().map { TitleQuery(types, it, genre, sort = sort) }
        // Der Server kann nicht nach zwei Genres zugleich suchen, deshalb sortiert die App den Rest aus.
        if (genre != null) return if (own.isNotEmpty()) own to { true } else listOf(TitleQuery(types, genre = genre, sort = sort)) to { it.isAnime }
        return (own + TitleQuery(types, genre = "Anime", sort = sort) + TitleQuery(types, tag = "anime", sort = sort)) to { true }
    }

    private suspend fun loadShelves() = coroutineScope {
        val found = listOf(
            async { resumeShelf() }, async { shelf("neu", ShelfKind.Latest, category.title, TitleSort.Newest) },
            async { shelf("beste", ShelfKind.Named, "Am besten bewertet", TitleSort.Rating) },
        ).mapNotNull { it.await() }
        if (found.isEmpty()) return@coroutineScope
        shelves = found
        DiskCache.save(cacheKey, found)
    }

    private suspend fun resumeShelf(): Shelf? {
        if (category != Category.Movies && category != Category.Series) return null
        val items = attempt { client.resumeItems(listOf(if (category == Category.Movies) "Movie" else "Episode")) }.orEmpty()
        return if (items.isEmpty()) null else Shelf("weiter", ShelfKind.Resume, items, isWide = true)
    }

    private suspend fun shelf(id: String, kind: ShelfKind, name: String, sort: TitleSort): Shelf? =
        attempt { selection(sort, null).let { (queries, includes) -> TitlePager(queries, 30, includes) }.next(client::titles) }?.takeIf { it.isNotEmpty() }?.let { Shelf(id, kind, it.take(20), name) }
}

/** Inhalt eines Ordners, einer Sammlung oder einer Wiedergabeliste. */
class FolderModel(val parent: JellyfinItem, private val client: JellyfinClient, private val scope: CoroutineScope) {
    var items by mutableStateOf<List<JellyfinItem>>(emptyList())
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var isFinished by mutableStateOf(false)
        private set
    var choice by mutableStateOf(ListChoice())
        private set
    var choices by mutableStateOf(FilterChoices())
        private set

    private var pager: TitlePager? = null
    private var loading: Job? = null
    private var loadedVersion: Int? = null

    /** Ob der Server die Titel nach ihrer Art herausgibt. Mediatheken aus Plugins können das oft nicht. */
    private var knowsTypes: Boolean? = null
    private val types = when (parent.collectionType) {
        "movies" -> listOf("Movie")
        "tvshows" -> listOf("Series")
        else -> emptyList()
    }

    fun open(version: Int) {
        if (loadedVersion == version) return
        val isFirst = loadedVersion == null
        loadedVersion = version
        if (!isFirst) {
            // Nach dem Anschauen stimmen die Häkchen wieder.
            scope.launch {
                val before = items
                val fresh = client.withFreshStates(before)
                if (items.take(before.size) == before) items = fresh + items.drop(before.size)
            }
            return
        }
        loadMore()
        if (!parent.isPlaylist) scope.launch { attempt { client.filterChoices(parent.id, types) }?.let { choices = it } }
    }

    fun show(wanted: ListChoice) {
        if (wanted == choice) return
        choice = wanted
        loading?.cancel()
        loading = null
        pager = null
        items = emptyList()
        isFinished = false
        loadMore()
    }

    fun loadMore() {
        if (loading?.isActive == true || isFinished) return
        failure = null
        loading = scope.launch {
            try {
                if (parent.isPlaylist) {
                    items = client.playlistItems(parent.id)
                    isFinished = true
                    return@launch
                }
                val pager = pager ?: makePager(choice).also { pager = it }
                val page = pager.next(client::titles)
                items = items + page
                isFinished = pager.isFinished || page.isEmpty()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
        }
    }

    private suspend fun makePager(choice: ListChoice): TitlePager {
        if (types.isNotEmpty() && knowsTypes == null) knowsTypes = client.titles(TitleQuery(types, parent.id), limit = 1).isNotEmpty()
        if (knowsTypes == true) return TitlePager(client.resolved(listOf(TitleQuery(types, parent.id, choice.genre, sort = choice.sort, isReversed = choice.isReversed, filter = choice.filter))))
        // Solche Ordner filtert die App selbst, der Server würde dort Falsches oder gar nichts liefern.
        val started = if (choice.filter.watched == WatchState.Started) client.startedSeries().toSet() else emptySet()
        return TitlePager(listOf(TitleQuery(emptyList(), parent.id, sort = choice.sort, isReversed = choice.isReversed, isDeep = false))) {
            choice.filter.includes(it, started) && (choice.genre == null || choice.genre in it.genres.orEmpty())
        }
    }
}

/** Alles mit einem Herz, dazu Wiedergabelisten und Sammlungen. */
suspend fun JellyfinClient.favoriteShelves(): List<Shelf> = coroutineScope {
    fun favorites(type: String) = async { titles(TitleQuery(listOf(type), filter = TitleFilter(onlyFavorites = true)), limit = 200) }
    // Fehlt dem Server eine dieser Arten, sollen die Favoriten trotzdem erscheinen.
    fun found(type: String) = async { attempt { lists(type) }.orEmpty() }
    listOf(
        Triple("Filme", false, favorites("Movie")), Triple("Serien", false, favorites("Series")), Triple("Folgen", true, favorites("Episode")), Triple("Videos", true, favorites("Video")),
        Triple("Playlists", false, found("Playlist")), Triple("Sammlungen", false, found("BoxSet")),
    ).map { (name, isWide, items) -> Shelf(name, ShelfKind.Named, items.await(), name, isWide) }.filter { it.items.isNotEmpty() }
}

/** Kennt alle Titel des Servers in Kurzform. Damit erscheinen Suchvorschläge schon beim ersten Buchstaben. */
class TitleIndex {
    var items: List<JellyfinItem> = emptyList()
        private set
    var genres by mutableStateOf<List<String>>(emptyList())
        private set
    private var opened: String? = null

    /** Liest die gemerkte Liste und erneuert sie höchstens alle paar Stunden. */
    suspend fun open(client: JellyfinClient) {
        val (key, genreKey) = client.cacheKey("titel-2") to client.cacheKey("genres")
        if (opened == key) return
        opened = key
        items = DiskCache.load(key) ?: emptyList()
        genres = DiskCache.load(genreKey) ?: emptyList()
        if (items.isNotEmpty() && DiskCache.age(key) < 4 * 3_600_000) return
        try {
            val found = client.titleIndex()
            if (opened != key) return
            items = found
            DiskCache.save(key, found)
            genres = client.genres(listOf("Movie", "Series")).also { DiskCache.save(genreKey, it) }
        } catch (_: JellyfinException) {
            // Ohne Verbindung beim nächsten Öffnen noch einmal versuchen.
            if (items.isEmpty()) opened = null
        }
    }

    fun close() {
        opened = null
        items = emptyList()
        genres = emptyList()
    }

    suspend fun matches(term: String, limit: Int = 30) = items.let { withContext(Dispatchers.Default) { SearchRanking.matches(it, term, limit) } }
    suspend fun correction(term: String) = items.let { withContext(Dispatchers.Default) { SearchRanking.correction(term, it) } }
}

/** Merkt sich die letzten Suchbegriffe auf diesem Gerät. */
class SearchHistory {
    var terms by mutableStateOf(Preferences.load<List<String>>("suchen").orEmpty())
        private set

    fun add(term: String) {
        if (term.length < 2) return
        terms = listOf(term) + terms.filter { !it.equals(term, ignoreCase = true) }.take(7)
        Preferences.save("suchen", terms)
    }

    fun clear() {
        terms = emptyList()
        Preferences.save("suchen", terms)
    }
}
