package app.pluuu.player.player

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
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
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import app.pluuu.kit.AnimeCharacter
import app.pluuu.kit.Chapters
import app.pluuu.kit.ImageShape
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.JellyfinPerson
import app.pluuu.kit.StreamMethod
import app.pluuu.kit.VersionInfo
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Formats
import app.pluuu.player.core.attempt
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalFocusMemory
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.ProgressLine
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import app.pluuu.player.views.ChannelLogo
import app.pluuu.player.views.CharacterProfile
import app.pluuu.player.views.LocalClient
import app.pluuu.player.views.RemoteImage
import app.pluuu.player.views.SeriesModel
import java.time.Instant
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

enum class PlayerTab(val title: String) { Channels("Sender"), Guide("Programm"), Episodes("Folgen"), Chapters("Kapitel"), Info("Info"), Characters("Charaktere"), Source("Quelle") }

/** Ein geöffnetes Seitenfenster. Ohne [tab] beginnt es beim ersten Reiter. */
class OpenPanel(val tab: PlayerTab? = null)

/** Seitenfenster im Player: Folgen, Kapitel, Info, Charaktere und Quelle, beim Fernsehen Sender und Programm. Das Bild läuft daneben weiter. */
@Composable
fun PlayerPanel(app: AppModel, playback: PlaybackController, series: SeriesModel?, start: PlayerTab?, onClose: () -> Unit) {
    val client = app.client ?: return
    val item = playback.item ?: return
    val isChannel = item.kind == ItemKind.Channel
    val tabs = PlayerTab.entries.filter {
        when (it) {
            PlayerTab.Channels, PlayerTab.Guide -> isChannel
            PlayerTab.Characters, PlayerTab.Info -> !isChannel
            PlayerTab.Episodes -> series != null
            PlayerTab.Chapters -> playback.chapters.isNotEmpty()
            PlayerTab.Source -> !isChannel && playback.active?.method != StreamMethod.Local
        }
    }
    var chosen by remember { mutableStateOf(start ?: tabs.first()) }
    val tab = if (chosen in tabs) chosen else tabs.first()
    val (theme, isTv) = LocalTheme.current to LocalIsTv.current
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        // Der Film daneben soll nicht dunkler werden.
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        LaunchedEffect(window) { window?.setDimAmount(0f) }
        CompositionLocalProvider(LocalFocusMemory provides null, LocalInk provides theme.colors.background.text) {
            Box(Modifier.fillMaxSize().clickable(remember { MutableInteractionSource() }, null, enabled = !isTv, onClick = onClose), Alignment.CenterEnd) {
                Column(
                    Modifier.fillMaxHeight().width(if (isTv) 430.dp else 400.dp).background(theme.colors.background.color.copy(alpha = 0.96f)).clickable(remember { MutableInteractionSource() }, null, enabled = !isTv) {}
                        // Links liegt der Film. Der Rand für die Kamera im Bildschirm zählt nur rechts.
                        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.End + WindowInsetsSides.Vertical)).padding(top = if (isTv) 22.dp else 8.dp),
                    Arrangement.spacedBy(6.dp),
                ) {
                    val selected = remember { FocusRequester() }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        // Kommt man mit der Fernbedienung nach oben, steht die Auswahl auf dem offenen Reiter.
                        // Der offene Reiter ist gleich zu sehen, auch wenn nicht alle nebeneinander passen.
                        val row = rememberLazyListState((tabs.indexOf(tab) - 1).coerceAtLeast(0))
                        LazyRow(
                            Modifier.weight(1f).focusProperties { onEnter = { selected.requestFocus() } }.focusGroup(), row, contentPadding = PaddingValues(horizontal = 18.dp, vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(if (isTv) 8.dp else 6.dp),
                        ) {
                            items(tabs) { entry -> ThemedButton(entry.title, { chosen = entry }, if (entry == tab) Modifier.focusRequester(selected) else Modifier, isProminent = entry == tab) }
                        }
                        if (!isTv) Box(Modifier.padding(end = 14.dp)) { ThemedButton(null, onClose, symbol = Symbols.Close, label = "Fertig") }
                    }
                    Box(Modifier.weight(1f)) {
                        when (tab) {
                            PlayerTab.Channels -> ChannelList(app, client, item)
                            PlayerTab.Guide -> ProgramList(app, client, item)
                            PlayerTab.Episodes -> if (series != null) Episodes(app, playback, client, series)
                            PlayerTab.Chapters -> ChapterList(playback)
                            PlayerTab.Info -> InfoList(playback, playback.details ?: item)
                            PlayerTab.Characters -> CharacterList(app, client, playback.details ?: item)
                            PlayerTab.Source -> Sources(playback)
                        }
                    }
                }
            }
        }
    }
}

