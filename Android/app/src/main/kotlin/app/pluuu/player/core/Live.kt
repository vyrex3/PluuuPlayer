package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.CHANNEL_PAGE
import app.pluuu.kit.Guide
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.LiveProgram
import app.pluuu.kit.channels
import app.pluuu.kit.guideEnd
import app.pluuu.kit.programs
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** Was auf der Seite „Live-TV" zuletzt eingestellt war. */
@Serializable
data class LiveChoice(val showsGuide: Boolean = false, val onlyFavorites: Boolean = false)

/**
 * Sender und Programm. Die Sender kommen seitenweise, das Programm nur für die, die gerade zu sehen sind. So steht die Seite auch bei
 * tausenden Sendern nach einem Augenblick da.
 */
class LiveModel(private val client: JellyfinClient, private val scope: CoroutineScope) {
    private class Known(val programs: List<LiveProgram>, val from: Instant, val to: Instant, val loadedAt: Long)

    var channels by mutableStateOf<List<JellyfinItem>?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var isLoading by mutableStateOf(false)
        private set

    /** Warum es gerade kein Programm gibt. Die Sender gehen trotzdem. */
    var programFailure by mutableStateOf<String?>(null)
        private set

    /** So weit reicht das Programm, höchstens zwei Wochen. Bis der Server es sagt, gilt eine Woche. */
    var end by mutableStateOf<Instant>(Instant.now().plusSeconds(7 * DAY))
        private set

    private val known = mutableStateMapOf<String, Known>()
    private val wanted = LinkedHashMap<String, Pair<Instant, Instant>>()
    private var loadedAt = 0L
    private var pausedUntil = 0L
    private var isFetching = false
    private var opening: Job? = null

    /** Lädt weiter, auch wenn die Seite inzwischen zu ist. Beim nächsten Öffnen steht dann alles da. */
    fun open(isForced: Boolean = false) {
        if (isLoading || !isForced && System.currentTimeMillis() - loadedAt < 600_000) return
        isLoading = true
        failure = null
        opening = scope.launch {
            val key = client.cacheKey("sender")
            if (channels == null) channels = DiskCache.load<List<JellyfinItem>>(key)?.takeIf { it.isNotEmpty() }
            // Beim ersten Mal erscheint jede Seite sofort. Steht schon eine Liste da, bleibt sie bis zum Schluss stehen, damit nichts springt.
            val isFirst = channels == null
            try {
                val all = LinkedHashMap<String, JellyfinItem>()
                while (all.size < MOST) {
                    val (page, before) = withContext(Dispatchers.Default) { client.channels(all.size) } to all.size
                    // Mancher Server kennt keine Seiten und schickt immer alles.
                    page.items.forEach { all.putIfAbsent(it.id, it) }
                    if (isFirst) channels = sorted(all.values)
                    if (all.size == before || page.items.size < CHANNEL_PAGE && all.size >= (page.totalRecordCount ?: 0)) break
                }
                val complete = sorted(all.values)
                channels = complete
                loadedAt = System.currentTimeMillis()
                DiskCache.save(key, complete)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                // Mit einem Teil der Sender lässt sich mehr anfangen als mit einer Fehlermeldung.
                if (channels.isNullOrEmpty()) {
                    channels = null
                    failure = Formats.errorText(error)
                }
            } finally {
                isLoading = false
            }
            attempt { client.guideEnd() }?.let { end = it.coerceIn(Instant.now().plusSeconds(DAY), Instant.now().plusSeconds(14 * DAY)) }
        }
    }

    fun knows(channelId: String) = channels.orEmpty().any { it.id == channelId }

    /** Wartet, bis dieser Sender in der Liste steht. Beim Umschalten kurz nach dem Start ist sie oft noch nicht da. */
    suspend fun waitFor(channelId: String): Boolean {
        // Nach einem Fehler hilft vielleicht ein zweiter Versuch, eine bekannte Liste reicht.
        if (!knows(channelId)) open(isForced = true)
        while (!knows(channelId) && opening?.isActive == true) delay(50)
        return knows(channelId)
    }

