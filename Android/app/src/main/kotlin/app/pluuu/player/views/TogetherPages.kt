package app.pluuu.player.views

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.Chapters
import app.pluuu.kit.ImageShape
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.RemoteDevice
import app.pluuu.kit.RemoteState
import app.pluuu.kit.TitleQuery
import app.pluuu.kit.TitleSort
import app.pluuu.kit.chapters
import app.pluuu.player.core.Formats
import app.pluuu.player.core.PartyPhase
import app.pluuu.player.core.attempt
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.Field
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.MascotMessage
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Track
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Andere Geräte steuern und gemeinsam schauen. */
@Composable
fun TogetherPage() {
    val app = LocalApp.current
    val connect = app.connect
    LaunchedEffect(Unit) {
        while (true) {
            if (connect.target == null) connect.look()
            delay(4000)
        }
    }
    Column(
        Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(metrics.edge, 6.dp, metrics.edge, 40.dp).widthIn(max = 820.dp), Arrangement.spacedBy(16.dp),
    ) {
        SectionTitle("Watch Party")
        ThemedPanel(Modifier.fillMaxWidth()) { PartyContent() }
        SectionTitle("Andere Geräte steuern")
        Words("Such dir hier einen Film aus, und er läuft auf dem Fernseher oder PC. Pause, Spulen und Lautstärke steuerst du von diesem Gerät.", size = 14.sp, opacity = 0.85f)
        val open = LocalOpen.current
        val devices = connect.devices
        if (devices == null) BusyRing()
        else if (devices.isEmpty()) ThemedPanel(Modifier.fillMaxWidth()) { Words("Gerade ist kein anderes Gerät da. Öffne Pluuu Player auf dem Fernseher, PC oder einem anderen Handy und melde dich dort mit demselben Benutzer an.") }
        else for (device in devices) DeviceRow(device, device.id == connect.target?.id) {
            connect.choose(device)
            open(Route.Remote)
        }
        connect.failure?.let { Words(it, weight = FontWeight.Bold) }
    }
}

@Composable
private fun PartyContent() {
    val (app, client) = LocalApp.current to LocalClient.current
    val context = LocalContext.current
    val party = app.party
    val input = rememberTextFieldState()
    when (party.phase) {
        PartyPhase.Joining -> Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            BusyRing(28.dp)
            Words("Einen Moment …", size = 16.sp, weight = FontWeight.Bold)
        }
        PartyPhase.Active -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            val code = party.code.orEmpty()
            Words("Dein Code", size = 14.sp, weight = FontWeight.Bold, opacity = 0.8f)
            Words(code.toList().joinToString(" "), Modifier.semantics { contentDescription = "Code ${code.toList().joinToString(" ")}" }, 42.sp, FontWeight.Black)
            Flow(8.dp) { party.members.forEach { Sticker(it) } }
            Words(if (party.canReturn) "Die anderen schauen gerade." else "Such dir jetzt einen Film oder eine Folge aus. Sobald du auf Abspielen drückst, startet sie bei allen.")
            Flow(10.dp) {
                if (party.canReturn) ThemedButton("Wieder einsteigen", party::comeBack, isProminent = true, symbol = Symbols.Play)
                if (!LocalIsTv.current) ThemedButton("Code verschicken", {
                    val text = "Komm in meine Watch Party! Öffne Pluuu Player, geh auf „Verbinden“ und gib den Code $code ein."
                    runCatching { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), "Code verschicken")) }
                }, symbol = Symbols.OpenOutside)
                ThemedButton("Party verlassen", party::leave, symbol = Symbols.Logout)
            }
            party.failure?.let { Words(it, weight = FontWeight.Bold) }
        }
        PartyPhase.None -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Words("Schaut zusammen, jeder auf seinem Gerät. Pause und Spulen gelten für alle. Alle müssen am selben Jellyfin-Server angemeldet sein.")
            ThemedButton("Watch Party eröffnen", { party.start(client) }, isProminent = true, symbol = Symbols.People)
            Words("Oder tritt mit einem Code bei:", weight = FontWeight.Bold)
            Flow(10.dp) {
                val join = { party.join(client, input.text.toString()) }
                Field(input, "Code der Watch Party", Modifier.widthIn(max = 240.dp).fillMaxWidth(), KeyboardOptions(KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Go), join)
                ThemedButton("Beitreten", join, symbol = Symbols.Check)
            }
            party.failure?.let { Words(it, weight = FontWeight.Bold) }
        }
    }
}

