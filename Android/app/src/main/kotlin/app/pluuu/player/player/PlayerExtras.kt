package app.pluuu.player.player

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.RemoteSubtitle
import app.pluuu.kit.TrickplayInfo
import app.pluuu.kit.addSubtitle
import app.pluuu.kit.searchSubtitles
import app.pluuu.kit.trickplaySheet
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Formats
import app.pluuu.player.core.attempt
import app.pluuu.player.design.Flow
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Holt die Vorschaubilder des Servers. Entpackt braucht ein großes Bild etliche Megabyte, deshalb bleiben nur drei. */
internal class PreviewSheets {
    private val known = mutableStateMapOf<String, ImageBitmap?>()
    private val order = ArrayDeque<String>()

    fun key(itemId: String, width: Int, sheet: Int) = "$itemId $width $sheet"
    operator fun get(key: String): ImageBitmap? = known[key]

    suspend fun load(client: JellyfinClient, itemId: String, width: Int, sheet: Int, sourceId: String?) {
        val key = key(itemId, width, sheet)
        if (known[key] != null) return
        // Fehlt ein Bild, steht dort nur die Zeit.
        val data = attempt { client.trickplaySheet(itemId, width, sheet, sourceId) } ?: return
        val image = withContext(Dispatchers.Default) {
            runCatching { BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.RGB_565 }) }.getOrNull()?.asImageBitmap()
        } ?: return
        known[key] = image
        order += key
        while (order.size > 3) known.remove(order.removeFirst())
    }
}

/** Kleines Bild mit Zeit und Kapitel über der Zeitleiste, solange man spult. [part]: Stelle auf der Leiste, 0 bis 1. */
@Composable
internal fun BoxScope.Preview(playback: PlaybackController, client: JellyfinClient?, sheets: PreviewSheets, seconds: Double, part: Float, chapter: String?) {
    val item = playback.item ?: return
    val source = playback.plan?.source?.id
    val info = remember(playback.details, source) { TrickplayInfo.best(playback.details?.trickplay, source) }
    val place = info?.at(seconds)
    if (client != null && info != null && place != null) LaunchedEffect(item.id, info.width, place.sheet) { sheets.load(client, item.id, info.width, place.sheet, source) }
    val isTv = LocalIsTv.current
    Column(
        Modifier.matchParentSize().layout { content, room ->
            val box = content.measure(Constraints())
            // Über der Leiste und nie über den Rand hinaus. Der Platz der Leiste selbst bleibt, wie er ist.
            layout(room.maxWidth, room.maxHeight) { box.place((room.maxWidth * part - box.width / 2f).toInt().coerceIn(0, (room.maxWidth - box.width).coerceAtLeast(0)), -box.height - 4.dp.roundToPx()) }
        }.background(Color.Black.copy(alpha = 0.8f), rounded(12f)).padding(6.dp),
        Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally,
    ) {
        if (info != null && place != null) {
            val width = if (isTv) 240.dp else 176.dp
            val sheet = sheets[sheets.key(item.id, info.width, place.sheet)]
            Canvas(Modifier.size(width, width * info.height / info.width).clip(rounded(8f)).border(1.dp, Color.White.copy(alpha = 0.4f), rounded(8f)).semantics { contentDescription = if (sheet != null) "Vorschaubild" else "Vorschaubild lädt" }) {
                val corner = IntOffset(place.column * info.width, place.row * info.height)
                if (sheet != null && corner.x + info.width <= sheet.width && corner.y + info.height <= sheet.height)
                    drawImage(sheet, corner, IntSize(info.width, info.height), dstSize = IntSize(size.width.toInt(), size.height.toInt()))
            }
        }
        Words(listOfNotNull(Formats.playbackTime(seconds), chapter).joinToString(" · "), size = 14.sp, weight = FontWeight.Bold, color = Color.White, lines = 1)
    }
}

/** Was der Player von sich aus fragt. */
internal class PlayerQuestion(val title: String, val message: String, val confirm: String, val onConfirm: () -> Unit)