    /** Der Sender eins weiter unten oder oben in der Liste. Nach dem letzten kommt der erste. Schaut man gerade Lieblingssender, bleibt es dabei. */
    fun neighbor(channelId: String, step: Int): JellyfinItem? {
        val all = channels.orEmpty()
        val favorites = all.filter { it.userData?.isFavorite == true }
        val list = if (Preferences.load<LiveChoice>("livetv")?.onlyFavorites == true && favorites.any { it.id == channelId }) favorites else all
        val index = list.indexOfFirst { it.id == channelId }
        return if (list.size < 2 || index < 0) null else list[(index + step).mod(list.size)]
    }

    private fun sorted(channels: Collection<JellyfinItem>) = channels.sortedBy { it.channelNumber?.toDoubleOrNull() ?: Double.POSITIVE_INFINITY }

    // Programm

    /** null: noch nicht geladen. */
    fun programs(channelId: String): List<LiveProgram>? = known[channelId]?.programs
    fun current(channelId: String, now: Instant = Instant.now()): LiveProgram? = Guide.current(programs(channelId).orEmpty(), now)
    fun next(channelId: String, now: Instant = Instant.now()): LiveProgram? = Guide.upcoming(programs(channelId).orEmpty(), now, 1).firstOrNull()

    /** Sender samt laufender Sendung, so wie der Player ihn braucht. */
    fun withProgram(channel: JellyfinItem) = channel.copy(currentProgram = current(channel.id))

    /** Sorgt dafür, dass für diese Sender in diesem Zeitraum Programm da ist. */
    fun need(channelIds: List<String>, start: Instant, end: Instant) {
        // Auf halbe Stunden gerundet. Sonst wäre eine Minute später schon wieder eine Minute zu wenig da.
        val from = Guide.halfHour(start)
        val to = Guide.halfHour(end).plusSeconds(1800)
        val now = System.currentTimeMillis()
        for (id in channelIds) {
            // Programmlisten ändern sich. Nach einer halben Stunde fragt die App noch einmal nach.
            val have = known[id]
            if (have != null && have.from <= from && have.to >= to && now - have.loadedAt < 1_800_000) continue
            wanted[id] = wanted[id]?.let { minOf(from, it.first) to maxOf(to, it.second) } ?: (from to to)
        }
        if (!isFetching && wanted.isNotEmpty() && now > pausedUntil) {
            isFetching = true
            scope.launch {
                try {
                    fetch()
                } finally {
                    isFetching = false
                }
            }
        }
    }

    private suspend fun fetch() {
        // Beim schnellen Scrollen sammelt sich so eine Anfrage an statt zwanzig.
        delay(120)
        while (wanted.isNotEmpty()) {
            val part = wanted.entries.toList().takeLast(PER_REQUEST).map { Triple(it.key, it.value.first, it.value.second) }
            part.forEach { wanted.remove(it.first) }
            // Der geladene Zeitraum bleibt zusammenhängend, auch nach einem Sprung zum nächsten Abend.
            val from = part.minOf { (id, start) -> known[id]?.to?.takeIf { it < start } ?: start }
            val to = part.maxOf { (id, _, end) -> known[id]?.from?.takeIf { it > end } ?: end }
            try {
                val found = withContext(Dispatchers.Default) { client.programs(part.map { it.first }, from, to).groupBy { it.channelId } }
                for ((id) in part) {
                    val old = known[id]
                    // Für diesen Zeitraum gilt nur noch die neue Auskunft. So verschwinden auch Sendungen, die der Anbieter gestrichen hat.
                    val kept = old?.programs.orEmpty().filter { it.end!! <= from || it.start!! >= to }
                    known[id] = Known(Guide.merged(kept, found[id].orEmpty()), minOf(from, old?.from ?: from), maxOf(to, old?.to ?: to), System.currentTimeMillis())
                }
                programFailure = null
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                programFailure = Formats.errorText(error)
                // Nicht gleich wieder fragen. Die Seite meldet sich nach einer Minute von selbst noch einmal.
                pausedUntil = System.currentTimeMillis() + 30_000
                wanted.clear()
            }
        }
    }

    private companion object {
        const val MOST = 20_000
        const val DAY = 86_400L
        const val PER_REQUEST = 40
    }
}