/** Zeile mit Bild, wie Folgen, Kapitel und Figuren sie brauchen. */
@Composable
private fun PanelRow(
    title: String, details: String?, isCurrent: Boolean, modifier: Modifier = Modifier, picture: (@Composable () -> Unit)? = null, onClick: () -> Unit, more: @Composable () -> Unit = {},
) {
    val color = LocalTheme.current.colors.run { if (isCurrent) accent else surface }
    Pressable(onClick, modifier.fillMaxWidth(), label = title, shape = rounded(12f), focusScale = 1.01f) {
        CompositionLocalProvider(LocalInk provides color.text) {
            Row(Modifier.fillMaxWidth().background(color.color, rounded(12f)).padding(8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                picture?.invoke()
                Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
                    Words(title, size = 14.sp, weight = FontWeight.ExtraBold, lines = 2)
                    if (!details.isNullOrEmpty()) Words(details, size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.8f, lines = 2)
                    more()
                }
            }
        }
    }
}

/** Liste, die beim laufenden Eintrag beginnt. Am Fernseher steht dort auch gleich die Auswahl. */
@Composable
private fun PanelList(current: Int, header: (LazyListScope.() -> Unit)? = null, content: LazyListScope.(Modifier) -> Unit) {
    val list = rememberLazyListState((current - 1 + if (header != null) 1 else 0).coerceAtLeast(0))
    val focus = remember { FocusRequester() }
    LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(18.dp, 8.dp, 18.dp, 30.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
        header?.invoke(this)
        content(Modifier.focusRequester(focus))
    }
    if (LocalIsTv.current) LaunchedEffect(Unit) {
        repeat(20) {
            if (runCatching { focus.requestFocus() }.getOrDefault(false)) return@LaunchedEffect
            delay(60)
        }
    }
}

@Composable
private fun Hint(text: String) = Words(text, size = 13.sp, weight = FontWeight.SemiBold, opacity = 0.8f)

/** Staffeln und Folgen der Serie. Ein Druck wechselt sofort. */
@Composable
private fun Episodes(app: AppModel, playback: PlaybackController, client: JellyfinClient, series: SeriesModel) {
    val scope = rememberCoroutineScope()
    val playing = playback.item?.id
    // Nach einer Folge steht dort „Gesehen“, und die neue kann in einer anderen Staffel liegen.
    LaunchedEffect(app.libraryVersion) { series.load() }
    LaunchedEffect(playing) { playback.item?.let { series.follow(it) } }
    val episodes = series.episodes?.distinctBy { it.id }
    key(series.selected?.id, episodes == null) {
        val current = episodes.orEmpty().indexOfFirst { it.id == playing }
        PanelList(current, header = {
            if (series.seasons.size > 1) item("staffeln") {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 4.dp)) {
                    items(series.seasons, { it.id }) { season -> ThemedButton(season.title, { scope.launch { series.select(season) } }, isProminent = season.id == series.selected?.id) }
                }
            }
        }) { focused ->
            if (episodes == null) item("lädt") { Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { (series.failure ?: series.problem)?.let { Hint(it) } ?: BusyRing() } }
            else if (episodes.isEmpty()) item("leer") { Hint("Der Server kennt zu dieser Staffel keine Folgen.") }
            else itemsIndexed(episodes, { _, episode -> episode.id }) { index, episode ->
                val progress = episode.userData?.playedPercentage ?: 0.0
                val state = if (episode.id == playing) "Läuft gerade" else if (episode.isPlayed) "Gesehen" else if (progress > 1) "${progress.toInt()} % gesehen" else null
                PanelRow(
                    listOfNotNull(episode.indexNumber?.let { "$it." }, episode.title).joinToString(" "), listOfNotNull(state, episode.runtimeSeconds?.let(Formats::shortDuration)).joinToString(" · "), episode.id == playing,
                    if (index == current.coerceAtLeast(0)) focused else Modifier,
                    { Preview(app.downloads.image(episode.id, true) ?: client.imageUrl(episode, ImageShape.Landscape, 320), (progress / 100).toFloat().takeIf { progress > 1 && progress < 100 }) },
                    { app.playEpisode(episode) },
                )
            }
        }
    }
}

