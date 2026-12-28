package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.PausedTitle
import app.pluuu.kit.Ticks
import app.pluuu.kit.TrackerCatalog
import app.pluuu.kit.TrackerException
import app.pluuu.kit.TrackerFailure
import app.pluuu.kit.TrackerService
import app.pluuu.kit.UserData
import java.io.IOException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

/**
 * Weiterschauen, wo Trakt, Simkl oder WeTrakr aufgehört haben. Je Dienst in den Einstellungen einschaltbar. Es gilt immer der neueste Stand:
 * Wer danach noch einmal direkt über Jellyfin geschaut hat, macht dort weiter.
 */
class ResumeCenter(private val trackers: TrackerCenter, private val discover: DiscoverCenter) {
    private class Mark(val progress: Double, val at: Long, val runtime: Double?)

    private var marks by mutableStateOf<Map<String, Mark>>(emptyMap())

    /** Reihe für die Startseite. null, wenn kein Dienst eingeschaltet ist oder nichts angefangen ist. */
    var shelf by mutableStateOf<Shelf?>(null)
        private set

    /** Was es auf dem Server nicht gibt, sucht die App erst nach einer Viertelstunde wieder. */
    private val missing = mutableMapOf<String, Long>()
    private var client: JellyfinClient? = null
    private var loadedAt = 0L
    private var loadedFor = ""
    private var loadedVersion = 0

    /** Eingeschaltete Dienste. Ändert sich etwas daran, lädt die Startseite neu. */
    val services: List<TrackerService> get() = TrackerService.entries.filter { TrackerCatalog.keepsPosition(it) && trackers.isConnected(it) && trackers.account(it).resumes }

    /** Holt die Stände, höchstens alle zwei Minuten, und immer, wenn sich auf dem Server etwas geändert hat ([version]). */
    suspend fun load(client: JellyfinClient, version: Int, isForced: Boolean = false) {
        if (this.client !== client) forget()
        this.client = client
        val services = services
        val names = services.joinToString(" und ")
        if (!isForced && version == loadedVersion && names == loadedFor && System.currentTimeMillis() - loadedAt < 120_000) return
        loadedVersion = version
        if (services.isEmpty()) {
            loadedFor = names
            shelf = null
            marks = emptyMap()
            return
        }
        // Was gerade geschaut wurde, soll der Dienst schon kennen.
        trackers.settle()
        val answers = coroutineScope { services.map { async { paused(it) } }.awaitAll() }
        // Antwortet gerade kein Dienst, gilt der letzte Stand weiter.
        if (answers.all { it == null }) return
        val titles = answers.flatMap { it.orEmpty() }.sortedByDescending { it.at }.take(30)
        val found = LinkedHashMap<String, Pair<JellyfinItem, Mark>>()
        for (part in titles.chunked(5)) {
            val items = coroutineScope { part.map { async { find(it, client) } }.awaitAll() }
            for ((title, item) in part zip items) {
                // Zwei Dienste können denselben Titel nennen. Der neuere Stand kam zuerst.
                if (item == null || item.id in found) continue
                found[item.id] = item to Mark(title.progress, title.at, title.item.minutes?.takeIf { title.item.isMovie }?.let { it * 60.0 })
            }
        }
        marks = found.mapValues { it.value.second }
        // Was inzwischen auf dem Server zu Ende geschaut wurde, gehört nicht mehr in die Reihe.
        val items = found.values.map { apply(it.first) }.filter { it.resumeSeconds > 5 }
        shelf = if (items.isEmpty()) null else Shelf("weiter-dienste", ShelfKind.Named, items, "Weiterschauen mit $names", isWide = true)
        loadedFor = names
        loadedAt = System.currentTimeMillis()
    }

    fun forget() {
        marks = emptyMap()
        missing.clear()
        shelf = null
        client = null
        loadedAt = 0
        loadedFor = ""
    }

    /** Derselbe Titel, mit der Stelle des Dienstes, falls die neuer ist als die auf dem Server. */
    fun apply(item: JellyfinItem): JellyfinItem {
        val mark = marks[item.id] ?: return item
        if ((item.userData?.lastPlayedAt ?: 0) >= mark.at) return item
        val seconds = PausedTitle.seconds(mark.progress, item.runtimeSeconds ?: mark.runtime) ?: return item
        return item.copy(userData = (item.userData ?: UserData()).copy(playbackPositionTicks = Ticks.from(seconds), playedPercentage = mark.progress))
    }

    private suspend fun paused(service: TrackerService): List<PausedTitle>? = try {
        trackers.token(service)?.let { TrackerCatalog(trackers.client(service)).paused(it) }
    } catch (error: TrackerException) {
        if (error.failure == TrackerFailure.SignedOut) trackers.expire(service)
        null
    } catch (_: IOException) {
        null
    }

    private suspend fun find(title: PausedTitle, client: JellyfinClient): JellyfinItem? {
        val key = "${title.item.key}-${title.season}-${title.number}"
        if (System.currentTimeMillis() - (missing[key] ?: 0) < 900_000) return null
        val series = discover.findOnServer(title.item, client)
        val found = series?.let { known -> attempt { title.number?.let { client.episode(known.id, title.season ?: 1, it) } ?: if (title.number == null) client.item(known.id) else null } }
        if (found == null) missing[key] = System.currentTimeMillis()
        return found
    }
}
