package app.pluuu.player.views

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.Guide
import app.pluuu.kit.GuideCell
import app.pluuu.kit.ImageShape
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.LiveProgram
import app.pluuu.kit.imageUrl
import app.pluuu.kit.programs
import app.pluuu.player.core.Formats
import app.pluuu.player.core.LiveChoice
import app.pluuu.player.core.LiveModel
import app.pluuu.player.core.Preferences
import app.pluuu.player.core.background as saving
import app.pluuu.player.design.BusyMascot
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Field
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalFocusMemory
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.MascotMessage
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.ProgressLine
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.entering
import app.pluuu.player.design.rounded
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val pageEnd = 36.dp

/** Zuletzt gewählte Ansicht. Gilt, bis jemand sie ändert, auch nach einem Neustart. */
private object LiveView {
    var choice by mutableStateOf(Preferences.load<LiveChoice>("livetv") ?: LiveChoice())
        private set

    fun change(choice: LiveChoice) {
        this.choice = choice
        saving.launch { Preferences.save("livetv", choice) }
    }
}

/** Live-TV. „Jetzt" zeigt zu jedem Sender, was läuft und was danach kommt, „Programm" alle Sender auf einer Zeitachse. */
@Composable
fun LiveTvPage() {
    val (app, client) = LocalApp.current to LocalClient.current
    val model = remember(client) { app.live(client) }
    val open = LocalOpen.current
    LaunchedEffect(client) { app.recordings(client).open() }
    val choice = LiveView.choice
    val term = rememberTextFieldState()
    var now by remember { mutableStateOf(Instant.now()) }
    // Einmal pro Minute rücken die Balken der laufenden Sendungen weiter.
    LaunchedEffect(model) {
        while (true) {
            model.open()
            now = Instant.now()
            delay(60_000)
        }
    }
    val channels = model.channels
    if (channels == null) return Centered { model.failure?.let { text -> FailureView(text) { model.open(isForced = true) } } ?: BusyMascot() }
    if (channels.isEmpty() && !model.isLoading) return Centered { MascotMessage("Keine Sender", "Auf deinem Server ist noch kein Live-TV eingerichtet. Das geht in Jellyfin im Dashboard unter „Live-TV“.") }
    val shown by remember(model) {
        derivedStateOf {
            model.channels.orEmpty().filter { (!LiveView.choice.onlyFavorites || it.userData?.isFavorite == true) && Guide.matches(it, if (term.text.isBlank()) null else model.current(it.id), term.text.toString()) }
        }
    }
    val hasFavorites = remember(channels) { channels.any { it.userData?.isFavorite == true } }
    val memory = LocalFocusMemory.current
    fun show(guide: Boolean) {
        // Beide Ansichten sind eigene Listen mit eigenen Knöpfen. Am Fernseher muss die Auswahl auf den neuen, sonst springt sie ins Menü.
        if (guide != choice.showsGuide) memory?.run { wanted = last }
        LiveView.change(choice.copy(showsGuide = guide))
    }
    val tools = @Composable {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Flow(10.dp) {
                ThemedButton("Jetzt", { show(false) }, isProminent = !choice.showsGuide, symbol = Symbols.Broadcast)
                ThemedButton("Programm", { show(true) }, isProminent = choice.showsGuide, symbol = Symbols.Calendar)
                ThemedButton("Aufnahmen", { open(Route.Recordings) }, symbol = Symbols.Record)
                if (hasFavorites || choice.onlyFavorites) ThemedButton("Lieblingssender", { LiveView.change(choice.copy(onlyFavorites = !choice.onlyFavorites)) }, isProminent = choice.onlyFavorites, symbol = Symbols.Star)
            }
            Field(term, "Sender suchen", Modifier.widthIn(max = 420.dp).fillMaxWidth(), symbol = Symbols.Search, hasClear = true)
            model.programFailure?.let { Words("Das Programm lädt gerade nicht: $it", size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.85f) }
            if (shown.isEmpty() && !model.isLoading) Words(
                if (choice.onlyFavorites) "Lieblingssender legst du in Jellyfin mit dem Herz fest." else "So heißt kein Sender und keine laufende Sendung.", weight = FontWeight.Bold,
            )
        }
    }
    if (choice.showsGuide) GuideList(model, shown, now, tools) else NowList(model, shown, now, tools)
}

