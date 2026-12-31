package app.pluuu.player.views

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.AnimeCharacter
import app.pluuu.kit.AudioLayout
import app.pluuu.kit.Chapter
import app.pluuu.kit.Chapters
import app.pluuu.kit.DiscoverItem
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.PluuuOrder
import app.pluuu.kit.RemoteChoice
import app.pluuu.kit.RemoteDevice
import app.pluuu.kit.RemoteState
import app.pluuu.kit.StreamQuality
import app.pluuu.kit.TrackerCatalog
import app.pluuu.kit.TrackerService
import app.pluuu.kit.TrackerToken
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Formats
import app.pluuu.player.core.attempt
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.ProgressLine
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private enum class RemoteSheet { Audio, Subtitles, Speakers, Quality, Upscaling, Rating }

/** Was die Fernbedienung über den Titel nachschlägt, der auf dem anderen Gerät läuft. */
@Stable
internal class RemoteTitle(val item: JellyfinItem) {
    var details by mutableStateOf<JellyfinItem?>(null)
        private set

    /** Rollen, Bewertung und Favorit gehören zur Serie, nicht zur einzelnen Folge. */
    var whole by mutableStateOf<JellyfinItem?>(null)
        private set
    var figures by mutableStateOf<List<AnimeCharacter>>(emptyList())
        private set
    var similar by mutableStateOf<List<JellyfinItem>>(emptyList())
        private set

    suspend fun load(app: AppModel, client: JellyfinClient) {
        if (item.kind == ItemKind.Channel) return
        val found = attempt { client.item(item.id) } ?: item
        details = found
        val main = found.seriesId?.let { attempt { client.item(it) } } ?: found
        whole = main
        similar = attempt { client.similar(main.id) }.orEmpty()
        if (app.isAnime(app.characters.recognize(main, client))) figures = try {
            app.characters.load(main)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            emptyList()
        }
    }
}

/** Bild und Ton auf dem anderen Gerät: was gerade läuft und was sich umstellen lässt. Jede Zeile steht immer da, notfalls mit dem Grund, warum es nicht geht. */
@Composable
internal fun RemoteSettings(target: RemoteDevice, state: RemoteState, modifier: Modifier, onSource: (() -> Unit)?, onFetch: (() -> Unit)?) {
    val connect = LocalApp.current.connect
    var sheet by remember(target.nowPlayingItem?.id) { mutableStateOf<RemoteSheet?>(null) }
    // Was eben gewählt wurde, steht sofort da. Das Gerät braucht ein paar Sekunden, bis es das bestätigt.
    var chosen by remember(target.nowPlayingItem?.id) { mutableStateOf<Map<RemoteSheet, String>>(emptyMap()) }
    LaunchedEffect(chosen) {
        delay(12_000)
        chosen = emptyMap()
    }
    fun name(kind: RemoteSheet, choices: List<RemoteChoice>) = chosen[kind] ?: choices.firstOrNull { it.isOn }?.name
    ThemedPanel(modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Words("Bild und Ton", Modifier.padding(bottom = 4.dp), 18.sp, FontWeight.Black)
            for ((name, value) in listOf("Bild" to state.picture, "Ton" to state.sound, "Datei" to state.file, "Weg" to state.way)) if (value != null) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Words(name, Modifier.width(52.dp), 14.sp, FontWeight.Black, color = LocalTheme.current.colors.highlight.color)
                Words(value, size = 14.sp, weight = FontWeight.SemiBold)
            }
            Setting(Symbols.Volume, "Sprache", name(RemoteSheet.Audio, state.audio) ?: "Auswählen", state.audioNote) { sheet = RemoteSheet.Audio }
            Setting(Symbols.Subtitles, "Untertitel", name(RemoteSheet.Subtitles, state.subtitles) ?: "Auswählen", state.subtitleNote) { sheet = RemoteSheet.Subtitles }
            Setting(Symbols.Sliders, "Tonausgabe", chosen[RemoteSheet.Speakers] ?: state.layout?.title ?: "Stereo, 5.1, 7.1 oder Dolby Atmos", state.layoutNote) { sheet = RemoteSheet.Speakers }
            Setting(Symbols.Monitor, "Umwandeln", chosen[RemoteSheet.Quality] ?: state.quality?.title ?: "Original oder kleiner", state.qualityNote) { sheet = RemoteSheet.Quality }
            val scaling = listOfNotNull(name(RemoteSheet.Upscaling, state.upscaling) ?: "Aus", state.report?.upscalingStatus).joinToString(" · ")
            Setting(Symbols.Sparkles, "Hochskalieren", scaling, state.upscalingNote) { sheet = RemoteSheet.Upscaling }
            if (onSource != null) Setting(Symbols.List, "Andere Quelle", state.source?.name?.lineSequence()?.first() ?: "Zum Beispiel 4K oder 1080p", null, onSource)
            if (onFetch != null) Setting(Symbols.Phone, "Hier weiterschauen", "Holt den Film an derselben Stelle auf dieses Gerät", null, onFetch)
        }
    }
    fun keep(kind: RemoteSheet, name: String) { chosen = chosen + (kind to name) }
    fun track(kind: RemoteSheet, choices: List<RemoteChoice>, place: Int) = choices.getOrNull(place)?.let { choice ->
        keep(kind, choice.name)
        val isAudio = kind == RemoteSheet.Audio
        if (state.report != null) connect.order(if (isAudio) PluuuOrder.Audio(choice.id) else PluuuOrder.Subtitles(choice.id))
        else connect.press(if (isAudio) "SetAudioStreamIndex" else "SetSubtitleStreamIndex", "Index" to choice.id)
    }
    when (sheet) {
        RemoteSheet.Audio -> Choices("Sprache", state.audio.map { it.name }, state.audio.indexOfFirst { it.isOn }, { sheet = null }) { track(RemoteSheet.Audio, state.audio, it) }
        RemoteSheet.Subtitles -> Choices("Untertitel", state.subtitles.map { it.name }, state.subtitles.indexOfFirst { it.isOn }, { sheet = null }) { track(RemoteSheet.Subtitles, state.subtitles, it) }
        RemoteSheet.Speakers -> Choices("Tonausgabe auf „${target.name}“", AudioLayout.entries.map { it.title }, state.layout?.ordinal ?: -1, { sheet = null }) {
            val layout = AudioLayout.entries[it]
            keep(RemoteSheet.Speakers, layout.title)
            connect.order(PluuuOrder.Layout(layout))
        }
        RemoteSheet.Quality -> Choices("Umwandeln für „${target.name}“", StreamQuality.entries.map { it.description }, state.quality?.ordinal ?: -1, { sheet = null }) {
            val quality = StreamQuality.entries[it]
            keep(RemoteSheet.Quality, quality.title)
            connect.order(PluuuOrder.Quality(quality))
        }
        RemoteSheet.Upscaling -> Choices("Hochskalieren auf „${target.name}“", state.upscaling.map { it.name }, state.upscaling.indexOfFirst { it.isOn }, { sheet = null }) { place ->
            state.upscaling.getOrNull(place)?.let {
                keep(RemoteSheet.Upscaling, it.name)
                connect.order(PluuuOrder.Upscaling(it.id))
            }
        }
        else -> {}
    }
}