internal fun symbol(device: RemoteDevice): String {
    val name = "${device.name} ${device.client}".lowercase()
    return when {
        listOf("tv", "fernseh", "shield", "wohnzimmer", "chromecast", "aft").any { it in name } -> Symbols.Television
        listOf("phone", "handy", "pixel", "galaxy", "ipad", "ios", "android").any { it in name } -> Symbols.Phone
        else -> Symbols.Monitor
    }
}

@Composable
private fun DeviceRow(device: RemoteDevice, isChosen: Boolean, onClick: () -> Unit) {
    val client = LocalClient.current
    val playing = device.nowPlayingItem
    Pressable(onClick, Modifier.fillMaxWidth(), label = "${device.name} steuern", shape = rounded(18f), focusScale = 1.01f) {
        ThemedPanel(Modifier.fillMaxWidth(), 14.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(symbol(device), 32.dp)
                Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
                    Words(device.name, size = 17.sp, weight = FontWeight.Black, lines = 1)
                    val title = playing?.let { listOfNotNull(it.seriesName, it.title).joinToString(" – ") }
                    Words(if (title == null) device.client.orEmpty() else (if (device.isPaused) "Pausiert: " else "Läuft: ") + title, size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 1)
                }
                if (playing != null) client.imageUrl(playing, ImageShape.Poster, 160)?.let { RemoteImage(it, Modifier.size(38.dp, 56.dp).clip(rounded(6f))) }
                Icon(if (isChosen) Symbols.CheckCircle else Symbols.ChevronRight, 24.dp)
            }
        }
    }
}

