package app.pluuu.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

/** Teile eines Titels, die man meistens nicht sehen will. */
enum class SkipKind(val label: String) {
    Intro("Intro überspringen"), Recap("Rückblick überspringen"), Commercial("Werbung überspringen"), Preview("Vorschau überspringen"), Outro("Abspann überspringen")
}

/** @param start Anfang und Ende in Sekunden. */
data class SkipPart(val kind: SkipKind, val start: Double, val end: Double)

/** Was der Player mit Intro und Abspann macht. */
@Serializable
enum class SkipMode(val title: String) { Button("Knopf zeigen"), Automatic("Automatisch überspringen"), Off("Nichts") }

/** Findet Intro, Rückblick und Abspann. Dieselbe Logik gibt es in C# und Swift. */
object SkipParts {
    private val names = listOf(
        SkipKind.Recap to Regex("recap|rückblick|rueckblick|was bisher geschah|previously( on)?.*", RegexOption.IGNORE_CASE),
        SkipKind.Preview to Regex("preview|vorschau|next (episode|time).*|nächste folge", RegexOption.IGNORE_CASE),
        SkipKind.Intro to Regex("(the )?intro(duction)?|opening( credits| theme| song)?|op ?\\d*|vorspann|titelsong|title sequence|main titles?", RegexOption.IGNORE_CASE),
        SkipKind.Outro to Regex("outro|ending( credits| theme| song)?|ed ?\\d*|abspann|(end |closing )?credits|end titles?", RegexOption.IGNORE_CASE),
    )

    /** Der Teil, der gerade läuft. Kurz vor seinem Ende lohnt sich das Überspringen nicht mehr. */
    fun current(parts: List<SkipPart>, position: Double): SkipPart? = parts.firstOrNull { position >= it.start && position < it.end - 2 }

    /** Kennt der Server die Teile nicht, verraten sie oft die Namen der Kapitel. */
    fun fromChapters(chapters: List<Chapter>, duration: Double): List<SkipPart> = chapters.mapIndexedNotNull { index, chapter ->
        val kind = names.firstOrNull { it.second.matches(chapter.title.trim()) }?.first ?: return@mapIndexedNotNull null
        tidy(kind, chapter.start, chapters.getOrNull(index + 1)?.start ?: duration)
    }

    internal fun tidy(kind: SkipKind, start: Double, end: Double): SkipPart? = if (end - start in 5.0..900.0 && start >= 0) SkipPart(kind, start, end) else null

    /** Antwort des Servers oder eines seiner Plugins. */
    internal fun read(json: JsonElement?): List<SkipPart> {
        fun JsonElement?.number(name: String) = ((this as? JsonObject)?.get(name) as? JsonPrimitive)?.doubleOrNull
        val whole = json as? JsonObject ?: return emptyList()
        (whole["Items"] as? kotlinx.serialization.json.JsonArray)?.let { items ->
            return items.mapNotNull { item ->
                val kind = SkipKind.entries.firstOrNull { it.name.equals(((item as? JsonObject)?.get("Type") as? JsonPrimitive)?.content, ignoreCase = true) } ?: return@mapNotNull null
                tidy(kind, (item.number("StartTicks") ?: return@mapNotNull null) / 1e7, (item.number("EndTicks") ?: return@mapNotNull null) / 1e7)
            }.sortedBy { it.start }
        }
        // Älteres Plugin „Intro Skipper“
        return listOf("Introduction" to SkipKind.Intro, "Recap" to SkipKind.Recap, "Commercial" to SkipKind.Commercial, "Preview" to SkipKind.Preview, "Credits" to SkipKind.Outro).mapNotNull { (name, kind) ->
            val part = whole[name]
            tidy(kind, part.number("Start") ?: part.number("IntroStart") ?: return@mapNotNull null, part.number("End") ?: part.number("IntroEnd") ?: return@mapNotNull null)
        }.sortedBy { it.start }
    }
}

/** Intro und Abspann, wie der Server sie kennt. Ab Jellyfin 10.10 mit einem passenden Plugin, davor nur mit „Intro Skipper“. Leer, wenn er nichts weiß. */
suspend fun JellyfinClient.skipParts(item: JellyfinItem): List<SkipPart> {
    val paths = listOfNotNull("/MediaSegments/${item.id}", if (item.kind == ItemKind.Episode) "/Episode/${item.id}/IntroSkipperSegments" else null)
    for (path in paths) {
        val found = try {
            SkipParts.read(send<JsonElement>("GET", path))
        } catch (error: JellyfinException) {
            if (error.isUnauthorized) return emptyList()
            continue
        }
        if (found.isNotEmpty()) return found
    }
    return emptyList()
}