@Composable
private fun NowList(model: LiveModel, channels: List<JellyfinItem>, now: Instant, tools: @Composable () -> Unit) {
    val state = rememberLazyGridState()
    val known by rememberUpdatedState(channels)
    LaunchedEffect(model, channels.size, now) {
        snapshotFlow { state.layoutInfo.visibleItemsInfo.map { it.index - 1 } }.collect { visible -> model.need(visible.mapNotNull { known.getOrNull(it)?.id }, now, now.plusSeconds(14_400)) }
    }
    LazyVerticalGrid(
        GridCells.Adaptive(300.dp), Modifier.fillMaxSize(), state, PaddingValues(metrics.edge, 6.dp, metrics.edge, pageEnd), horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item("leiste", { GridItemSpan(maxLineSpan) }) { tools() }
        itemsIndexed(channels, { _, item -> item.id }) { index, channel -> ChannelRow(model, channel, now, index) }
    }
}

/** Ein Sender mit der laufenden und der nächsten Sendung. Ein Druck schaltet ein, langes Drücken oder das Info-Zeichen zeigt das ganze Programm. */
@Composable
private fun ChannelRow(model: LiveModel, channel: JellyfinItem, now: Instant, order: Int) {
    val (app, open) = LocalApp.current to LocalOpen.current
    val (program, next) = model.current(channel.id, now) to model.next(channel.id, now)
    val progress = program?.progress(now)
    val client = LocalClient.current
    val isRecording = remember(client) { app.recordings(client) }.running(channel.id) != null
    // Der Rand lässt Platz für den Rahmen, der am Fernseher die Auswahl zeigt.
    ThemedPanel(Modifier.fillMaxWidth().entering(order % 8), 12.dp) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Pressable({ app.play(model.withProgram(channel)) }, Modifier.weight(1f), { open(Route.Channel(channel)) }, "${channel.title} einschalten", rounded(10f), focusScale = 1.01f) {
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    ChannelLogo(channel, Modifier.size(76.dp, 56.dp))
                    // Alle Kästen sind gleich hoch, auch ohne Programm. Sonst springt die Liste, während es lädt.
                    Column(Modifier.weight(1f).height(if (LocalIsTv.current) 92.dp else 82.dp), Arrangement.spacedBy(3.dp, Alignment.CenterVertically)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                            if (isRecording) Icon(Symbols.Record, 13.dp, recordingRed)
                            Words(listOfNotNull(channel.channelNumber, channel.title).joinToString(" · "), size = 12.sp, weight = FontWeight.Bold, opacity = 0.75f, lines = 1)
                        }
                        Words(program?.title ?: if (model.programs(channel.id) == null) "Programm lädt …" else "Keine Programmdaten", weight = FontWeight.ExtraBold, lines = 1)
                        if (progress != null) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            ProgressLine(progress.toFloat(), Modifier.weight(1f), 5.dp)
                            Words("bis ${Formats.clock(program.end)}", size = 11.sp, weight = FontWeight.SemiBold)
                        }
                        if (next != null) Words("${Formats.clock(next.start)}  ${next.title}", size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 1)
                    }
                    program?.let { client.imageUrl(it, 200) }?.let { RemoteImage(it, Modifier.size(54.dp, 78.dp).clip(rounded(7f))) }
                }
            }
            Pressable({ open(Route.Channel(channel)) }, label = "Programm von ${channel.title}") { Icon(Symbols.Info, 24.dp, modifier = Modifier.padding(8.dp)) }
        }
    }
}

