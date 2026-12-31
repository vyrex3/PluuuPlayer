package app.pluuu.player.views

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.AnimeCharacter
import app.pluuu.kit.JellyfinItem
import app.pluuu.player.core.CharacterCenter
import app.pluuu.player.core.Formats
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Flow
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.MascotMessage
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import app.pluuu.player.player.readable
import java.util.Locale
import kotlinx.coroutines.CancellationException

/** Die Figuren eines Anime für seine Seite. */
class CharacterModel(private val center: CharacterCenter, private val item: JellyfinItem) {
    var characters by mutableStateOf<List<AnimeCharacter>?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var attempt by mutableStateOf(0)
        private set

    fun retry() {
        failure = null
        attempt++
    }

    suspend fun load() {
        if (characters == null) try {
            characters = center.load(item)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = Formats.trackerError(error)
        }
        // Die Hauptfiguren gleich auf Deutsch, alle anderen erst, wenn man sie öffnet.
        characters.orEmpty().filter { it.isMain }.take(8).forEach { center.translate(it.powers ?: it.about, isAutomatic = true) }
    }
}

/** Karten der Figuren als Teil einer Liste, je nach Breite nebeneinander. */
fun LazyListScope.characters(model: CharacterModel, columns: Int, onOpen: (AnimeCharacter) -> Unit) {
    val found = model.characters
    if (found.isNullOrEmpty()) {
        item("charaktere") {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                val failure = model.failure
                if (failure != null) FailureView(failure, retry = model::retry)
                else if (found == null) BusyRing()
                else MascotMessage("Keine Charaktere gefunden", "AniList kennt diesen Anime nicht unter diesem Namen.")
            }
        }
        return
    }
    item("charaktere") { SectionTitle("Charaktere · ${found.size}", Modifier.padding(horizontal = metrics.edge)) }
    items(found.chunked(columns), { "figur-${it.first().id}" }) { row ->
        Row(Modifier.fillMaxWidth().padding(horizontal = metrics.edge), Arrangement.spacedBy(10.dp)) {
            for (character in row) CharacterCard(character, Modifier.weight(1f)) { onOpen(character) }
            repeat(columns - row.size) { androidx.compose.foundation.layout.Spacer(Modifier.weight(1f)) }
        }
    }
    item("quelle") { Words("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.", Modifier.padding(horizontal = metrics.edge), 12.sp, FontWeight.SemiBold, opacity = 0.7f) }
}

@Composable
private fun CharacterCard(character: AnimeCharacter, modifier: Modifier, onClick: () -> Unit) {
    val center = LocalApp.current.characters
    val text = character.powers ?: character.about
    Pressable(onClick, modifier, label = character.name, shape = rounded(18f), focusScale = 1.02f) {
        ThemedPanel(Modifier.fillMaxWidth(), 8.dp) {
            Row(Modifier.height(78.dp), Arrangement.spacedBy(10.dp)) {
                RemoteImage(character.image, Modifier.size(55.dp, 78.dp).clip(rounded(8f)))
                Column(Modifier.weight(1f), Arrangement.spacedBy(1.dp)) {
                    Words(character.name, size = 14.5.sp, weight = FontWeight.Black, lines = 1)
                    val kind = if (text == null) "noch keine Beschreibung" else if (character.powers == null) "kurz vorgestellt" else "Kräfte"
                    Words("${if (character.isMain) "Hauptfigur" else "Nebenfigur"} · $kind", size = 11.5.sp, weight = FontWeight.Bold, opacity = 0.7f, lines = 1)
                    if (text != null) Words(center.text(text), size = 12.sp, opacity = 0.9f, lines = 2)
                }
            }
        }
    }
}

/** So viel Text übersetzt die App beim Öffnen. Der Rest bleibt Englisch, das Kontingent am Tag ist klein. */
private const val MOST_LETTERS = 1200