/** Fernbedienung für ein anderes Gerät. */
@Composable
fun RemotePage() {
    val (app, client) = LocalApp.current to LocalClient.current
    val connect = app.connect
    val target = connect.target ?: return Centered { MascotMessage("Nicht mehr verbunden", "Das Gerät ist gerade nicht erreichbar.") }
    val item = target.nowPlayingItem
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var wanted by remember { mutableStateOf<Float?>(null) }
    var wantedVolume by remember { mutableStateOf<Float?>(null) }
    LaunchedEffect(Unit) {
        while (true) {
            now = System.currentTimeMillis()
            delay(500)
        }
    }
    val length = item?.runtimeSeconds ?: 0.0
    val title = remember(target.id, item?.id) { item?.let(::RemoteTitle) }
    LaunchedEffect(title) { title?.load(app, client) }
    DisposableEffect(connect) {
        connect.wantsReport = true
        onDispose { connect.wantsReport = false }
    }
    val state = RemoteState(target, title?.details, connect.report, Formats::language)
    val parts = remember(title?.details, connect.report?.chapters, item?.id) {
        if (item == null || item.kind == ItemKind.Channel) emptyList() else state.chapters(client.chapters(title?.details ?: item, length), length)
    }
    // Erst wenn der Regler einen Moment ruht, geht der Befehl hinaus. Sonst wären es beim Ziehen Dutzende.
    LaunchedEffect(wanted) {
        val value = wanted ?: return@LaunchedEffect
        delay(400)
        connect.seek(value * length)
        wanted = null
    }
    LaunchedEffect(wantedVolume) {
        val value = wantedVolume ?: return@LaunchedEffect
        delay(300)
        connect.press("SetVolume", "Volume" to "${(value * 100).toInt()}")
        delay(1500)
        wantedVolume = null
    }
    @Composable
    fun Tool(symbol: String, name: String, isBig: Boolean = false, action: () -> Unit) = ThemedButton(null, action, isProminent = isBig, symbol = symbol, label = name)
    Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(top = 6.dp, bottom = 40.dp), Arrangement.spacedBy(18.dp)) {
        val inner = Modifier.padding(horizontal = metrics.edge).widthIn(max = 760.dp)
        if (item == null) ThemedPanel(inner.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Words("Auf diesem Gerät läuft gerade nichts.", size = 17.sp, weight = FontWeight.Bold)
                Words("Wähl unten einen Film oder eine Serie aus. Ein Druck, und es läuft auf „${target.name}“.")
                Words("Sobald etwas läuft, stehen hier Kapitel, Sprache, Untertitel, Tonausgabe, Bildformat, Charaktere und Bewertung.", size = 13.5.sp, opacity = 0.8f)
            }
        } else ThemedPanel(inner.fillMaxWidth()) {
            val isLive = item.kind == ItemKind.Channel
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
                // Klein genug, damit auch das Umstellen auf den ersten Blick zu sehen ist.
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp)) {
                    RemoteImage(client.imageUrl(item, ImageShape.Poster, 400), Modifier.size(88.dp, if (isLive) 62.dp else 132.dp).clip(rounded(12f)), fits = isLive)
                    Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                        Words(item.seriesName ?: item.title, size = 20.sp, weight = FontWeight.Black, lines = 2)
                        if (item.seriesName != null) Words(listOfNotNull(item.episodeLabel, item.title).joinToString(" · "), size = 14.sp, weight = FontWeight.Bold, opacity = 0.85f, lines = 1)
                        if (isLive) app.programOn(item)?.let { Words("${it.title} · bis ${Formats.clock(it.end)}", size = 14.sp, weight = FontWeight.Bold, opacity = 0.85f, lines = 2) }
                        parts.getOrNull(Chapters.current(parts, connect.position(now)))?.let { Words("${it.title} · ${parts.indexOf(it) + 1} von ${parts.size}", size = 14.sp, weight = FontWeight.Bold, opacity = 0.85f, lines = 1) }
                        Words("Auf ${target.name}", size = 12.5.sp, weight = FontWeight.Bold, opacity = 0.7f, lines = 1)
                    }
                }
                if (state.labels.isNotEmpty()) Flow(6.dp, Modifier.fillMaxWidth()) { state.labels.forEach { Sticker(it) } }
                if (!isLive) {
                    val position = wanted?.let { it * length } ?: connect.position(now)
                    Track(if (length > 0) (position / length).toFloat().coerceIn(0f, 1f) else 0f, { wanted = it }, Modifier.fillMaxWidth(), "Stelle", step = 0.02f)
                    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
                        Words(Formats.playbackTime(position), size = 13.sp, weight = FontWeight.Bold)
                        Words(Formats.playbackTime(length), size = 13.sp, weight = FontWeight.Bold)
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (!isLive) Tool(Symbols.Back10, "10 Sekunden zurück") { connect.seek((connect.position() - 10).coerceAtLeast(0.0)) }
                    if (isLive) target.zap(-1)?.let { command -> Tool(Symbols.ChevronUp, "Voriger Sender") { connect.press(command) } }
                    Tool(if (target.isPaused) Symbols.Play else Symbols.Pause, if (target.isPaused) "Weiter" else "Pause", isBig = true) { connect.steer("PlayPause") }
                    if (isLive) target.zap(1)?.let { command -> Tool(Symbols.ChevronDown, "Nächster Sender") { connect.press(command) } }
                    if (!isLive) Tool(Symbols.Forward30, "30 Sekunden vor") { connect.seek(connect.position() + 30) }
                    if (item.kind == ItemKind.Episode) Tool(Symbols.Next, "Nächste Folge") { connect.steer("NextTrack") }
                    Tool(Symbols.Close, "Beenden") { connect.steer("Stop") }
                }
                if (target.can("SetVolume")) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    Tool(if (target.playState?.isMuted == true) Symbols.Muted else Symbols.Volume, "Stumm") { connect.press("ToggleMute") }
                    Track(wantedVolume ?: ((target.playState?.volumeLevel ?: 50) / 100f), { wantedVolume = it }, Modifier.weight(1f), "Lautstärke")
                }
            }
        }
        connect.failure?.let { Words(it, inner, weight = FontWeight.Bold) }
        if (item?.kind == ItemKind.Channel) RemoteSettings(target, state, inner, null, null)
        else if (item != null) RemoteSettings(target, state, inner, { app.changeSource(target) }, {
            // Holt den Film vom anderen Gerät hierher, an derselben Stelle und mit derselben Quelle.
            val (position, version) = connect.position() to target.playState?.mediaSourceId
            connect.steer("Stop")
            connect.release()
            app.playHere(item, position, version)
        })
        if (item?.kind == ItemKind.Channel) RemoteChannels(item)
        else if (title != null) RemoteDetails(title, parts, connect.position(now))
        RemotePicker(target.name, title?.similar.orEmpty())
        // Nur Fernseher kennen Tasten wie auf einer Fernbedienung.
        if (target.can("MoveUp")) ThemedPanel(inner.fillMaxWidth()) {
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
                Tool(Symbols.ChevronUp, "Hoch") { connect.press("MoveUp") }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Tool(Symbols.ChevronLeft, "Links") { connect.press("MoveLeft") }
                    Tool(Symbols.Check, "OK", isBig = true) { connect.press("Select") }
                    Tool(Symbols.ChevronRight, "Rechts") { connect.press("MoveRight") }
                }
                Tool(Symbols.ChevronDown, "Runter") { connect.press("MoveDown") }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Tool(Symbols.Back, "Zurück auf dem Gerät") { connect.press("Back") }
                    Tool(Symbols.Home, "Startseite") { connect.press("GoHome") }
                }
            }
        }
        ThemedButton("Trennen", connect::release, inner, symbol = Symbols.Logout)
    }
}

