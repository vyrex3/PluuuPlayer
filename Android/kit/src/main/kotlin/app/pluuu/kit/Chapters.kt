package app.pluuu.kit

import kotlin.math.ceil
import kotlinx.serialization.Serializable

/** So nennt der Server ein Kapitel. */
@Serializable
data class JellyfinChapter(val startPositionTicks: Long? = null, val name: String? = null, val imageTag: String? = null)

/**
 * @param start Anfang in Sekunden.
 * @param image Adresse des Vorschaubildes, falls der Server eines hat.
 */
data class Chapter(val start: Double, val title: String, val image: String? = null)

/** Räumt Kapitel auf. Dieselbe Logik gibt es in C# und Swift. */
object Chapters {
    /** Kapitel, denen jemand nur eine Nummer oder ihre Uhrzeit gegeben hat. */
    private val nameless = Regex("\\s*((chapter|kapitel|chapitre|cap[ií]tulo|capitolo|scene|szene)?\\s*#?\\s*\\d{0,3}|\\d{1,2}:\\d{2}(:\\d{2})?([.,]\\d+)?)\\s*", RegexOption.IGNORE_CASE)

    /** Leer, wenn es nichts zum Auswählen gibt. Ein einzelnes Kapitel ist nur der ganze Film. */
    fun tidy(found: List<Triple<Double, String?, String?>>, duration: Double): List<Chapter> {
        val chapters = mutableListOf<Chapter>()
        for ((start, name, image) in found.filter { it.first >= 0 && (duration <= 0 || it.first < duration - 1) }.sortedBy { it.first }) {
            if (chapters.isNotEmpty() && start - chapters.last().start < 1) continue
            chapters += Chapter(start, if (name == null || nameless.matches(name)) "Kapitel ${chapters.size + 1}" else name.trim(), image)
        }
        return if (chapters.size < 2) emptyList() else chapters
    }

    /** Gibt es keine Kapitel, helfen feste Schritte beim Springen. */
    fun sections(duration: Double): List<Chapter> {
        if (duration < 600) return emptyList()
        val step = if (duration <= 45 * 60) 300 else 600
        return List(ceil((duration - 60) / step).toInt()) { Chapter((it * step).toDouble(), "Abschnitt ${it + 1}") }
    }

    /** Nummer des Kapitels an dieser Stelle, -1 vor dem ersten. */
    fun current(chapters: List<Chapter>, position: Double): Int = chapters.indexOfLast { it.start <= position + 0.5 }

    /** Anfang des nächsten oder vorigen Kapitels. Zurück geht es erst an den Anfang des laufenden, wie bei einer DVD. */
    fun step(chapters: List<Chapter>, position: Double, direction: Int): Double? {
        if (chapters.isEmpty()) return null
        val current = current(chapters, position)
        if (direction > 0) return chapters.getOrNull(current + 1)?.start
        if (current < 0) return 0.0
        return if (position - chapters[current].start > 4) chapters[current].start else if (current > 0) chapters[current - 1].start else 0.0
    }
}

/** Kapitel, wie der Server sie kennt, mit Vorschaubildern. */
fun JellyfinClient.chapters(item: JellyfinItem, duration: Double, width: Int = 320): List<Chapter> = Chapters.tidy(
    item.chapters.orEmpty().mapIndexed { number, chapter -> Triple(Ticks.seconds(chapter.startPositionTicks ?: 0), chapter.name, chapter.imageTag?.let { imageUrl(item.id, "Chapter/$number", it, width) }) }, duration,
)

/** Bestätigt eine Anmeldung per Quick Connect mit dem Konto dieser App, zum Beispiel für Seerr. */
suspend fun JellyfinClient.approveQuickConnect(code: String) = sendWithoutResult("POST", "/QuickConnect/Authorize", listOf("code" to code) + userQuery)