/** Alles über eine Figur, aufgebaut wie bei AniList: Bild, Namen, Beliebtheit, Text und Stimmen. Was etwas verrät, bleibt verdeckt, bis man es antippt. */
@Composable
fun CharacterProfile(character: AnimeCharacter, isOnPanel: Boolean = false) {
    val center = LocalApp.current.characters
    val isTv = LocalIsTv.current
    var revealed by remember(character.id) { mutableStateOf(emptySet<Int>()) }
    LaunchedEffect(character.id) {
        center.translate(character.powers, isAutomatic = false)
        if (character.story.isEmpty()) center.translate(character.about, isAutomatic = false)
        var letters = 0
        for (part in character.story.filter { !it.isSpoiler }) {
            letters += part.text.length
            if (letters <= MOST_LETTERS) center.translate(part.text, isAutomatic = false)
        }
    }
    LaunchedEffect(revealed) { for (place in revealed) center.translate(character.story[place].text, isAutomatic = false) }
    // Am Fernseher wandert die Auswahl durch die Absätze, sonst ließe sich der Text nicht weiterschieben.
    @Composable
    fun part(title: String?, text: String) = Column(readable(), Arrangement.spacedBy(3.dp)) {
        if (title != null) Words(title, size = 16.sp, weight = FontWeight.Black)
        Words(center.text(text), size = 14.sp)
    }
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            RemoteImage(character.image, Modifier.size(126.dp, 180.dp).clip(rounded(10f)))
            Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                Words(character.name, size = 20.sp, weight = FontWeight.Black, lines = 3)
                character.nativeName?.takeIf { it.isNotEmpty() }?.let { Words(it, weight = FontWeight.Bold, opacity = 0.75f) }
                Flow(8.dp) { Sticker(if (character.isMain) "Hauptfigur" else "Nebenfigur") }
                character.favourites?.takeIf { it > 0 }?.let {
                    Column {
                        Words("Lieblingsfigur von", size = 12.sp, weight = FontWeight.Bold, opacity = 0.7f)
                        Words("${String.format(Locale.GERMANY, "%,d", it)} Mitgliedern", size = 16.sp, weight = FontWeight.Black)
                    }
                }
                for (fact in character.facts) Words("${fact.label}: ${fact.value}", size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.85f)
            }
        }
        character.powers?.let { part("Kräfte", it) }
        if (character.story.isEmpty()) character.about?.let { part("Über die Figur", it) }
        character.story.forEachIndexed { place, entry ->
            val title = if (place == 0) "Über die Figur" else null
            if (!entry.isSpoiler) part(title, entry.text) else Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (title != null) Words(title, size = 16.sp, weight = FontWeight.Black)
                // Der Kasten soll sich in beiden Fenstern abheben.
                val color = LocalTheme.current.colors.run { if (isOnPanel) background else surface }
                val isOpen = place in revealed
                Pressable({ revealed = revealed + place }, Modifier.fillMaxWidth(), label = if (isOpen) null else "Spoiler zeigen", shape = rounded(10f), focusScale = 1.01f) {
                    CompositionLocalProvider(LocalInk provides color.text) {
                        Box(Modifier.fillMaxWidth().background(color.color, rounded(10f)).padding(12.dp, 9.dp)) {
                            if (isOpen) Words(center.text(entry.text), size = 14.sp) else Words("Spoiler · zum Lesen ${if (isTv) "drücken" else "antippen"}", size = 13.sp, weight = FontWeight.ExtraBold)
                        }
                    }
                }
            }
        }
        if (character.powers == null) Words(if (character.about == null && character.story.isEmpty()) "AniList hat zu dieser Figur noch keinen Text." else "Zu Kräften steht bei AniList nichts.", size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.75f)
        if (character.voices.isNotEmpty()) Column(readable(), Arrangement.spacedBy(8.dp)) {
            Words("Stimmen", size = 16.sp, weight = FontWeight.Black)
            Flow(10.dp) {
                for (voice in character.voices.take(8)) Column(Modifier.width(88.dp), Arrangement.spacedBy(3.dp), Alignment.CenterHorizontally) {
                    RemoteImage(voice.image, Modifier.size(66.dp, 94.dp).clip(rounded(8f)))
                    Words(voice.name, size = 12.sp, weight = FontWeight.ExtraBold, lines = 2)
                    Words(voice.language, size = 11.sp, weight = FontWeight.SemiBold, opacity = 0.75f, lines = 1)
                }
            }
        }
        Words("Quelle: AniList. Übersetzt von MyMemory.", size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.7f)
    }
}

/** Eine Figur groß im eigenen Fenster. */
@Composable
fun CharacterSheet(character: AnimeCharacter, onClose: () -> Unit) = Sheet(onClose, 560.dp) {
    val focus = remember { FocusRequester() }
    Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(14.dp)) {
        ThemedButton("Schließen", onClose, Modifier.focusRequester(focus), symbol = Symbols.Close)
        CharacterProfile(character, isOnPanel = true)
    }
    if (LocalIsTv.current) LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** Die Figuren in der Fernbedienung: erst die wichtigsten, auf Wunsch alle. */
@Composable
internal fun RemoteFigures(figures: List<AnimeCharacter>, modifier: Modifier, onOpen: (AnimeCharacter) -> Unit) {
    val center = LocalApp.current.characters
    var showsAll by remember(figures) { mutableStateOf(figures.size <= FIRST_FIGURES + 1) }
    LaunchedEffect(figures) { figures.filter { it.isMain }.take(FIRST_FIGURES).forEach { center.translate(it.powers ?: it.about, isAutomatic = true) } }
    Column(modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) {
        SectionTitle("Charaktere · ${figures.size}")
        for (character in if (showsAll) figures else figures.take(FIRST_FIGURES)) CharacterCard(character, Modifier.fillMaxWidth()) { onOpen(character) }
        if (!showsAll) ThemedButton("Alle ${figures.size} Charaktere zeigen", { showsAll = true }, symbol = Symbols.ChevronDown)
    }
}

private const val FIRST_FIGURES = 6
