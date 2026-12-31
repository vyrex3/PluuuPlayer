package app.pluuu.player.core

import androidx.compose.runtime.mutableStateMapOf
import app.pluuu.kit.AnimeCharacter
import app.pluuu.kit.CharacterService
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.TitleMatcher
import app.pluuu.kit.TrackerException
import app.pluuu.kit.Translator
import app.pluuu.player.BuildConfig
import java.io.IOException
import java.security.MessageDigest
import java.time.LocalDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** Figuren eines Anime samt deutscher Übersetzung. Einmal geladen, bleiben sie eine Woche gemerkt. */
class CharacterCenter(private val trackers: TrackerCenter) {
    @Serializable
    private data class Usage(val day: String = "", val letters: Int = 0)

    private val known = mutableMapOf<String, List<AnimeCharacter>>()
    private val german = mutableStateMapOf<String, String>().apply { putAll(Preferences.load<Map<String, String>>("uebersetzungen").orEmpty()) }
    private val asking = mutableSetOf<String>()

    private val isAnime = mutableMapOf<String, Boolean>()

    /** Kennzeichnet den Titel, falls er ein Anime ist: am Titel selbst, an seiner Mediathek oder, ohne brauchbares Genre, über AniList. */
    suspend fun recognize(item: JellyfinItem, client: JellyfinClient): JellyfinItem {
        if (item.isAnime || item.kind != ItemKind.Movie && item.kind != ItemKind.Series) return item
        val known = isAnime[item.id] ?: run {
            val found = client.recognized(item).isAnime || item.couldBeAnime && try {
                load(item, isCertain = false).isNotEmpty()
            } catch (_: TrackerException) {
                return item
            } catch (_: IOException) {
                return item
            }
            found.also { isAnime[item.id] = it }
        }
        return if (known) item.asAnime() else item
    }

    suspend fun load(item: JellyfinItem, isCertain: Boolean = true): List<AnimeCharacter> {
        known[item.id]?.let { return it }
        val key = "figuren2-${item.id}"
        if (DiskCache.age(key) < 7 * 86_400_000L) DiskCache.load<List<AnimeCharacter>>(key)?.takeIf { it.isNotEmpty() }?.let {
            known[item.id] = it
            return it
        }
        val ids = item.providerIds.orEmpty().mapNotNull { (name, id) -> id?.takeIf { it.isNotEmpty() }?.let { name.lowercase() to it } }.toMap()
        val found = withContext(Dispatchers.Default) {
            CharacterService(BuildConfig.VERSION_NAME, trackers.http).load(TitleMatcher.seriesTitle(item.title), item.originalTitle, item.productionYear, item.kind == ItemKind.Movie, ids, isCertain)
        }
        if (found.isNotEmpty()) DiskCache.save(key, found)
        // Ein leeres Ergebnis der vorsichtigen Suche gilt nicht für die genaue.
        if (found.isNotEmpty() || isCertain) known[item.id] = found
        return found
    }

    /** Deutsch, wenn die Übersetzung schon da ist, sonst der englische Text. */
    fun text(english: String): String = german[key(english)] ?: english

    /** @param isAutomatic Von der App selbst angestoßen. Dafür gibt es am Tag nur einen Teil des Kontingents, der Rest bleibt für Figuren, die man öffnet. */
    suspend fun translate(english: String?, isAutomatic: Boolean) {
        if (english == null || key(english) in german || !asking.add(english)) return
        try {
            val today = LocalDate.now().toString()
            val usage = Preferences.load<Usage>("uebersetzt")?.takeIf { it.day == today } ?: Usage(today)
            if (isAutomatic && usage.letters + english.length > AUTOMATIC_PER_DAY) return
            background.launch { Preferences.save("uebersetzt", usage.copy(letters = usage.letters + english.length)) }
            german[key(english)] = withContext(Dispatchers.Default) { Translator(trackers.http).german(english) } ?: return
            val all = german.toMap()
            background.launch { Preferences.save("uebersetzungen", all) }
        } finally {
            asking.remove(english)
        }
    }

    private fun key(text: String) = MessageDigest.getInstance("SHA-1").digest(text.toByteArray()).take(8).joinToString("") { "%02X".format(it) }

    private companion object {
        /** MyMemory erlaubt 5000 Zeichen am Tag. */
        const val AUTOMATIC_PER_DAY = 3000
    }
}