/** Programmübersicht: oben die Uhrzeiten, darunter je Sender eine Zeile, jede Sendung so breit, wie sie dauert. */
@Composable
private fun GuideList(model: LiveModel, channels: List<JellyfinItem>, now: Instant, tools: @Composable () -> Unit) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val isTv = LocalIsTv.current
    val isNarrow = maxWidth < 600.dp
    val nameWidth = if (isNarrow) 92.dp else 190.dp
    val halfHours = ((maxWidth - metrics.edge * 2 - nameWidth) / (if (isNarrow) 96.dp else 165.dp)).toInt().coerceIn(2, 8)
    val span = Duration.ofMinutes(30L * halfHours)
    var from by remember { mutableStateOf(Guide.halfHour(Instant.now())) }
    var followsClock by remember { mutableStateOf(true) }
    LaunchedEffect(now) { if (followsClock) from = Guide.halfHour(now) }
    fun move(to: Instant, follows: Boolean = false) {
        from = to
        followsClock = follows
    }
    val step = Duration.ofMinutes(30L * maxOf(halfHours - 1, 1))
    val state = rememberLazyListState()
    val known by rememberUpdatedState(channels)
    LaunchedEffect(model, channels.size, from, span) {
        val (start, end) = minOf(from, Instant.now()) to from.plus(span).plusSeconds(3600)
        // Die ersten beiden Einträge sind die Leiste und die Uhrzeiten.
        snapshotFlow { state.layoutInfo.visibleItemsInfo.map { it.index - 2 } }.collect { visible -> model.need(visible.mapNotNull { known.getOrNull(it)?.id }, start, end) }
    }
    val memory = LocalFocusMemory.current
    LazyColumn(
        // Mit der Fernbedienung blättern die Spultasten durch die Zeit, egal wo man gerade steht.
        Modifier.fillMaxSize().onPreviewKeyEvent {
            val way = if (it.key == Key.MediaFastForward) 1L else if (it.key == Key.MediaRewind) -1L else return@onPreviewKeyEvent false
            if (it.type == KeyEventType.KeyDown) {
                // Die ausgewählte Sendung ist nach dem Blättern meist nicht mehr da. Dann geht die Auswahl auf ihren Sender, sonst wäre sie weg.
                memory?.run { last?.takeIf { spot -> '#' in spot }?.let { spot -> wanted = spot.substringBefore('#') } }
                move(from.plus(step.multipliedBy(way)))
            }
            true
        },
        state, PaddingValues(metrics.edge, 6.dp, metrics.edge, pageEnd), verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item("leiste") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                tools()
                Flow(10.dp) {
                    ThemedButton(null, { move(from.minus(step)) }, symbol = Symbols.ChevronLeft, label = "Früher")
                    ThemedButton("Jetzt läuft", { move(Guide.halfHour(Instant.now()), true) }, isProminent = followsClock)
                    ThemedButton("20:15", { move(Guide.halfHour(Guide.evening(Instant.now()))) }, isProminent = !followsClock && from == Guide.halfHour(Guide.evening(now)))
                    ThemedButton(null, { move(from.plus(step)) }, symbol = Symbols.ChevronRight, label = "Später")
                    Words(day(from), Modifier.padding(top = 11.dp), 16.sp, FontWeight.ExtraBold)
                }
                // Ein Knopf für jeden Tag, den der Server schon kennt. Die Uhrzeit bleibt beim Wechsel gleich.
                DayRow(days(Instant.now(), model.end), from.atZone(ZoneId.systemDefault()).toLocalDate()) { date ->
                    if (date == LocalDate.now()) move(Guide.halfHour(Instant.now()), true)
                    else move(date.atTime(from.atZone(ZoneId.systemDefault()).toLocalTime()).atZone(ZoneId.systemDefault()).toInstant())
                }
                if (isTv) Words("Die Spultasten der Fernbedienung blättern durch die Zeit.", size = 12.5.sp, opacity = 0.75f)
            }
        }
        stickyHeader("zeiten") { TimeRuler(from, span, halfHours, now, nameWidth) }
        items(channels, { it.id }) { channel -> GuideRow(model, channel, from, span, now, nameWidth, isNarrow) }
    }
}

private fun days(from: Instant, to: Instant): List<LocalDate> {
    val (first, last) = from.atZone(ZoneId.systemDefault()).toLocalDate() to to.atZone(ZoneId.systemDefault()).toLocalDate()
    return (0..(last.toEpochDay() - first.toEpochDay()).coerceIn(0, 14)).map { first.plusDays(it) }
}

private val shortDay = DateTimeFormatter.ofPattern("EEE d.M.", Locale.GERMANY)

