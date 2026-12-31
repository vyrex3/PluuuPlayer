package app.pluuu.kit

import java.text.Normalizer
import kotlinx.serialization.Serializable

/** Sortiert Suchtreffer so, wie man sie beim Tippen erwartet. */
object SearchRanking {
    /**
     * Titel, die mit der Eingabe beginnen, kommen zuerst, danach Treffer am Anfang eines Wortes, dann der Rest.
     * Derselbe Titel aus mehreren Mediatheken erscheint nur einmal.
     */
    fun ranked(items: List<JellyfinItem>, term: String): List<JellyfinItem> {
        val folded = TitleText.plain(term)
        return items.distinctBy { listOf(it.type, TitleText.plain(it.title), it.productionYear, it.seriesName) }.sortedBy { rank(it, folded) }
    }

    /** Titel, die sofort als Vorschlag passen: Die Eingabe steht am Anfang, an einem Wortanfang oder mittendrin. */
    fun matches(items: List<JellyfinItem>, term: String, limit: Int): List<JellyfinItem> {
        val words = TitleText.words(term)
        return if (words.isEmpty()) emptyList() else ranked(items.filter { fits(it, words) }, term).take(limit)
    }

    /** Alle Wörter kommen im Titel oder im Originaltitel vor, in beliebiger Reihenfolge. */
    fun fits(item: JellyfinItem, words: List<String>): Boolean = names(item).any { name -> words.all { it in name } }

    private fun names(item: JellyfinItem) = listOfNotNull(item.title, item.originalTitle).map(TitleText::plain)

    /** Der ähnlichste Titel bei einem Tippfehler, zum Beispiel „Neonregen" für „Neonrgen". */
    fun correction(input: String, items: List<JellyfinItem>): String? {
        val term = folded(input)
        if (term.length < 4) return null
        val allowed = if (term.length >= 8) 2 else 1
        var best: String? = null
        var bestDistance = Int.MAX_VALUE
        for (item in items) {
            val title = folded(item.title)
            // Beim Tippen fehlt oft noch das Ende, deshalb zählt nur der Anfang des Titels.
            for (length in term.length - 1..minOf(term.length + 1, title.length)) {
                val found = distance(term, title.take(length), minOf(allowed, bestDistance - 1)) ?: continue
                best = item.title
                bestDistance = found
            }
            if (bestDistance == 1) break
        }
        return best
    }

    /** Zahl der Tippfehler zwischen zwei Wörtern, null ab mehr als [limit]. */
    private fun distance(left: String, right: String, limit: Int): Int? {
        if (limit < 0) return null
        val row = IntArray(right.length + 1) { it }
        for (i in left.indices) {
            var diagonal = row[0]
            row[0] = i + 1
            for (j in right.indices) {
                val cost = minOf(diagonal + (if (left[i] == right[j]) 0 else 1), minOf(row[j], row[j + 1]) + 1)
                diagonal = row[j + 1]
                row[j + 1] = cost
            }
            if (row.min() > limit) return null
        }
        return row.last().takeIf { it <= limit }
    }

    private fun rank(item: JellyfinItem, term: String): Int {
        val names = names(item)
        return if (names.any { it.startsWith(term) }) 0 else if (names.any { " $term" in it }) 1 else if (names.any { term in it }) 2 else 3
    }

    private val accents = Regex("\\p{Mn}+")

    /** Kleinbuchstaben ohne Punkte und Akzente: "Föhn" wird "fohn". */
    internal fun folded(text: String): String = accents.replace(Normalizer.normalize(text, Normalizer.Form.NFD), "").lowercase()
}

@Serializable
enum class TitleSort { Name, Newest, Rating, Year }

/**
 * Beschreibt eine Auswahl von Titeln über alle Mediatheken hinweg.
 * @param isReversed Umgekehrte Reihenfolge, zum Beispiel Z bis A.
 * @param ids Nur diese Titel.
 * @param isDeep false: nur, was direkt in diesem Ordner liegt.
 */
data class TitleQuery(
    val types: List<String>, val parentId: String? = null, val genre: String? = null, val tag: String? = null, val sort: TitleSort = TitleSort.Name, val isReversed: Boolean = false,
    val filter: TitleFilter = TitleFilter(), val ids: List<String>? = null, val isDeep: Boolean = true,
) {
    internal val sortParameters: List<Pair<String, String?>>
        get() {
            val key = when (sort) {
                TitleSort.Newest -> "DateCreated"
                TitleSort.Rating -> "CommunityRating"
                TitleSort.Year -> "PremiereDate"
                TitleSort.Name -> "SortName"
            }
            val order = if ((sort == TitleSort.Name) != isReversed) "Ascending" else "Descending"
            // Bei Gleichstand bleibt die Reihenfolge fest, sonst kämen beim Blättern Titel doppelt.
            return listOf("sortBy" to key, "sortBy" to "SortName", "sortOrder" to order)
        }
}

/** Blättert durch mehrere Abfragen nacheinander und liefert jeden Titel nur einmal. */
class TitlePager(queries: List<TitleQuery>, private val limit: Int = 60, private val includes: (JellyfinItem) -> Boolean = { true }) {
    private val queries = ArrayDeque(queries)
    private val known = mutableSetOf<String>()

    /** Was die laufende Abfrage schon geliefert hat, auch Titel, die nicht passten. */
    private val seen = mutableSetOf<String>()
    private var startIndex = 0

    val isFinished: Boolean get() = queries.isEmpty()

    /** Die nächsten Titel. Leer nur dann, wenn es keine mehr gibt. */
    suspend fun next(load: suspend (TitleQuery, Int, Int) -> List<JellyfinItem>): List<JellyfinItem> {
        while (true) {
            val query = queries.firstOrNull() ?: return emptyList()
            val page = load(query, startIndex, limit)
            startIndex += page.size
            // Manche Plugins können nicht blättern und schicken immer dieselbe Seite. Ohne etwas Neues ist hier Schluss.
            val isNew = seen.addAll(page.map { it.id })
            if (page.size < limit || !isNew) {
                queries.removeFirst()
                startIndex = 0
                seen.clear()
            }
            val fresh = page.filter { includes(it) && known.add(it.id) }
            if (fresh.isNotEmpty()) return fresh
        }
    }
}