@Composable
private fun Setting(symbol: String, title: String, value: String, note: String?, onClick: () -> Unit) {
    val color = LocalTheme.current.colors.background
    val content = @Composable {
        CompositionLocalProvider(LocalInk provides color.text) {
            Row(Modifier.fillMaxWidth().background(color.color.copy(alpha = if (note == null) 1f else 0.45f), rounded(12f)).padding(12.dp, 9.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Icon(symbol, 22.dp)
                Column(Modifier.weight(1f)) {
                    Words(title, size = 14.5.sp, weight = FontWeight.ExtraBold)
                    Words(note ?: value, size = 12.5.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 2)
                }
                if (note == null) Icon(Symbols.ChevronRight, 20.dp)
            }
        }
    }
    if (note == null) Pressable(onClick, Modifier.fillMaxWidth(), label = title, shape = rounded(12f), focusScale = 1.01f) { content() } else content()
}

/** Alles zum Titel, der auf dem anderen Gerät läuft: Kapitel, Figuren, Merken und Bewerten. */
@Composable
internal fun RemoteDetails(title: RemoteTitle, parts: List<Chapter>, position: Double) {
    val (app, client) = LocalApp.current to LocalClient.current
    val scope = rememberCoroutineScope()
    val item = title.item
    var isRating by remember(item.id) { mutableStateOf(false) }
    var figure by remember(item.id) { mutableStateOf<AnimeCharacter?>(null) }
    var message by remember(item.id) { mutableStateOf<String?>(null) }
    var stars by remember(item.id) { mutableStateOf<Int?>(null) }
    LaunchedEffect(message) {
        if (message == null) return@LaunchedEffect
        delay(6000)
        message = null
    }
    val known = title.details ?: item
    val inner = Modifier.padding(horizontal = metrics.edge).widthIn(max = 760.dp)
    if (parts.isNotEmpty()) RemoteRow("Kapitel") {
        val current = Chapters.current(parts, position)
        val list = rememberLazyListState(current.coerceAtLeast(0))
        LazyRow(state = list, contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            itemsIndexed(parts, { _, chapter -> chapter.start }) { index, chapter ->
                Tile(chapter.title, Formats.playbackTime(chapter.start), index == current, { if (chapter.image != null) RemoteImage(chapter.image, Modifier.fillMaxWidth().aspectRatio(16f / 9)) }) { app.connect.seek(chapter.start) }
            }
        }
    }
    if (title.figures.isNotEmpty()) {
        RemoteFigures(title.figures, inner) { figure = it }
    } else {
        val people = (title.whole?.people.orEmpty() + known.people.orEmpty()).filter { it.isActor }.distinctBy { it.id to it.role }.take(30)
        if (people.isNotEmpty()) RemoteRow("Charaktere") {
            val open = LocalOpen.current
            LazyRow(contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                itemsIndexed(people, { index, person -> "${person.id}-$index" }) { _, person ->
                    val role = person.role?.takeIf { it.isNotEmpty() }
                    Person(role ?: person.name.orEmpty(), role?.let { person.name }, client.imageUrl(person, 240)) { open(Route.Person(person)) }
                }
            }
        }
    }
    figure?.let { CharacterSheet(it) { figure = null } }
    title.whole?.let { main ->
        ThemedPanel(inner.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Words("Merken und bewerten", size = 18.sp, weight = FontWeight.Black)
                Flow(10.dp) {
                    var isFavorite by remember(main.id) { mutableStateOf(main.userData?.isFavorite == true) }
                    ThemedButton(if (isFavorite) "Favorit" else "Zu den Favoriten", {
                        val wanted = !isFavorite
                        isFavorite = wanted
                        scope.launch {
                            message = try {
                                client.setFavorite(wanted, main.id)
                                app.libraryChanged()
                                if (wanted) "„${main.title}“ ist jetzt ein Favorit." else "Kein Favorit mehr."
                            } catch (error: JellyfinException) {
                                isFavorite = !wanted
                                Formats.errorText(error)
                            }
                        }
                    }, isProminent = isFavorite, symbol = if (isFavorite) Symbols.Star else Symbols.StarLine, place = "favorit")
                    fun work(done: String, isOnlyTrakt: Boolean = false, action: suspend (TrackerCatalog, DiscoverItem, TrackerToken) -> Unit) = scope.launch {
                        val (services, problem) = app.trackers.everywhere(main, if (isOnlyTrakt) setOf(TrackerService.Trakt) else TrackerCatalog.services.toSet(), action)
                        message = if (services.isEmpty()) problem ?: "Melde dich dafür in den Einstellungen bei einem Tracker an." else "$done bei ${services.joinToString(" und ")}."
                    }
                    ThemedButton("Zur Trakt-Bibliothek", {
                        if (app.trackers.isConnected(TrackerService.Trakt)) work("In deiner Sammlung", isOnlyTrakt = true) { catalog, entry, token -> catalog.setCollection(entry, true, token) }
                        else message = "Melde dich dafür in den Einstellungen unter „Tracker“ bei Trakt an."
                    }, symbol = Symbols.Plus)
                    ThemedButton("Merkliste", { work("Auf der Merkliste") { catalog, entry, token -> catalog.setWatchlist(entry, true, token) } }, symbol = Symbols.BookmarkLine)
                    ThemedButton(stars?.let { "Bewertet: $it" } ?: "Bewerten", { isRating = true }, symbol = Symbols.Star, place = "bewerten")
                    if (isRating) Sheet({ isRating = false }) {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Words("„${main.title}“ bewerten", size = 19.sp, weight = FontWeight.Black)
                            Flow(8.dp) {
                                for (value in 1..10) ThemedButton("$value", {
                                    stars = value
                                    isRating = false
                                    work("Mit $value von 10 bewertet") { catalog, entry, token -> catalog.rate(entry, value, token) }
                                }, isProminent = stars == value, label = "Mit $value bewerten")
                            }
                        }
                    }
                }
                message?.let { Words(it, weight = FontWeight.Bold) }
            }
        }
    }
    known.overview?.takeIf { it.isNotEmpty() }?.let { ThemedPanel(inner.fillMaxWidth()) { Words(it, size = 14.sp) } }
}