/** Tage zur Auswahl. */
@Composable
private fun DayRow(days: List<LocalDate>, selected: LocalDate, onChoose: (LocalDate) -> Unit) {
    if (days.size < 2) return
    val today = LocalDate.now()
    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 4.dp)) {
        items(days) { date ->
            val name = when (date.toEpochDay() - today.toEpochDay()) {
                0L -> "Heute"
                1L -> "Morgen"
                else -> date.format(shortDay)
            }
            ThemedButton(name, { onChoose(date) }, isProminent = date == selected, place = "tag-$date")
        }
    }
}

private val dayName = DateTimeFormatter.ofPattern("EEEE, d. MMMM", Locale.GERMANY)

private fun day(time: Instant): String {
    val date = time.atZone(ZoneId.systemDefault()).toLocalDate()
    return when (date.toEpochDay() - LocalDate.now().toEpochDay()) {
        0L -> "Heute"
        1L -> "Morgen"
        -1L -> "Gestern"
        else -> date.format(dayName)
    }
}

/** Setzt jedes Kind nach seinem Anteil an der Breite. Breite 0 heißt: so breit wie nötig. */
@Composable
private fun TimeRow(places: List<Pair<Double, Double>>, modifier: Modifier, content: @Composable () -> Unit) = Layout(content, modifier) { children, constraints ->
    val (width, height) = constraints.maxWidth to constraints.maxHeight
    val placed = children.mapIndexed { index, child ->
        val (start, part) = places[index]
        val left = (start * width).toInt()
        val space = if (part > 0) Constraints.fixed(((start + part) * width).toInt() - left, height) else Constraints(maxWidth = width, minHeight = height, maxHeight = height)
        left to child.measure(space)
    }
    layout(width, height) { placed.forEach { (left, child) -> child.place(left, 0) } }
}

@Composable
private fun TimeRuler(from: Instant, span: Duration, halfHours: Int, now: Instant, nameWidth: Dp) {
    val theme = LocalTheme.current
    val part = Duration.between(from, now).toMillis().toDouble() / span.toMillis()
    val isNow = part > 0 && part < 1
    val places = List(halfHours) { it / halfHours.toDouble() to 1.0 / halfHours } + if (isNow) listOf(part to 0.0) else emptyList()
    Row(Modifier.fillMaxWidth().background(theme.colors.background.color.copy(alpha = 0.92f)).padding(start = nameWidth, top = 4.dp, bottom = 4.dp)) {
        TimeRow(places, Modifier.fillMaxWidth().height(24.dp)) {
            repeat(halfHours) {
                // Wo die aktuelle Uhrzeit steht, ist für die halbe Stunde daneben kein Platz mehr.
                val isCovered = isNow && kotlin.math.abs(part * halfHours - it) < 0.4
                Box(contentAlignment = Alignment.CenterStart) { if (!isCovered) Words(Formats.clock(from.plusSeconds(it * 1800L)), size = 13.sp, weight = FontWeight.Bold, opacity = 0.85f, lines = 1) }
            }
            if (isNow) Box(contentAlignment = Alignment.CenterStart) {
                Words(Formats.clock(now), Modifier.background(theme.colors.accent.color, rounded(9f)).padding(7.dp, 1.dp), 12.sp, FontWeight.Black, theme.colors.accent.text, lines = 1)
            }
        }
    }
}

@Composable
private fun GuideRow(model: LiveModel, channel: JellyfinItem, from: Instant, span: Duration, now: Instant, nameWidth: Dp, isNarrow: Boolean) {
    val open = LocalOpen.current
    val theme = LocalTheme.current
    val programs = model.programs(channel.id)
    val cells = remember(programs, from, span) { Guide.cells(programs.orEmpty(), from, span) }
    val part = Duration.between(from, now).toMillis().toDouble() / span.toMillis()
    val isNow = part > 0 && part < 1
    Row(Modifier.fillMaxWidth().height(if (LocalIsTv.current) 68.dp else 62.dp), verticalAlignment = Alignment.CenterVertically) {
        Pressable({ open(Route.Channel(channel)) }, Modifier.width(nameWidth).padding(end = 8.dp), label = "Programm von ${channel.title}", shape = rounded(10f), focusScale = 1.02f, place = channel.id) {
            if (isNarrow) Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                ChannelLogo(channel, Modifier.size(56.dp, 38.dp))
                Words(channel.title, size = 10.5.sp, weight = FontWeight.ExtraBold, lines = 1)
            } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                ChannelLogo(channel, Modifier.size(62.dp, 46.dp))
                Column {
                    channel.channelNumber?.let { Words(it, size = 11.sp, weight = FontWeight.Bold, opacity = 0.7f, lines = 1) }
                    Words(channel.title, size = 13.sp, weight = FontWeight.ExtraBold, lines = 2)
                }
            }
        }
        // Der Strich für „jetzt“ liegt hinter den Feldern, sonst ginge er mitten durch die Titel.
        TimeRow((if (isNow) listOf(part to 0.0) else emptyList()) + cells.map { it.start to it.width }, Modifier.weight(1f).fillMaxHeight()) {
            if (isNow) Box(Modifier.width(3.dp).fillMaxHeight().background(theme.colors.accent.color))
            for (cell in cells) Cell(model, channel, cell, programs == null, now, isNarrow)
        }
    }
}