@Composable
private fun Preview(url: Any?, progress: Float? = null) = Box(Modifier.width(118.dp).aspectRatio(16f / 9).clip(rounded(7f))) {
    RemoteImage(url, Modifier.fillMaxSize())
    if (progress != null) ProgressLine(progress, Modifier.align(Alignment.BottomCenter).padding(6.dp), 5.dp)
}

/** Alle Sender mit dem, was gerade läuft und was danach kommt. Ein Druck schaltet um. */
@Composable
private fun ChannelList(app: AppModel, client: JellyfinClient, playing: JellyfinItem) {
    val model = app.live(client)
    LaunchedEffect(model) { model.open() }
    val channels = model.channels
    if (channels == null) return Box(Modifier.fillMaxSize(), Alignment.Center) { if (model.failure == null) BusyRing() else Hint(model.failure!!) }
    val start = remember(channels.isEmpty()) { channels.indexOfFirst { it.id == playing.id } }
    PanelList(start) { focused ->
        itemsIndexed(channels, { _, channel -> channel.id }) { index, channel ->
            LaunchedEffect(channel.id) { Instant.now().let { model.need(listOf(channel.id), it, it.plusSeconds(10_800)) } }
            val (now, next) = model.current(channel.id) to model.next(channel.id)
            PanelRow(
                listOfNotNull(channel.channelNumber, channel.title).joinToString("  "), now?.let { "${it.title} · bis ${Formats.clock(it.end)}" }, channel.id == playing.id, if (index == start.coerceAtLeast(0)) focused else Modifier,
                { CompositionLocalProvider(LocalClient provides client) { ChannelLogo(channel, Modifier.size(64.dp, 46.dp)) } },
                { if (channel.id != playing.id) app.tune(channel) },
            ) {
                now?.progress(Instant.now())?.let { ProgressLine(it.toFloat(), Modifier.fillMaxWidth().padding(vertical = 3.dp), 4.dp, channel.id == playing.id) }
                if (next != null) Words("${Formats.clock(next.start)}  ${next.title}", size = 12.sp, opacity = 0.8f, lines = 1)
            }
        }
        if (channels.isEmpty()) item("leer") { Hint("Dein Server kennt keine Sender.") }
    }
}

/** Was auf dem laufenden Sender in den nächsten Stunden kommt. */
@Composable
private fun ProgramList(app: AppModel, client: JellyfinClient, channel: JellyfinItem) {
    val model = app.live(client)
    val now = remember { Instant.now() }
    LaunchedEffect(channel.id) { model.need(listOf(channel.id), now, now.plusSeconds(43_200)) }
    val programs = model.programs(channel.id)?.filter { it.end?.isAfter(now) == true }
    var opened by remember(channel.id) { mutableStateOf<String?>(null) }
    if (programs == null) return Box(Modifier.fillMaxSize(), Alignment.Center) { model.programFailure?.let { Hint(it) } ?: BusyRing() }
    PanelList(0) { focused ->
        itemsIndexed(programs, { index, program -> "${program.id}-$index" }) { index, program ->
            val isRunning = program.start?.isAfter(now) != true
            val id = "${program.id}-$index"
            PanelRow("${Formats.clock(program.start)}  ${program.title}", if (isRunning) "Läuft gerade, bis ${Formats.clock(program.end)}" else "bis ${Formats.clock(program.end)}", isRunning, if (index == 0) focused else Modifier, onClick = { opened = if (opened == id) null else id }) {
                program.overview?.takeIf { it.isNotEmpty() }?.let { Words(it, size = 12.sp, opacity = 0.85f, lines = if (opened == id) 20 else 2) }
            }
        }
        if (programs.isEmpty()) item("leer") { Hint("Zu diesem Sender kennt dein Server kein Programm.") }
    }
}

