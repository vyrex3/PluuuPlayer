package app.pluuu.player.views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.ImageShape
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.LiveProgram
import app.pluuu.kit.RecordingTimer
import app.pluuu.kit.imageUrl
import app.pluuu.kit.programs
import app.pluuu.player.core.Formats
import app.pluuu.player.core.attempt
import app.pluuu.player.design.AskDialog
import app.pluuu.player.design.BusyMascot
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.MascotMessage
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import java.time.Instant
import kotlinx.coroutines.launch

internal val recordingRed = Color(0xFFE62828)

/** Eine Sendung mit Bild, Beschreibung und allem, was man mit ihr machen kann. */
@Composable
fun ProgramSheet(channel: JellyfinItem, program: LiveProgram, onClose: () -> Unit) = Sheet(onClose, 620.dp) {
    val (app, client) = LocalApp.current to LocalClient.current
    val center = remember(client) { app.recordings(client) }
    val scope = rememberCoroutineScope()
    val focus = remember { FocusRequester() }
    var full by remember { mutableStateOf(program) }
    var message by remember { mutableStateOf<String?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    LaunchedEffect(program.id) {
        launch { center.open() }
        // In der Übersicht fehlt die Beschreibung, damit sie schnell bleibt.
        if (program.overview == null) attempt { client.programs(channel.id, program.start?.plusSeconds(1) ?: Instant.now(), 1) }?.firstOrNull { it.id == program.id }?.let { full = it }
    }
    fun work(done: String?, action: suspend () -> String?) {
        if (isWorking) return
        isWorking = true
        // Die Aufnahme soll auch dann angelegt werden, wenn man das Fenster gleich schließt.
        app.scope.launch {
            message = action() ?: done
            isWorking = false
        }
    }
    val now = Instant.now()
    val isRunning = full.start?.let { it <= now } == true && full.end?.let { it > now } == true
    val timer = center.of(program)
    Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            client.imageUrl(full, 320)?.let { RemoteImage(it, Modifier.size(110.dp, 160.dp).clip(rounded(10f))) }
            Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                Words(full.title, size = 23.sp, weight = FontWeight.Black, lines = 3)
                full.episodeTitle?.let { Words(it, weight = FontWeight.Bold, opacity = 0.85f) }
                Words("${channel.title} · ${Formats.day(full.start)}, ${Formats.clock(full.start)} – ${Formats.clock(full.end)}", size = 13.5.sp, weight = FontWeight.Bold, opacity = 0.85f)
            }
        }
        full.overview?.takeIf { it.isNotEmpty() }?.let { Words(it) }
        Flow(10.dp) {
            if (isRunning) ThemedButton("Einschalten", {
                onClose()
                app.play(app.live(client).withProgram(channel))
            }, Modifier.focusRequester(focus), isProminent = true, symbol = Symbols.Play)
            if (full.end?.let { it > now } == true) ThemedButton(
                if (timer == null) "Aufnehmen" else if (timer.isRunning) "Aufnahme beenden" else "Nicht aufnehmen", { work(null) { if (timer == null) center.record(program) else center.cancel(timer) } },
                if (isRunning) Modifier else Modifier.focusRequester(focus), isProminent = timer != null, symbol = if (timer == null) Symbols.Record else Symbols.RecordStop, isEnabled = !isWorking, place = "aufnehmen",
            )
            if (program.isSeries == true && full.end?.let { it > now } == true) ThemedButton("Ganze Serie aufnehmen", { work("Der Server nimmt ab jetzt jede Folge auf.") { center.record(program, wholeSeries = true) } }, symbol = Symbols.Record)
            ThemedButton("Schließen", onClose)
        }
        message?.let { Words(it, size = 14.sp, weight = FontWeight.Bold) }
    }
    if (LocalIsTv.current) LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** Alle Aufnahmen: was läuft, was geplant ist und was fertig ist. */
@Composable
fun RecordingsPage() {
    val (app, client) = LocalApp.current to LocalClient.current
    val center = remember(client) { app.recordings(client) }
    val scope = rememberCoroutineScope()
    var message by remember { mutableStateOf<String?>(null) }
    var asks by remember { mutableStateOf<JellyfinItem?>(null) }
    LaunchedEffect(Unit) { center.open(isForced = true) }
    fun work(action: suspend () -> String?) {
        scope.launch { message = action() }
    }
    val (timers, finished) = center.timers to center.finished
    if (timers == null || finished == null) return Centered { center.failure?.let { text -> FailureView(text) { scope.launch { center.open(isForced = true) } } } ?: BusyMascot() }
    if (timers.isEmpty() && finished.isEmpty()) return Centered { MascotMessage("Noch keine Aufnahmen", "Wähl im Programm eine Sendung und dann „Aufnehmen“. Der Server nimmt sie auf, auch wenn dieses Gerät aus ist.") }
    @Composable
    fun timer(timer: RecordingTimer) = ThemedPanel(Modifier.fillMaxWidth(), 14.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            if (timer.isRunning) Icon(Symbols.Record, 26.dp, recordingRed) else Icon(Symbols.Calendar, 26.dp)
            Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                Words(timer.name ?: "Aufnahme", size = 16.sp, weight = FontWeight.ExtraBold, lines = 1)
                Words(listOfNotNull(timer.channelName, "${Formats.day(timer.start)}, ${Formats.clock(timer.start)} – ${Formats.clock(timer.end)}").joinToString(" · "), size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 2)
                timer.seriesTimerId?.takeIf { it.isNotEmpty() }?.let { id -> ThemedButton("Ganze Serie streichen", { work { center.cancelSeries(id) } }, place = "serie-${timer.id}") }
            }
            ThemedButton(if (timer.isRunning) "Beenden" else "Streichen", { work { center.cancel(timer) } }, place = "timer-${timer.id}")
        }
    }
    val (running, planned) = timers.partition { it.isRunning }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(metrics.edge, 6.dp, metrics.edge, 40.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        message?.let { item("meldung") { ThemedPanel { Words(it) } } }
        if (running.isNotEmpty()) item("läuft") { SectionTitle("Läuft gerade") }
        items(running, { "t-${it.id}" }) { timer(it) }
        if (planned.isNotEmpty()) item("geplant") { SectionTitle("Geplant") }
        items(planned, { "t-${it.id}" }) { timer(it) }
        if (finished.isNotEmpty()) item("fertig") { SectionTitle("Fertig") }
        items(finished, { "r-${it.id}" }) { item ->
            ThemedPanel(Modifier.fillMaxWidth(), 14.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        RemoteImage(client.imageUrl(item, ImageShape.Landscape, 300), Modifier.size(104.dp, 60.dp).clip(rounded(8f)))
                        Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                            Words(item.title, size = 16.sp, weight = FontWeight.ExtraBold, lines = 1)
                            Words(item.overview?.takeIf { it.isNotEmpty() } ?: item.runtimeSeconds?.let(Formats::shortDuration).orEmpty(), size = 13.sp, opacity = 0.85f, lines = 2)
                        }
                    }
                    Flow(10.dp) {
                        ThemedButton("Ansehen", { app.play(item) }, isProminent = true, symbol = Symbols.Play, place = "ansehen-${item.id}")
                        ThemedButton("Löschen", { asks = item }, symbol = Symbols.Trash, place = "löschen-${item.id}")
                    }
                }
            }
        }
    }
    asks?.let { item ->
        AskDialog("Aufnahme löschen?", "„${item.title}“ wird auf dem Server gelöscht. Das lässt sich nicht rückgängig machen.", "Löschen", { asks = null }) { work { center.delete(item) } }
    }
}
