package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.SearchRanking
import app.pluuu.kit.TitlePager
import app.pluuu.kit.TitleQuery
import app.pluuu.kit.TitleSort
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
    Live("Live-TV", Symbols.Broadcast, emptyList())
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
    var genre by mutableStateOf<String?>(null)
        private set
    var sort by mutableStateOf(TitleSort.Name)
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
            loadShelves()
            found.await()?.let { all -> genres = all.filter { !it.contains("anime", ignoreCase = true) } }
        }
    }

    fun show(genre: String?, sort: TitleSort) {
        if (genre == this.genre && sort == this.sort) return
        this.genre = genre
        this.sort = sort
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
                val pager = pager ?: makePager(sort, genre).also { pager = it }
                val page = pager.next(client::titles)
                items = items + page
                isFinished = pager.isFinished || page.isEmpty()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
        }
    }

    private suspend fun makePager(sort: TitleSort, genre: String?, limit: Int = 60): TitlePager {
        val types = category.types
        // Anime hat eine eigene Kategorie und soll bei Filmen und Serien nicht noch einmal auftauchen.
        if (category != Category.Anime) return TitlePager(listOf(TitleQuery(types, genre = genre, sort = sort)), limit) { !it.isAnime }
        if (animeLibraries == null) animeLibraries = attempt { client.libraries().filter { it.isVideoLibrary && it.title.contains("anime", ignoreCase = true) }.map { it.id } }
        val own = animeLibraries.orEmpty().sorted().map { TitleQuery(types, it, genre, sort = sort) }
        // Der Server kann nicht nach zwei Genres zugleich suchen, deshalb sortiert die App den Rest aus.
        if (genre != null) return if (own.isNotEmpty()) TitlePager(own, limit) else TitlePager(listOf(TitleQuery(types, genre = genre, sort = sort)), limit) { it.isAnime }
        return TitlePager(own + TitleQuery(types, genre = "Anime", sort = sort) + TitleQuery(types, tag = "anime", sort = sort), limit)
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
        if (category == Category.Anime || category == Category.Live) return null
        val items = attempt { client.resumeItems(listOf(if (category == Category.Movies) "Movie" else "Episode")) }.orEmpty()
        return if (items.isEmpty()) null else Shelf("weiter", ShelfKind.Resume, items, isWide = true)
    }

    private suspend fun shelf(id: String, kind: ShelfKind, name: String, sort: TitleSort): Shelf? =
        attempt { makePager(sort, null, 30).next(client::titles) }?.takeIf { it.isNotEmpty() }?.let { Shelf(id, kind, it.take(20), name) }
}

/** Senderliste mit den laufenden Sendungen. */
class LiveModel(private val client: JellyfinClient) {
    var channels by mutableStateOf<List<JellyfinItem>?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    private var loadedAt = 0L

    suspend fun open() {
        val key = client.cacheKey("sender")
        if (channels == null) channels = DiskCache.load(key)
        // Das Programm ändert sich laufend, öfter als einmal in der Minute aber nicht.
        if (System.currentTimeMillis() - loadedAt < 60_000) return
        try {
            val found = client.channels()
            channels = found
            failure = null
            loadedAt = System.currentTimeMillis()
            DiskCache.save(key, found)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            val text = Formats.errorText(error)
            if (channels == null) failure = text
        }
    }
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
        val (key, genreKey) = client.cacheKey("titel") to client.cacheKey("genres")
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