/** Kapitel zum Anspringen. Fehlen sie, helfen feste Abschnitte. */
@Composable
private fun ChapterList(playback: PlaybackController) {
    val chapters = playback.chapters
    val current = Chapters.current(chapters, playback.position)
    val start = remember { current }
    val hasPictures = chapters.any { it.image != null }
    PanelList(start, header = if (playback.hasChapters) null else { { item("hinweis") { Hint("Dieser Titel hat keine Kapitel. Spring stattdessen in festen Schritten.") } } }) { focused ->
        itemsIndexed(chapters, { _, chapter -> chapter.start }) { index, chapter ->
            PanelRow(
                chapter.title, Formats.playbackTime(chapter.start), index == current, if (index == start.coerceAtLeast(0)) focused else Modifier, if (hasPictures) { { Preview(chapter.image) } } else null, { playback.seekTo(chapter.start) },
            )
        }
    }
}

/** Worum es geht, und was gerade läuft. */
@Composable
private fun InfoList(playback: PlaybackController, item: JellyfinItem) = PanelList(0) { focused ->
    item("titel") {
        Column(focused.then(readable()), Arrangement.spacedBy(4.dp)) {
            item.seriesName?.let { Words(it, weight = FontWeight.Bold, opacity = 0.8f) }
            Words(item.title, size = 21.sp, weight = FontWeight.Black)
        }
    }
    item("angaben") {
        val facts = listOfNotNull(
            item.episodeLabel, item.productionYear?.toString(), playback.duration.takeIf { it > 0 }?.let(Formats::shortDuration), item.officialRating, item.communityRating?.let { "★ %.1f".format(Locale.GERMANY, it) },
        ) + item.genres.orEmpty().take(4)
        Flow(7.dp) { facts.forEach { Sticker(it) } }
    }
    item("inhalt") { Words(item.overview?.takeIf { it.isNotEmpty() } ?: "Zu diesem Titel hat dein Server keine Beschreibung.", readable()) }
    fun names(type: String) = item.people.orEmpty().filter { it.type == type }.mapNotNull { it.name }.distinct().take(4).takeIf { it.isNotEmpty() }?.joinToString(", ")
    val lines = listOf(
        "Regie" to names("Director"), "Drehbuch" to names("Writer"), "Läuft als" to playback.formatLabels.joinToString(" · ").ifEmpty { null }, "Quelle" to playback.sourceTitle, "Version" to playback.versionTitle,
        "Größe" to playback.plan?.source?.let { VersionInfo(it).sizeInGigabytes }?.let { "%.1f GB".format(Locale.GERMANY, it) },
    )
    for ((name, value) in lines) if (value != null) item(name) {
        Column(readable()) {
            Words(name, size = 12.5.sp, weight = FontWeight.Black, opacity = 0.8f)
            Words(value, weight = FontWeight.SemiBold)
        }
    }
}

/** Macht Text für die Fernbedienung erreichbar. Sonst ließe sich eine lange Beschreibung nicht zu Ende lesen. */
@Composable
internal fun readable(): Modifier = if (LocalIsTv.current) Modifier.fillMaxWidth().then(Modifier.clickable(remember { MutableInteractionSource() }, null) {}) else Modifier.fillMaxWidth()

