package app.pluuu.player.views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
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
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.MascotMessage
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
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
        Row(Modifier.fillMaxWidth().padding(horizontal = metrics.edge), Arrangement.spacedBy(14.dp)) {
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
        ThemedPanel(Modifier.fillMaxWidth(), 12.dp) {
            Row(Modifier.height(148.dp), Arrangement.spacedBy(14.dp)) {
                RemoteImage(character.image, Modifier.size(104.dp, 148.dp).clip(rounded(10f)))
                Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                    Words(character.name, size = 16.5.sp, weight = FontWeight.Black, lines = 1)
                    Words(if (character.isMain) "Hauptfigur" else "Nebenfigur", size = 12.sp, weight = FontWeight.Bold, opacity = 0.7f, lines = 1)
                    Words(if (text == null) "Noch keine Beschreibung" else if (character.powers == null) "Kurz vorgestellt" else "Kräfte", Modifier.padding(top = 3.dp), 12.5.sp, FontWeight.ExtraBold, opacity = 0.9f, lines = 1)
                    if (text != null) Words(center.text(text), size = 13.sp, opacity = 0.9f, lines = 4)
                }
            }
        }
    }
}

/** Eine Figur groß, mit allem, was über sie bekannt ist. */
@Composable
fun CharacterSheet(character: AnimeCharacter, onClose: () -> Unit) = Sheet(onClose, 640.dp) {
    val center = LocalApp.current.characters
    val isTv = LocalIsTv.current
    val focus = remember { FocusRequester() }
    LaunchedEffect(character.id) {
        center.translate(character.powers, isAutomatic = false)
        center.translate(character.about, isAutomatic = false)
    }
    @Composable
    fun part(title: String, text: String?) {
        if (text != null) Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Words(title, size = 16.sp, weight = FontWeight.Black)
            Words(center.text(text))
        }
    }
    Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            RemoteImage(character.image, Modifier.size(130.dp, 188.dp).clip(rounded(12f)))
            Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                Words(character.name, size = 24.sp, weight = FontWeight.Black, lines = 3)
                character.nativeName?.takeIf { it.isNotEmpty() }?.let { Words(it, weight = FontWeight.Bold, opacity = 0.75f) }
                Flow(8.dp) { Sticker(if (character.isMain) "Hauptfigur" else "Nebenfigur") }
                for (fact in character.facts) Words("${fact.label}: ${fact.value}", size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.85f)
                character.voice?.let { Words("Stimme: $it", size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.85f) }
            }
        }
        part("Kräfte", character.powers)
        part("Über die Figur", character.about)
        if (character.powers == null) Words(if (character.about == null) "AniList hat zu dieser Figur noch keinen Text." else "Zu Kräften steht bei AniList nichts.", size = 13.5.sp, weight = FontWeight.SemiBold, opacity = 0.75f)
        ThemedButton("Schließen", onClose, Modifier.focusRequester(focus))
    }
    if (isTv) LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}
