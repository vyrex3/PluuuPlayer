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
import app.pluuu.kit.Chapters
import app.pluuu.kit.DiscoverItem
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.JellyfinStream
import app.pluuu.kit.LosslessAudio
import app.pluuu.kit.MediaBadges
import app.pluuu.kit.RemoteDevice
import app.pluuu.kit.TrackerCatalog
import app.pluuu.kit.TrackerService
import app.pluuu.kit.TrackerToken
import app.pluuu.kit.chapters
import app.pluuu.kit.setAudioLayout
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
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private enum class RemoteSheet { Audio, Subtitles, Speakers, Rating }

/** Alles zum Titel, der auf dem anderen Gerät läuft: Format, Sprache, Kapitel, Figuren, Merken und Bewerten. */
@Composable
internal fun RemoteDetails(target: RemoteDevice, item: JellyfinItem, position: Double, onSimilar: (List<JellyfinItem>) -> Unit) {
    val (app, client) = LocalApp.current to LocalClient.current
    val scope = rememberCoroutineScope()
    val connect = app.connect
    var details by remember(item.id) { mutableStateOf<JellyfinItem?>(null) }
    // Rollen, Bewertung und Favorit gehören zur Serie, nicht zur einzelnen Folge.
    var whole by remember(item.id) { mutableStateOf<JellyfinItem?>(null) }
    var figures by remember(item.id) { mutableStateOf<List<AnimeCharacter>>(emptyList()) }
    var sheet by remember(item.id) { mutableStateOf<RemoteSheet?>(null) }
    var figure by remember(item.id) { mutableStateOf<AnimeCharacter?>(null) }
    var message by remember(item.id) { mutableStateOf<String?>(null) }
    var stars by remember(item.id) { mutableStateOf<Int?>(null) }
    LaunchedEffect(item.id) {
        val found = attempt { client.item(item.id) } ?: item
        details = found
        val main = found.seriesId?.let { attempt { client.item(it) } } ?: found
        whole = main
        onSimilar(attempt { client.similar(main.id) }.orEmpty())
        if (app.isAnime(main)) figures = try {
            app.characters.load(main)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            emptyList()
        }
    }
    LaunchedEffect(message) {
        if (message == null) return@LaunchedEffect
        delay(6000)
        message = null
    }
    val known = details ?: item
    val source = known.mediaSources?.let { all -> all.firstOrNull { it.id == target.playState?.mediaSourceId } ?: all.firstOrNull() }
    val inner = Modifier.padding(horizontal = metrics.edge).widthIn(max = 760.dp)
    ThemedPanel(inner.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (source != null) Flow(8.dp) {
                MediaBadges.line(source, target.playState?.audioStreamIndex).forEach { Sticker(it) }
                target.transcodingInfo?.takeIf { target.playState?.playMethod == "Transcode" }?.let { change ->
                    val parts = listOfNotNull(change.videoCodec?.takeIf { change.isVideoDirect != true }?.uppercase(), change.audioCodec?.takeIf { change.isAudioDirect != true }?.uppercase())
                    Sticker("Umgewandelt" + if (parts.isEmpty()) "" else ": ${parts.joinToString(", ")}")
                }
            }
            Flow(10.dp) {
                if (source != null && source.audioStreams.isNotEmpty() && target.can("SetAudioStreamIndex")) ThemedButton("Sprache", { sheet = RemoteSheet.Audio }, symbol = Symbols.Volume)
                if (source != null && source.subtitleStreams.isNotEmpty() && target.can("SetSubtitleStreamIndex")) ThemedButton("Untertitel", { sheet = RemoteSheet.Subtitles }, symbol = Symbols.Subtitles)
                if (target.isPluuu) ThemedButton("Tonausgabe", { sheet = RemoteSheet.Speakers }, symbol = Symbols.Sliders)
                whole?.let { main ->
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
                    if (app.trackers.isConnected(TrackerService.Trakt)) ThemedButton("Zur Trakt-Bibliothek", { work("In deiner Sammlung", isOnlyTrakt = true) { catalog, entry, token -> catalog.setCollection(entry, true, token) } }, symbol = Symbols.Plus)
                    ThemedButton("Merkliste", { work("Auf der Merkliste") { catalog, entry, token -> catalog.setWatchlist(entry, true, token) } }, symbol = Symbols.BookmarkLine)
                    ThemedButton(stars?.let { "Bewertet: $it" } ?: "Bewerten", { sheet = RemoteSheet.Rating }, symbol = Symbols.Star, place = "bewerten")
                    if (sheet == RemoteSheet.Rating) Sheet({ sheet = null }) {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Words("„${main.title}“ bewerten", size = 19.sp, weight = FontWeight.Black)
                            Flow(8.dp) {
                                for (value in 1..10) ThemedButton("$value", {
                                    stars = value
                                    sheet = null
                                    work("Mit $value von 10 bewertet") { catalog, entry, token -> catalog.rate(entry, value, token) }
                                }, isProminent = stars == value, label = "Mit $value bewerten")
                            }
                        }
                    }
                }
            }
            message?.let { Words(it, weight = FontWeight.Bold) }
        }
    }
    when (sheet) {
        RemoteSheet.Audio -> Choices("Sprache", source?.audioStreams.orEmpty().map { it.index to audioName(it) }, target.playState?.audioStreamIndex ?: source?.audioStreams?.firstOrNull { it.isDefault == true }?.index, { sheet = null }) {
            connect.press("SetAudioStreamIndex", "Index" to "$it")
        }
        RemoteSheet.Subtitles -> Choices(
            "Untertitel", listOf<Pair<Int?, String>>(-1 to "Aus") + source?.subtitleStreams.orEmpty().map { it.index to (it.displayTitle ?: Formats.language(it.language) ?: "Untertitel") }, target.playState?.subtitleStreamIndex ?: -1, { sheet = null },
        ) { connect.press("SetSubtitleStreamIndex", "Index" to "$it") }
        RemoteSheet.Speakers -> Choices("Tonausgabe auf „${target.name}“", AudioLayout.entries.map { it.ordinal to it.title }, null, { sheet = null }) { chosen ->
            AudioLayout.entries.getOrNull(chosen)?.let { layout ->
                connect.act { client, device -> client.setAudioLayout(device, layout) }
                message = "„${target.name}“ gibt den Ton jetzt so aus: ${layout.title}"
            }
        }
        else -> {}
    }
    figure?.let { CharacterSheet(it) { figure = null } }

    val length = known.runtimeSeconds ?: 0.0
    val parts = remember(known) { client.chapters(known, length) }
    if (parts.isNotEmpty()) RemoteRow("Kapitel") {
        val current = Chapters.current(parts, position)
        val list = rememberLazyListState(current.coerceAtLeast(0))
        LazyRow(state = list, contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            itemsIndexed(parts, { _, chapter -> chapter.start }) { index, chapter ->
                Tile(chapter.title, Formats.playbackTime(chapter.start), index == current, { if (chapter.image != null) RemoteImage(chapter.image, Modifier.fillMaxWidth().aspectRatio(16f / 9)) }) { connect.seek(chapter.start) }
            }
        }
    }
    if (figures.isNotEmpty()) RemoteRow("Charaktere") {
        LazyRow(contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            items(figures, { it.id }) { character -> Person(character.name, if (character.isMain) "Hauptfigur" else "Nebenfigur", character.image) { figure = character } }
        }
    } else {
        val people = (whole?.people.orEmpty() + known.people.orEmpty()).filter { it.isActor }.distinctBy { it.id to it.role }.take(30)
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
    known.overview?.takeIf { it.isNotEmpty() }?.let { ThemedPanel(inner.fillMaxWidth()) { Words(it, size = 14.sp) } }
}

private fun audioName(stream: JellyfinStream) = listOfNotNull(
    Formats.language(stream.language) ?: stream.title ?: "Tonspur", MediaBadges.audioName(stream.codec.orEmpty(), stream.profile, stream.audioSpatialFormat == "DolbyAtmos" || stream.profile.orEmpty().contains("Atmos"), stream.audioSpatialFormat == "DTSX"),
    MediaBadges.channelLayout(stream.channels ?: 0), if (LosslessAudio.isLossless(stream.codec.orEmpty(), stream.profile)) "Lossless" else null,
).joinToString(" · ")

@Composable
private fun RemoteRow(title: String, content: @Composable () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
    SectionTitle(title, Modifier.padding(horizontal = metrics.edge))
    content()
}

@Composable
private fun Choices(title: String, choices: List<Pair<Int?, String>>, selected: Int?, onClose: () -> Unit, onChoose: (Int) -> Unit) = Sheet(onClose) {
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Words(title, Modifier.padding(12.dp, 10.dp, 12.dp, 4.dp), 18.sp, FontWeight.Black)
        for ((index, name) in choices) Pressable({
            if (index != null) onChoose(index)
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