@Composable
private fun Cell(model: LiveModel, channel: JellyfinItem, cell: GuideCell, isLoading: Boolean, now: Instant, isNarrow: Boolean) {
    val (app, open) = LocalApp.current to LocalOpen.current
    val theme = LocalTheme.current
    val program = cell.program
    val isRunning = program != null && program.start!! <= now && program.end!! > now
    val text = program?.title ?: if (isLoading) "Programm lädt …" else "Keine Angaben"
    val colors = if (isRunning) theme.colors.accent else theme.colors.surface
    var isOpen by remember { mutableStateOf(false) }
    val client = LocalClient.current
    val isPlanned = program != null && remember(client) { app.recordings(client) }.of(program) != null
    // Was läuft, schaltet ein Druck ein. Alles andere zeigt die Sendung mit Beschreibung, dort lässt sie sich aufnehmen. Lange drücken zeigt sie immer.
    Pressable(
        { if (isRunning) app.play(model.withProgram(channel)) else if (program != null) isOpen = true else open(Route.Channel(channel)) }, Modifier.fillMaxSize().padding(end = 4.dp),
        { if (program != null) isOpen = true else open(Route.Channel(channel)) },
        if (program == null) "${channel.title}: $text" else "${channel.title}, ${Formats.clock(program.start)}: $text", rounded(9f), focusScale = 1.03f, place = "${channel.id}#${program?.id}",
    ) {
        CompositionLocalProvider(LocalInk provides colors.text) {
            Column(
                Modifier.fillMaxSize().background(colors.color.copy(alpha = if (program == null) 0.35f else 1f), rounded(9f)).border(1.5.dp, theme.outline.copy(alpha = if (program == null) 0.25f else 1f), rounded(9f))
                    .padding(horizontal = 8.dp, vertical = 4.dp),
                Arrangement.Center,
            ) {
                Words(text, size = 12.5.sp, weight = FontWeight.ExtraBold, lines = if (program == null) 1 else 2, hyphenates = true)
                // In schmalen Feldern steht nur der Anfang, denn das Ende wäre abgeschnitten.
                val time = if (cell.width > if (isNarrow) 0.35 else 0.2) "${Formats.clock(program?.start)} – ${Formats.clock(program?.end)}" else Formats.clock(program?.start)
                if (program != null && cell.width > if (isNarrow) 0.14 else 0.07) Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (isPlanned) Icon(Symbols.Record, 11.dp, recordingRed)
                    Words(time, size = 10.5.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 1)
                }
            }
        }
    }
    if (isOpen && program != null) ProgramSheet(channel, program) { isOpen = false }
}

/** Senderlogos sind verschieden breit und oft durchsichtig. Ein heller Grund macht jedes davon sichtbar. */
@Composable
internal fun ChannelLogo(channel: JellyfinItem, modifier: Modifier) = Box(modifier.background(Color(0xFFEDEDED), rounded(8f)).padding(6.dp), Alignment.Center) {
    val url = LocalClient.current.imageUrl(channel, ImageShape.Poster, 240)
    // Mancher Anbieter nennt Logos, die es nicht mehr gibt. Dann bleibt der Name des Senders.
    var isMissing by remember(url) { mutableStateOf(url == null) }
    if (isMissing) Words(channel.title.take(3).uppercase(), size = 16.sp, weight = FontWeight.Black, color = Color.Black, opacity = 0.7f, lines = 1) else RemoteImage(url, Modifier.fillMaxSize(), fits = true) { isMissing = true }
}