/** Zurück oder „Schließen“ verlässt den Player, denn niemand schaut mehr zu. */
@Composable
internal fun QuestionDialog(question: PlayerQuestion, onClose: () -> Unit, onDone: () -> Unit) = Sheet(onClose) {
    val focus = remember { FocusRequester() }
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Words(question.title, size = 22.sp, weight = FontWeight.Black)
        Words(question.message)
        Flow(12.dp) {
            ThemedButton(question.confirm, {
                onDone()
                question.onConfirm()
            }, Modifier.focusRequester(focus), isProminent = true)
            ThemedButton("Schließen", onClose)
        }
    }
    if (LocalIsTv.current) LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** Schiebt Ton oder Untertitel in kleinen Schritten. Das Fenster bleibt dabei offen, damit man vergleichen kann. */
@Composable
internal fun ShiftRow(title: String, value: Double, step: Double, onChange: (Double) -> Unit) = Row(Modifier.fillMaxWidth().padding(12.dp, 6.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
    ThemedButton("−", { onChange(value - step) }, label = "$title früher")
    Words(if (value == 0.0) "0 s" else String.format(Locale.GERMANY, "%+.2f s", value), weight = FontWeight.Bold)
    ThemedButton("+", { onChange(value + step) }, label = "$title später")
    if (value != 0.0) ThemedButton("0", { onChange(0.0) }, label = "$title zurücksetzen")
}

/** Der Server sucht Untertitel im Internet und legt den gewählten neben den Film. */
@Composable
internal fun SubtitleSearch(app: AppModel, playback: PlaybackController, onDone: () -> Unit) {
    val scope = rememberCoroutineScope()
    var state by remember { mutableStateOf("Dein Server sucht und lädt sie. Dafür braucht er ein Plugin wie „Open Subtitles“ und du das Recht, Untertitel zu verwalten.") }
    var found by remember { mutableStateOf<List<RemoteSubtitle>>(emptyList()) }
    var isBusy by remember { mutableStateOf(false) }
    val (item, client) = (playback.item ?: return) to (app.client ?: return)
    fun search(language: String) {
        if (isBusy) return
        isBusy = true
        found = emptyList()
        state = "Der Server sucht …"
        scope.launch {
            try {
                found = client.searchSubtitles(item.id, language).take(15)
                state = if (found.isEmpty()) "Nichts gefunden." else "Wähl einen aus, dann lädt ihn der Server."
            } catch (error: JellyfinException) {
                state = "Das ging nicht: ${Formats.errorText(error)} Vielleicht fehlt das Plugin oder das Recht dazu."
            }
            isBusy = false
        }
    }
    // Läuft weiter, auch wenn das Fenster zugeht.
    fun add(subtitle: RemoteSubtitle) {
        onDone()
        playback.say("Der Untertitel wird geladen …")
        app.scope.launch {
            try {
                client.addSubtitle(item.id, subtitle.id)
                // Der Server liest den Ordner danach neu ein.
                delay(3000)
                if (playback.item?.id != item.id) return@launch
                playback.reload()
                playback.say("Geladen. Du findest ihn unter „Untertitel“.")
            } catch (error: JellyfinException) {
                playback.say("Das ging nicht: ${Formats.errorText(error)}")
            }
        }
    }
    Words(state, Modifier.padding(12.dp, 2.dp), 13.sp, opacity = 0.8f)
    Flow(10.dp, Modifier.padding(12.dp, 6.dp)) { for ((name, code) in listOf("Deutsch" to "ger", "Englisch" to "eng", "Japanisch" to "jpn")) ThemedButton(name, { search(code) }, label = "$name suchen") }
    for (subtitle in found) Pressable({ add(subtitle) }, Modifier.fillMaxWidth(), shape = rounded(10f), focusScale = 1.01f) {
        Column(Modifier.fillMaxWidth().padding(12.dp, 8.dp)) {
            Words(subtitle.name ?: "Untertitel", weight = FontWeight.SemiBold)
            Words(subtitle.details, size = 13.sp, opacity = 0.75f)
        }
    }
}