/** Filme und Serien zum sofortigen Abspielen auf dem anderen Gerät: Suche, Angefangenes und Neues. */
@Composable
private fun RemotePicker(name: String, similar: List<JellyfinItem>) {
    val (app, client) = LocalApp.current to LocalClient.current
    val input = rememberTextFieldState()
    var rows by remember { mutableStateOf<List<Triple<String, List<JellyfinItem>, Boolean>>?>(null) }
    var hits by remember { mutableStateOf<List<JellyfinItem>?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var state by remember { mutableStateOf<String?>(null) }
    val term = input.text.toString().trim()
    LaunchedEffect(client, app.libraryVersion) { attempt { app.resume.load(client, app.libraryVersion) } }
    LaunchedEffect(client) {
        coroutineScope {
            // Fällt eine Reihe aus, stehen die anderen trotzdem da.
            val resume = async { attempt { client.resumeItems(limit = 12) } }
            val next = async { attempt { client.nextUp(12) } }
            val movies = async { attempt { client.titles(TitleQuery(listOf("Movie"), sort = TitleSort.Newest), limit = 20) } }
            val series = async { attempt { client.titles(TitleQuery(listOf("Series"), sort = TitleSort.Newest), limit = 20) } }
            rows = listOf(
                Triple("Weiterschauen", resume.await().orEmpty(), true), Triple("Nächste Folgen", next.await().orEmpty(), true),
                Triple("Neue Filme", movies.await().orEmpty(), false), Triple("Neue Serien", series.await().orEmpty(), false),
            )
        }
    }
    LaunchedEffect(term) {
        hits = null
        failure = null
        if (term.isEmpty()) return@LaunchedEffect
        // Erst wenn man kurz innehält, fragt die App. Sonst wäre es bei jedem Buchstaben eine Anfrage.
        delay(320)
        try {
            hits = client.items(types = listOf("Movie", "Series"), searchTerm = term, limit = 24).items
        } catch (error: JellyfinException) {
            failure = Formats.errorText(error)
        }
    }
    LaunchedEffect(state) {
        if (state == null) return@LaunchedEffect
        delay(6000)
        state = null
    }
    val choose: (JellyfinItem) -> Unit = { item ->
        // Bei einer Serie die nächste offene Folge
        app.connect.pick(
            { (if (item.kind == ItemKind.Series) client.episodeToPlay(item.id) else item)?.let(app.resume::apply) },
            play = { title -> app.connect.target?.let { app.playOn(it, title) { state = "„${title.seriesName?.let { "$it, ${title.episodeLabel}" } ?: title.title}“ startet auf „$name“ …" } } },
        ) { found ->
            found.fold({ title -> if (title == null) state = "Zu „${item.title}“ gibt es noch keine Folgen." }, { state = Formats.errorText(it as Exception) })
        }
    }
    val inner = Modifier.padding(horizontal = metrics.edge)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionTitle("Etwas abspielen", inner)
        Field(input, "Film oder Serie suchen", inner.widthIn(max = 520.dp).fillMaxWidth(), symbol = Symbols.Search, hasClear = true)
        state?.let { Words(it, inner, weight = FontWeight.Bold) }
        val found = hits
        if (term.isNotEmpty()) {
            val problem = failure
            if (problem != null) Words(problem, inner, weight = FontWeight.Bold)
            else if (found == null) Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { BusyRing() }
            else if (found.isEmpty()) Words("Zu „$term“ gibt es auf dem Server nichts.", inner)
            else ItemRow("Treffer", found, onChoose = choose)
        } else {
            if (similar.isNotEmpty()) ItemRow("Das könnte dir auch gefallen", similar, onChoose = choose)
            // Angefangenes von Trakt, Simkl und WeTrakr, falls das in den Einstellungen eingeschaltet ist.
            app.resume.shelf?.let { ItemRow(it.title(LocalTheme.current.spec.words), it.items, true, choose) }
            rows?.forEach { (title, items, isWide) -> if (items.isNotEmpty()) ItemRow(title, items, isWide, choose) } ?: Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { BusyRing() }
        }
    }
}