/** Wer mitspielt. Bei Anime die Figuren von AniList mit ihren Kräften, sonst die Rollen mit ihren Schauspielern. */
@Composable
private fun CharacterList(app: AppModel, client: JellyfinClient, item: JellyfinItem) {
    var figures by remember(item.id) { mutableStateOf<List<AnimeCharacter>>(emptyList()) }
    var people by remember(item.id) { mutableStateOf<List<JellyfinPerson>>(emptyList()) }
    var isLoading by remember(item.id) { mutableStateOf(true) }
    var opened by remember(item.id) { mutableStateOf<Int?>(null) }
    var last by remember(item.id) { mutableStateOf(0) }
    val center = app.characters
    LaunchedEffect(item.id, item.people != null) {
        // Eine Folge nennt oft nur ihre Gäste. Die Hauptrollen stehen bei der Serie.
        val whole = center.recognize(item.seriesId?.let { series -> attempt { client.item(series) } } ?: item, client)
        people = (whole.people.orEmpty() + item.people.orEmpty()).filter { it.isActor }.distinctBy { it.id to it.role }.take(40)
        if (app.isAnime(whole) || app.isAnime(item)) figures = try {
            center.load(whole)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            emptyList()
        }
        isLoading = false
        figures.filter { it.isMain }.take(8).forEach { center.translate(it.powers ?: it.about, isAutomatic = true) }
    }
    figures.firstOrNull { it.id == opened }?.let { character ->
        BackHandler { opened = null }
        val back = remember { FocusRequester() }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp, 8.dp, 18.dp, 30.dp), Arrangement.spacedBy(14.dp)) {
            ThemedButton("Alle Charaktere", { opened = null }, Modifier.focusRequester(back), symbol = Symbols.ChevronLeft)
            CharacterProfile(character)
        }
        if (LocalIsTv.current) LaunchedEffect(character.id) { runCatching { back.requestFocus() } }
        return
    }
    key(figures.isEmpty(), people.isEmpty()) {
        PanelList(last) { focused ->
            if (figures.isNotEmpty()) {
                itemsIndexed(figures, { _, character -> character.id }) { index, character ->
                    val kind = if (character.isMain) "Hauptfigur" else "Nebenfigur"
                    val text = character.powers ?: character.about
                    PanelRow(
                        character.name, if (character.powers == null) kind else "$kind · Kräfte", false, if (index == last) focused else Modifier, { RemoteImage(character.image, Modifier.size(58.dp, 82.dp).clip(rounded(7f))) },
                        {
                            last = index
                            opened = character.id
                        },
                    ) { text?.let { Words(center.text(it), size = 12.sp, opacity = 0.9f, lines = 3) } }
                }
                item("herkunft") { Hint("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.") }
            } else {
                itemsIndexed(people, { index, person -> "${person.id}-$index" }) { index, person ->
                    val role = person.role?.takeIf { it.isNotEmpty() }
                    PanelRow(role ?: person.name.orEmpty(), role?.let { "gespielt von ${person.name}" }, false, if (index == 0) focused else Modifier, { RemoteImage(client.imageUrl(person, 200), Modifier.size(54.dp).clip(Capsule)) }, {})
                }
                if (isLoading) item("lädt") { Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { BusyRing() } }
                else if (people.isEmpty()) item("leer") { Hint("Zu diesem Titel kennt dein Server keine Rollen.") }
            }
        }
    }
}

/** Andere Fassung desselben Titels. Der Player bleibt dabei an derselben Stelle. */
@Composable
private fun Sources(playback: PlaybackController) {
    val versions = playback.versions
    val current = versions.indexOfFirst { it.id == playback.plan?.source?.id }
    val start = remember(versions.size) { current }
    key(versions.isEmpty()) {
        PanelList(start, header = {
            item("hinweis") { Hint(if (versions.size < 2) "Dieser Titel hat auf deinem Server nur eine Quelle. Kleiner rechnen kann der Server ihn unter „Mehr“." else "Es geht an derselben Stelle weiter.") }
        }) { focused ->
            itemsIndexed(versions, { index, version -> "${version.id}-$index" }) { index, version ->
                val info = VersionInfo(version)
                PanelRow(info.title, listOfNotNull(info.codec, info.sizeInGigabytes?.let { "%.1f GB".format(Locale.GERMANY, it) }).joinToString(" · "), index == current, if (index == start.coerceAtLeast(0)) focused else Modifier, onClick = { playback.selectVersion(version.id) }) {
                    info.details.take(3).forEach { Words(it, size = 12.sp, opacity = 0.8f, lines = 2) }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        info.badges.take(4).forEach { Sticker(it) }
                        if (index == current) if (playback.hasPicture) Icon(Symbols.Check, 20.dp) else BusyRing(18.dp, color = LocalInk.current)
                    }
                }
            }
        }
    }
}