/** Programm eines Senders: jetzt und danach. */
@Composable
fun ChannelPage(channel: JellyfinItem) {
    val (app, client) = LocalApp.current to LocalClient.current
    var programs by remember { mutableStateOf<List<LiveProgram>?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    var shownDay by remember { mutableStateOf(LocalDate.now()) }
    var opened by remember { mutableStateOf<LiveProgram?>(null) }
    val center = remember(client) { app.recordings(client) }
    LaunchedEffect(client) { center.open() }
    val zone = ZoneId.systemDefault()
    val days = remember(programs) { programs.orEmpty().mapNotNull { it.start?.atZone(zone)?.toLocalDate() }.filter { it >= LocalDate.now() }.distinct().sorted() }
    // Das ganze Programm auf einmal wären über tausend Zeilen. Die Nacht gehört noch zum Abend davor.
    val list = remember(programs, shownDay) {
        programs.orEmpty().filter { program ->
            val start = program.start?.atZone(zone)?.toLocalDateTime() ?: return@filter false
            start < shownDay.plusDays(1).atTime(5, 0) && (shownDay == LocalDate.now() || start >= shownDay.atStartOfDay())
        }
    }
    LaunchedEffect(channel.id, attempt) {
        failure = null
        try {
            programs = client.programs(channel.id)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = Formats.errorText(error)
        }
    }
    fun play() = app.play(channel.copy(currentProgram = Guide.current(programs.orEmpty(), Instant.now()) ?: app.programOn(channel)))
    LazyColumn(Modifier.fillMaxSize().widthIn(max = 900.dp), contentPadding = PaddingValues(metrics.edge, 6.dp, metrics.edge, pageEnd), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
                ChannelLogo(channel, Modifier.size(110.dp, 80.dp))
                ThemedButton("Einschalten", ::play, isProminent = true, symbol = Symbols.Play)
            }
        }
        item { DayRow(days, shownDay) { shownDay = it } }
        items(list, { it.id }) { program ->
            val progress = program.progress(Instant.now()) ?: 0.0
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                // Beginnt mit dieser Sendung ein neuer Tag, steht er darüber.
                val before = list.getOrNull(list.indexOf(program) - 1)?.start
                val start = program.start
                if (start != null && before != null && day(start) != day(before)) SectionTitle(day(start))
                // Ein Druck zeigt die Sendung groß. Dort lässt sie sich einschalten oder aufnehmen.
                Pressable({ opened = program }, label = "${Formats.clock(start)}: ${program.title}", shape = rounded(18f), focusScale = 1.01f) {
                    ThemedPanel(Modifier.fillMaxWidth()) {
                        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            Column(Modifier.width(52.dp), Arrangement.spacedBy(4.dp)) {
                                Words(Formats.clock(start), size = 16.sp, weight = FontWeight.Black)
                                if (center.of(program) != null) Icon(Symbols.Record, 18.dp, recordingRed)
                            }
                            client.imageUrl(program, 200)?.let { RemoteImage(it, Modifier.size(62.dp, 90.dp).clip(rounded(8f))) }
                            Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                                Words(program.title, size = 16.sp, weight = FontWeight.ExtraBold)
                                program.episodeTitle?.let { Words(it, size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.8f) }
                                program.overview?.takeIf { it.isNotEmpty() }?.let { Words(it, size = 13.5.sp, opacity = 0.85f, lines = 3) }
                                if (progress > 0 && progress < 1) ProgressLine(progress.toFloat(), Modifier.padding(top = 4.dp), 6.dp)
                            }
                        }
                    }
                }
            }
        }
        item {
            if (programs == null && failure == null) BusyRing()
            if (programs?.isEmpty() == true) ThemedPanel { Words("Für diesen Sender gibt es keine Programmdaten.") }
            failure?.let {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    ThemedPanel { Words(it) }
                    ThemedButton("Erneut versuchen", { attempt++ }, isProminent = true)
                }
            }
        }
    }
    opened?.let { ProgramSheet(channel, it) { opened = null } }
}