/** Schmale Leiste, solange ein anderes Gerät verbunden ist oder eine Watch Party läuft. */
@Composable
internal fun TogetherBar(onRemote: () -> Unit, onParty: () -> Unit, modifier: Modifier = Modifier) {
    val app = LocalApp.current
    val theme = LocalTheme.current
    val (connect, party) = app.connect to app.party
    val target = connect.target
    if (target == null && !party.isActive) return
    CompositionLocalProvider(LocalInk provides theme.colors.surface.text) {
        Box(modifier.padding(10.dp, 6.dp)) {
            Row(Modifier.background(theme.colors.surface.color, Capsule).padding(18.dp, 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                if (target != null) {
                    Pressable(onRemote, Modifier.weight(1f, fill = false), label = "${target.name} steuern", focusScale = 1.01f) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(symbol(target), 24.dp)
                            Column {
                                Words(target.name, size = 14.sp, weight = FontWeight.Black, lines = 1)
                                Words(target.nowPlayingItem?.let { it.seriesName ?: it.title } ?: "Verbunden", size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 1)
                            }
                        }
                    }
                    if (target.nowPlayingItem != null) Pressable({ connect.steer("PlayPause") }, label = if (target.isPaused) "Weiter" else "Pause") {
                        Icon(if (target.isPaused) Symbols.Play else Symbols.Pause, 26.dp, modifier = Modifier.padding(6.dp))
                    }
                    Pressable(connect::release, label = "Trennen") { Icon(Symbols.Close, 20.dp, modifier = Modifier.padding(6.dp)) }
                } else {
                    Pressable(onParty, Modifier.weight(1f, fill = false), label = "Watch Party zeigen", focusScale = 1.01f) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Symbols.People, 24.dp)
                            Words("Watch Party ${party.code} · ${party.members.size} dabei", size = 14.sp, weight = FontWeight.Black, lines = 1)
                        }
                    }
                    if (party.canReturn) ThemedButton("Wieder einsteigen", party::comeBack, isProminent = true)
                }
            }
        }
    }
}
