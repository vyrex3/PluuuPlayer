package app.pluuu.kit

import java.text.Collator
import java.util.Locale
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable

/** Ein Jahr oder ein ganzes Jahrzehnt. */
data class Era(val first: Int, val last: Int = first) {
    val title: String get() = if (first == last) "$first" else "${first}er"
    val years: IntRange get() = first..last

    companion object {
        /** Das laufende Jahrzehnt Jahr für Jahr, davor ganze Jahrzehnte. So bleibt die Auswahl auch mit der Fernbedienung kurz. */
        fun choices(years: List<Int>): List<Era> {
            val known = years.filter { it > 1800 }.distinct().sortedDescending()
            val border = (known.firstOrNull() ?: return emptyList()) / 10 * 10
            return known.filter { it >= border }.map { Era(it) } + known.filter { it < border }.map { it / 10 * 10 }.distinct().map { Era(it, it + 9) }
        }
    }
}

enum class WatchState(val title: String, internal val filter: String?) { All("Alle", null), Unplayed("Ungesehen", "IsUnplayed"), Started("Angefangen", "IsResumable"), Played("Gesehen", "IsPlayed") }

/**
 * Welche Titel einer Liste zu sehen sind.
 * @param rating Altersfreigabe, genau wie sie der Server nennt.
 */
data class TitleFilter(val watched: WatchState = WatchState.All, val onlyFavorites: Boolean = false, val era: Era? = null, val rating: String? = null) {
    val isActive: Boolean get() = this != TitleFilter()

    /**
     * Dieselbe Auswahl auf dem Gerät, für Ordner, die der Server nicht filtern kann.
     * @param startedSeries Serien, von denen schon etwas gesehen ist. Am Titel selbst steht das nicht.
     */
    fun includes(item: JellyfinItem, startedSeries: Set<String> = emptySet()): Boolean {
        val fits = when (watched) {
            WatchState.All -> true
            WatchState.Unplayed -> !item.isPlayed
            WatchState.Played -> item.isPlayed
            WatchState.Started -> if (item.kind == ItemKind.Series) item.id in startedSeries else !item.isPlayed && item.resumeSeconds > 0
        }
        return fits && (!onlyFavorites || item.isFavorite) && (era == null || (item.productionYear ?: 0) in era.years) && (rating == null || rating == item.officialRating)
    }

    // Welche Serien angefangen sind, steht schon in den Kennungen.
    internal fun parameters(isStarted: Boolean): Query = listOfNotNull(watched.filter?.takeIf { !isStarted }, if (onlyFavorites) "IsFavorite" else null).map { "filters" to it } +
        era?.years.orEmpty().map { "years" to "$it" } + ("officialRatings" to rating)
}

private fun IntRange?.orEmpty(): Iterable<Int> = this ?: emptyList()

/** Was es in einer Liste zum Filtern gibt. */
data class FilterChoices(val genres: List<String> = emptyList(), val eras: List<Era> = emptyList(), val ratings: List<String> = emptyList())

@Serializable
private data class FoundFilters(val genres: List<String>? = null, val officialRatings: List<String>? = null, val years: List<Int>? = null)

private val digits = Regex("[0-9]+")

/** „FSK-6“ vor „FSK-12“. */
private fun sorted(values: List<String>?): List<String> {
    val order = Collator.getInstance(Locale.GERMAN)
    return values.orEmpty().filter { it.isNotEmpty() }.sortedWith { a, b -> order.compare(a.replace(digits) { it.value.padStart(6, '0') }, b.replace(digits) { it.value.padStart(6, '0') }) }
}

/** Jahre, Altersfreigaben und Genres, die in dieser Liste vorkommen. */
suspend fun JellyfinClient.filterChoices(parentId: String?, types: List<String>): FilterChoices {
    val found = send<FoundFilters>("GET", "/Items/Filters", userQuery + types.map { "includeItemTypes" to it } + ("parentId" to parentId))
    return FilterChoices(sorted(found.genres), Era.choices(found.years.orEmpty()), sorted(found.officialRatings))
}

/** Serien, von denen schon etwas gesehen ist und noch etwas fehlt. Neueste zuerst. */
suspend fun JellyfinClient.startedSeries(): List<String> = coroutineScope {
    val next = async { nextUp(200) }
    (resumeItems(listOf("Episode"), 200) + next.await()).mapNotNull { it.seriesId }.distinct()
}

/** Macht aus Abfragen solche, die der Server versteht. Ob eine Serie gesehen ist, weiß er nur, wenn er nach nichts anderem gefragt wird. */
suspend fun JellyfinClient.resolved(queries: List<TitleQuery>): List<TitleQuery> {
    var started: List<String>? = null
    return queries.flatMap { query ->
        if (query.filter.watched == WatchState.All || query.types.isEmpty()) listOf(query) else query.types.flatMap { type ->
            val single = query.copy(types = listOf(type))
            if (type != "Series" || query.filter.watched != WatchState.Started) listOf(single) else {
                // Die Kennungen stehen in der Adresse, deshalb höchstens hundert auf einmal.
                (started ?: startedSeries().also { started = it }).chunked(100).map { single.copy(ids = it) }
            }
        }
    }
}

/** Sammlungen und Wiedergabelisten, alle oder passend zu einem Suchwort. Listen mit Musik kann die App nicht abspielen. */
suspend fun JellyfinClient.lists(type: String, term: String? = null, limit: Int = 200): List<JellyfinItem> =
    items(types = listOf(type), searchTerm = term, limit = limit).items.filter { it.mediaType != "Audio" }

/** Inhalt einer Wiedergabeliste in ihrer Reihenfolge, nur was die App abspielen kann. */
suspend fun JellyfinClient.playlistItems(playlistId: String): List<JellyfinItem> {
    val found = mutableListOf<JellyfinItem>()
    val known = mutableSetOf<String>()
    while (true) {
        val page = send<ItemsPage>("GET", "/Playlists/$playlistId/Items", userQuery + listOf("startIndex" to "${found.size}", "limit" to "200")).items
        found += page
        val isNew = known.addAll(page.map { it.id })
        if (page.size < 200 || !isNew) break
    }
    return found.filter { it.isPlayable }.distinctBy { it.id }
}
