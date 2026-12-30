package app.pluuu.kit

import java.net.URLEncoder
import java.time.Instant
import java.time.temporal.ChronoUnit
import kotlin.math.ceil
import kotlin.math.min
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable

/**
 * Vorschaubilder zum Spulen: Der Server legt viele kleine Bilder als Kacheln in große Bilder.
 * @param interval Abstand zweier Bilder in Millisekunden.
 */
@Serializable
data class TrickplayInfo(val width: Int = 0, val height: Int = 0, val tileWidth: Int = 0, val tileHeight: Int = 0, val thumbnailCount: Int = 0, val interval: Int = 0) {
    data class Place(val sheet: Int, val column: Int, val row: Int)

    /** In welchem großen Bild die Vorschau zu dieser Stelle liegt, und in welcher Spalte und Zeile. null: Es gibt keine. */
    fun at(seconds: Double): Place? {
        if (interval <= 0 || tileWidth <= 0 || tileHeight <= 0 || width <= 0 || height <= 0 || thumbnailCount <= 0 || !(seconds >= 0)) return null
        val number = min(seconds * 1000 / interval, thumbnailCount - 1.0).toInt()
        val each = tileWidth * tileHeight
        return Place(number / each, number % each % tileWidth, number % each / tileWidth)
    }

    companion object {
        /** Die passende Größe: scharf genug für eine kleine Vorschau, aber nicht unnötig groß. */
        fun best(all: Map<String, Map<String, TrickplayInfo>>?, sourceId: String?): TrickplayInfo? {
            // Der Server schreibt Kennungen mal mit und mal ohne Striche.
            fun plain(id: String?) = id.orEmpty().replace("-", "").lowercase()
            // Gehören die Bilder zu einer anderen Fassung, passen die Stellen vielleicht nicht. Bei nur einer ist es dieselbe.
            val sizes = all.orEmpty().entries.firstOrNull { plain(it.key) == plain(sourceId) }?.value ?: all?.values?.singleOrNull()
            return sizes?.values?.filter { it.at(0.0) != null }?.minByOrNull { if (it.width < 300) 10_000 - it.width else it.width }
        }
    }
}

/** Reihenfolge beim zufälligen Abspielen. Steht der laufende Titel nicht darin, gilt sie nicht mehr. */
class Mix(val items: List<JellyfinItem>) {
    operator fun contains(id: String?) = items.any { it.id == id }
    fun after(id: String): JellyfinItem? = items.indexOfFirst { it.id == id }.takeIf { it >= 0 }?.let { items.getOrNull(it + 1) }
}

/** Fragt nach einigen Folgen von selbst, ob noch jemand zuschaut. Nach [limit] Folgen hintereinander, bei 0 nie. */
class StillThere(private val limit: Int) {
    private var alone = 0

    /** Jemand hat etwas bedient. */
    fun seen() {
        alone = 0
    }

    /** Die nächste Folge soll von selbst starten. true: vorher fragen. */
    fun asksBeforeNext(): Boolean {
        if (limit <= 0) return false
        if (alone + 1 >= limit) return true
        alone++
        return false
    }
}

/** Hält den Film nach einer Weile an, oder am Ende des Titels, wenn [until] null ist. */
data class SleepTimer(val until: Instant?) {
    fun isOver(now: Instant) = until != null && !now.isBefore(until)
    fun title(now: Instant) = if (until == null) "Am Ende des Titels" else "Noch ${ceil(ChronoUnit.MILLIS.between(now, until) / 60_000.0).toInt().coerceAtLeast(1)} Min."

    companion object {
        val minutes = listOf(15, 30, 45, 60, 90, 120)
        fun after(minutes: Int, now: Instant) = SleepTimer(now.plus(minutes.toLong(), ChronoUnit.MINUTES))
    }
}

@Serializable
data class RemoteTrailer(val url: String? = null, val name: String? = null)

/** Ein Untertitel, den der Server im Internet gefunden hat. */
@Serializable
data class RemoteSubtitle(
    val id: String, val name: String? = null, val providerName: String? = null, val format: String? = null, val downloadCount: Int? = null, val isHashMatch: Boolean? = null,
    val forced: Boolean? = null, val hearingImpaired: Boolean? = null, val aiTranslated: Boolean? = null, val machineTranslated: Boolean? = null,
) {
    val details: String
        get() = listOfNotNull(
            "passt genau zu dieser Datei".takeIf { isHashMatch == true }, providerName, format?.uppercase(), downloadCount?.takeIf { it > 0 }?.let { "$it Mal geladen" },
            "Erzwungen".takeIf { forced == true }, "Für Hörgeschädigte".takeIf { hearingImpaired == true }, "maschinell übersetzt".takeIf { aiTranslated == true || machineTranslated == true },
        ).joinToString(" · ")
}

/** Eines der großen Bilder mit Vorschaubildern. */
suspend fun JellyfinClient.trickplaySheet(itemId: String, width: Int, sheet: Int, sourceId: String?): ByteArray =
    bytes("/Videos/$itemId/Trickplay/$width/$sheet.jpg", listOf("mediaSourceId" to sourceId))

/** Trailer und Extras, die als Datei auf dem Server liegen. Fehlt etwas, bleibt es einfach weg. */
suspend fun JellyfinClient.bonus(itemId: String): List<JellyfinItem> = coroutineScope {
    suspend fun find(path: String): List<JellyfinItem> = try {
        send("GET", "/Items/$itemId/$path", userQuery)
    } catch (_: JellyfinException) {
        emptyList()
    }
    val trailers = async { find("LocalTrailers") }
    val extras = async { find("SpecialFeatures") }
    (trailers.await() + extras.await()).distinctBy { it.id }
}

/** Titel in zufälliger Reihenfolge. [parentId]: Serie oder Mediathek, null: der ganze Server. */
suspend fun JellyfinClient.shuffled(parentId: String?, types: List<String>, limit: Int = 100): List<JellyfinItem> = send<ItemsPage>(
    "GET", "/Items",
    userQuery + types.map { "includeItemTypes" to it } + listOf(
        "parentId" to parentId, "recursive" to "true", "sortBy" to "Random", "isMissing" to "false", "excludeLocationTypes" to "Virtual", "enableTotalRecordCount" to "false", "limit" to "$limit",
    ),
).items.filter { it.isPlayable }

/** Sucht Untertitel im Internet. Der Server braucht dafür ein Plugin wie „Open Subtitles“, und der Benutzer das Recht dazu. [language]: drei Buchstaben, zum Beispiel „ger“. */
suspend fun JellyfinClient.searchSubtitles(itemId: String, language: String): List<RemoteSubtitle> = send("GET", "/Items/$itemId/RemoteSearch/Subtitles/$language", timeout = 60)

/** Der Server lädt den Untertitel und legt ihn neben den Film. */
suspend fun JellyfinClient.addSubtitle(itemId: String, subtitleId: String) =
    sendWithoutResult("POST", "/Items/$itemId/RemoteSearch/Subtitles/${URLEncoder.encode(subtitleId, "UTF-8").replace("+", "%20")}")