@Composable
private fun RemoteRow(title: String, content: @Composable () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
    SectionTitle(title, Modifier.padding(horizontal = metrics.edge))
    content()
}

@Composable
private fun Choices(title: String, names: List<String>, selected: Int, onClose: () -> Unit, onChoose: (Int) -> Unit) = Sheet(onClose) {
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Words(title, Modifier.padding(12.dp, 10.dp, 12.dp, 4.dp), 18.sp, FontWeight.Black)
        for ((index, name) in names.withIndex()) Pressable({
            onChoose(index)
            onClose()
        }, Modifier.fillMaxWidth(), label = name, shape = rounded(10f), focusScale = 1.01f) {
            Row(Modifier.fillMaxWidth().padding(12.dp, 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Icon(if (index == selected) Symbols.CheckCircle else Symbols.Circle, 20.dp)
                Words(name, weight = if (index == selected) FontWeight.ExtraBold else FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun Tile(title: String, detail: String, isCurrent: Boolean, picture: @Composable () -> Unit, onClick: () -> Unit) {
    val color = LocalTheme.current.colors.run { if (isCurrent) accent else surface }
    Pressable(onClick, Modifier.width(158.dp), label = title, shape = rounded(12f)) {
        CompositionLocalProvider(LocalInk provides color.text) {
            Column(Modifier.fillMaxWidth().background(color.color, rounded(12f)).clip(rounded(12f))) {
                picture()
                Column(Modifier.padding(10.dp, 8.dp)) {
                    Words(title, size = 13.sp, weight = FontWeight.ExtraBold, lines = 1)
                    Words(detail, size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 1)
                }
            }
        }
    }
}

@Composable
private fun Person(name: String, detail: String?, picture: String?, onClick: () -> Unit) = Pressable(onClick, Modifier.width(104.dp), label = name, shape = rounded(12f)) {
    Column(Modifier.fillMaxWidth().padding(4.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
        RemoteImage(picture, Modifier.size(82.dp).clip(Capsule))
        Words(name, size = 12.5.sp, weight = FontWeight.ExtraBold, lines = 2)
        if (detail != null) Words(detail, size = 11.sp, weight = FontWeight.SemiBold, opacity = 0.75f, lines = 1)
    }
}

/** Läuft auf dem anderen Gerät ein Sender, stehen hier alle anderen mit ihrem Programm. Ein Druck schaltet dort um. */
@Composable
internal fun RemoteChannels(playing: JellyfinItem) {
    val (app, client) = LocalApp.current to LocalClient.current
    val model = app.live(client)
    LaunchedEffect(model) { model.open() }
    var opened by remember { mutableStateOf<String?>(null) }
    val channels = model.channels
    RemoteRow("Sender und Programm") {
        if (channels == null) return@RemoteRow Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { model.failure?.let { Words(it) } ?: BusyRing() }
        val list = rememberLazyListState(channels.indexOfFirst { it.id == playing.id }.coerceAtLeast(0))
        LazyColumn(Modifier.fillMaxWidth().widthIn(max = 760.dp).height(430.dp), list, PaddingValues(horizontal = metrics.edge, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(channels, { it.id }) { channel ->
                LaunchedEffect(channel.id) { Instant.now().let { model.need(listOf(channel.id), it, it.plusSeconds(21_600)) } }
                val (now, isPlaying) = Instant.now() to (channel.id == playing.id)
                val color = LocalTheme.current.colors.run { if (isPlaying) accent else surface }
                Pressable({ if (isPlaying) opened = if (opened == channel.id) null else channel.id else app.connect.play(channel, 0.0) }, Modifier.fillMaxWidth(), label = channel.title, shape = rounded(12f), focusScale = 1.01f) {
                    CompositionLocalProvider(LocalInk provides color.text) {
                        Column(Modifier.fillMaxWidth().background(color.color, rounded(12f)).padding(10.dp), Arrangement.spacedBy(4.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                ChannelLogo(channel, Modifier.size(58.dp, 42.dp))
                                Column(Modifier.weight(1f)) {
                                    Words(listOfNotNull(channel.channelNumber, channel.title).joinToString("  "), size = 14.sp, weight = FontWeight.ExtraBold, lines = 1)
                                    model.current(channel.id)?.let { Words("${it.title} · bis ${Formats.clock(it.end)}", size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.85f, lines = 1) }
                                }
                                ThemedButton(null, { opened = if (opened == channel.id) null else channel.id }, symbol = if (opened == channel.id) Symbols.ChevronUp else Symbols.ChevronDown, label = "Programm von ${channel.title}")
                            }
                            model.current(channel.id)?.progress(now)?.let { ProgressLine(it.toFloat(), Modifier.fillMaxWidth(), 4.dp, isPlaying) }
                            if (opened == channel.id) for (program in model.programs(channel.id).orEmpty().filter { it.end?.isAfter(now) == true }.take(12))
                                Words("${Formats.clock(program.start)}  ${program.title}", size = 12.5.sp, weight = FontWeight.SemiBold, lines = 1)
                        }
                    }
                }
            }
        }
    }
}
