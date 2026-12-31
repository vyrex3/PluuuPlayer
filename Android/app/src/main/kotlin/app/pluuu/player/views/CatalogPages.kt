package app.pluuu.player.views

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.CatalogClient
import app.pluuu.kit.CatalogEpisode
import app.pluuu.kit.CatalogException
import app.pluuu.kit.CatalogItem
import app.pluuu.kit.CatalogPerson
import app.pluuu.kit.CatalogPlace
import app.pluuu.player.core.CatalogSearch
import app.pluuu.player.core.Formats
import app.pluuu.player.design.BusyMascot
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.EmptyView
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Field
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.Lettering
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalRow
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.MessageRow
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.Section
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.entering
import app.pluuu.player.design.rounded
import app.pluuu.player.design.shape
import app.pluuu.player.design.themedFrame
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale

private val CatalogItem.stars: String? get() = rating?.let { "★ %.1f".format(Locale.GERMANY, it) }
private val CatalogItem.kindTitle: String get() = if (isMovie) "Film" else if (isAnime) "Anime" else "Serie"

/** Nur, was wirklich bekannt ist. Steht der Titel noch nicht in Jellyfin, ist über seine Quelle nichts bekannt. */
private val CatalogItem.stateTitle: String get() = if (library == "checked") "In deiner Bibliothek" else "Quelle noch ungeprüft"

/** Überschrift und darunter eine Reihe aus dem Katalog. */
@Composable
fun CatalogRowView(title: String, items: List<CatalogItem>, place: CatalogPlace? = null, onAll: (() -> Unit)? = null) {
    val metrics = metrics
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.padding(horizontal = metrics.edge), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Box(Modifier.weight(1f, fill = false)) { SectionTitle(title) }
            if (onAll != null) Pressable(onAll, label = "Alle anzeigen: $title", shape = Capsule) {
                Row(Modifier.padding(8.dp, 6.dp), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
                    Words("Alle", size = 14.sp, weight = FontWeight.ExtraBold, lines = 1)
                    Icon(Symbols.ChevronRight, 18.dp)
                }
            }
        }
        LazyRow(Modifier.focusRestorer(), contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(metrics.spacing)) {
            itemsIndexed(items.distinctBy { it.key }, { _, item -> item.key }) { index, item -> CompositionLocalProvider(LocalRow provides title) { CatalogCard(item, Modifier.width(metrics.posterWidth), index, place) } }
        }
    }
}

/** Plakat eines Titels aus dem Katalog. */
@Composable
private fun CatalogCard(item: CatalogItem, modifier: Modifier = Modifier, order: Int = 0, place: CatalogPlace? = null) {
    val (app, open, theme) = Triple(LocalApp.current, LocalOpen.current, LocalTheme.current)
    val show = { open(Route.Catalog(item, place)) }
    Column(modifier.entering(order), Arrangement.spacedBy(8.dp)) {
        Pressable(show, label = listOfNotNull(item.title, item.year?.toString(), "entdecken").joinToString(", "), shape = theme.spec.frame.shape(14f), focusScale = 1.08f, place = item.key) {
            Box(Modifier.fillMaxWidth().aspectRatio(2f / 3).themedFrame()) {
                RemoteImage(app.discover.picture(item.poster), Modifier.fillMaxSize())
                if (item.library == "checked") Box(Modifier.padding(6.dp).background(Color.Black.copy(alpha = 0.78f), rounded(7f)).padding(6.dp, 2.dp)) {
                    Words("In deiner Bibliothek", size = 10.sp, weight = FontWeight.Bold, color = Color.White, lines = 2)
                }
            }
        }
        // Auch der Titel reagiert auf Tippen, die Fernbedienung wählt aber nur das Bild aus.
        Column(Modifier.pointerInput(item.key) { detectTapGestures { show() } }) {
            Words(item.title, size = 13.sp, weight = FontWeight.ExtraBold, lines = 1)
            Words(listOfNotNull(item.stars, item.year?.toString(), item.kindTitle).joinToString(" · "), size = 11.sp, weight = FontWeight.SemiBold, opacity = 0.75f, lines = 1)
        }
    }
}

/** Eine ganze Reihe oder alle Treffer einer Suche als Raster. */
@Composable
fun CatalogListPage(route: Route.CatalogList) {
    val app = LocalApp.current
    var items by remember { mutableStateOf<List<CatalogItem>>(emptyList()) }
    var isFinished by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var wanted by remember { mutableIntStateOf(1) }
    var loaded by remember { mutableIntStateOf(0) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(wanted, retry, app.catalog.isOn) {
        if (isFinished || wanted <= loaded) return@LaunchedEffect
        failure = if (app.catalog.isOn) null else "Die erweiterte Suche ist ausgeschaltet."
        if (failure != null) return@LaunchedEffect
        try {
            val page = if (route.row != null) app.catalog.row(route.row, wanted) else app.catalog.search(route.term, wanted)
            items = (items + page.items).distinctBy { it.key }
            isFinished = !page.hasMore
            loaded = wanted
        } catch (error: CatalogException) {
            failure = error.message
        }
    }
    val problem = failure
    if (items.isEmpty()) Centered { if (problem != null) FailureView(problem) { retry++ } else if (!isFinished) BusyMascot() else EmptyView("Hier gibt es gerade nichts.") }
    else PosterGrid(items, { if (!isFinished && loaded == wanted) wanted++ }) {
        itemsIndexed(items, { _, item -> item.key }) { index, item -> CatalogCard(item, order = index % 8) }
        if (!isFinished) item("mehr", { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(16.dp), Alignment.Center) { if (problem != null) FailureView(problem) { retry++ } else BusyRing() }
        }
    }
}

/**
 * Ein Titel aus dem Katalog mit allem, was darüber bekannt ist. „Abspielen“ sucht erst dann eine Quelle.
 * @param place Folge, nach der gesucht wurde.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun CatalogDetailPage(item: CatalogItem, place: CatalogPlace?) {
    val (app, context) = LocalApp.current to LocalContext.current
    var details by remember { mutableStateOf<CatalogItem?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    var season by remember { mutableStateOf<Int?>(null) }
    val episodes = remember { mutableStateMapOf<Int, List<CatalogEpisode>>() }
    val missed = remember { mutableStateMapOf<Int, String>() }
    LaunchedEffect(app.libraryVersion, retry, app.catalog.isOn) {
        if (!app.catalog.isOn) return@LaunchedEffect
        failure = null
        try {
            val found = app.catalog.details(item)
            details = found
            if (season == null) season = (found.seasons.firstOrNull { it.number == place?.season } ?: found.seasons.firstOrNull { it.number > 0 } ?: found.seasons.firstOrNull())?.number
        } catch (error: CatalogException) {
            failure = error.message
        }
    }
    LaunchedEffect(season, retry, app.catalog.isOn) {
        val number = season ?: return@LaunchedEffect
        if (number in episodes || !app.catalog.isOn) return@LaunchedEffect
        missed.remove(number)
        try {
            episodes[number] = app.catalog.episodes(item, number)
        } catch (error: CatalogException) {
            missed[number] = error.message.orEmpty()
        }
    }
    val shown = details ?: item
    val edge = Modifier.padding(horizontal = metrics.edge)
    // Zu welcher Folge der Knopf oben führt, wenn jemand gleich nach ihr gesucht hat.
    // Er steht sofort da, sonst landet die Auswahl am Fernseher auf der ersten Staffel. Kennt der Katalog die Folge nicht, verschwindet er.
    val wanted = place?.let { spot -> episodes[spot.season].let { list -> if (list == null) CatalogEpisode(spot.season, spot.episode) else list.firstOrNull { it.episode == spot.episode } } }
    val words = LocalTheme.current.spec.words
    val content = @Composable {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            item("kopf") { PageHeader(app.discover.picture(shown.backdrop ?: shown.poster), shown.title) { shown.originalTitle?.takeIf { it != shown.title }?.let { Lettering(it, 16.sp, lines = 1) } } }
            item("angaben") {
                val facts = (listOfNotNull(shown.kindTitle, shown.year?.toString(), shown.runtime?.let { Formats.shortDuration(it * 60.0) }, shown.age?.let { "FSK $it" }, shown.stars, shown.stateTitle) + shown.genres.take(4)).distinct()
                Flow(8.dp, edge) { facts.forEachIndexed { index, text -> Sticker(text, Modifier.entering(index)) } }
            }
            item("knöpfe") {
                Flow(12.dp, edge.entering(3)) {
                    if (shown.isMovie) ThemedButton("Abspielen", { app.catalog.play(shown) }, isProminent = true, symbol = Symbols.Play)
                    else if (wanted != null) ThemedButton("S${wanted.season} E${wanted.episode} abspielen", { app.catalog.play(shown, wanted.season, wanted.episode) }, isProminent = true, symbol = Symbols.Play)
                    shown.trailer?.takeIf { it.startsWith("https://") }?.let { address ->
                        ThemedButton("Trailer", {
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address))) }.onFailure { app.say("Auf diesem Gerät gibt es nichts, das den Trailer öffnen kann.") }
                        }, symbol = Symbols.Trailer)
                    }
                }
            }
            if (!shown.overview.isNullOrEmpty()) item("inhalt") { ThemedPanel(edge.widthIn(max = 860.dp).entering(5)) { Words(shown.overview!!) } }
            failure?.let { text -> item("fehler") { Box(Modifier.fillMaxWidth(), Alignment.Center) { FailureView(text) { retry++ } } } }
            if (details == null && failure == null) item("lädt") { Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { BusyRing() } }
            val number = season
            if (number != null) {
                val list = episodes[number]
                item("staffel") { SectionTitle((if (number == 0) "Extras" else "Staffel $number") + if (list == null) "" else " · ${list.size} ${if (list.size == 1) "Folge" else "Folgen"}", edge) }
                if (shown.seasons.size > 1) item("staffeln") {
                    LazyRow(contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(shown.seasons, { it.number }) { other -> ThemedButton(other.title, { season = other.number }, isProminent = other.number == number) }
                    }
                }
                if (list != null) items(list.distinctBy { it.episode }, { "folge-$number-${it.episode}" }) { episode ->
                    CatalogEpisodeRow(episode, episode.season == place?.season && episode.episode == place.episode) { app.catalog.play(shown, episode.season, episode.episode) }
                } else item("folgen") { Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { missed[number]?.let { text -> FailureView(text) { retry++ } } ?: BusyRing() } }
            }
            if (shown.cast.isNotEmpty()) item("schauspieler") { CatalogCast(shown.cast) }
            if (shown.similar.isNotEmpty()) item("ähnlich") { CatalogRowView(words.similar, shown.similar) }
        }
    }
    if (LocalIsTv.current) CompositionLocalProvider(LocalBringIntoViewSpec provides OnlyWhenHidden) { content() } else content()
}

private val longDate = DateTimeFormatter.ofPattern("d. MMMM yyyy", Locale.GERMAN)

private fun day(text: String?): LocalDate? = try {
    text?.take(10)?.let(LocalDate::parse)
} catch (_: DateTimeParseException) {
    null
}

@Composable
private fun CatalogEpisodeRow(episode: CatalogEpisode, isWanted: Boolean, onPlay: () -> Unit) {
    val app = LocalApp.current
    val isUpcoming = episode.isUpcoming(LocalDate.now().toString())
    val title = "${episode.episode}. ${episode.title ?: "Folge ${episode.episode}"}"
    val date = day(episode.date)?.format(longDate)?.let { if (isUpcoming) "Ab $it" else it }
    val details = listOfNotNull(date, episode.rating?.let { "★ %.1f".format(Locale.GERMANY, it) }, if (isWanted) "Gesucht" else null).joinToString(" · ")
    Pressable(
        onPlay, Modifier.padding(horizontal = metrics.edge).widthIn(max = 980.dp).graphicsLayer { alpha = if (isUpcoming) 0.6f else 1f }, label = "$title abspielen", shape = rounded(16f), isEnabled = !isUpcoming, focusScale = 1.02f,
    ) {
        Row(Modifier.fillMaxWidth().padding(4.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            RemoteImage(app.discover.picture(episode.picture), Modifier.width(if (LocalIsTv.current) 170.dp else 128.dp).aspectRatio(16f / 9).themedFrame(12f))
            Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                Words(title, weight = FontWeight.ExtraBold, lines = 2)
                if (details.isNotEmpty()) Words(details, size = 12.sp, weight = FontWeight.SemiBold, opacity = 0.75f)
                episode.overview?.takeIf { it.isNotEmpty() }?.let { Words(it, size = 13.sp, opacity = 0.8f, lines = 2) }
            }
        }
    }
}

/** Anders als in der Bibliothek führen die Schauspieler hier nirgends hin. */
@Composable
private fun CatalogCast(people: List<CatalogPerson>) {
    val (app, theme, metrics) = Triple(LocalApp.current, LocalTheme.current, metrics)
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        SectionTitle(theme.spec.words.cast, Modifier.padding(horizontal = metrics.edge))
        LazyRow(contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(metrics.spacing)) {
            itemsIndexed(people, { index, _ -> index }) { _, person ->
                Column(Modifier.width(metrics.personWidth), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                    RemoteImage(app.discover.picture(person.picture), Modifier.size(metrics.personWidth).border(theme.outlineWidth.dp, theme.outline, Capsule).clipCircle())
                    Words(person.name.orEmpty(), size = 12.5.sp, weight = FontWeight.ExtraBold, lines = 1)
                    person.role?.takeIf { it.isNotEmpty() }?.let { Words(it, size = 11.sp, weight = FontWeight.SemiBold, opacity = 0.75f, lines = 1) }
                }
            }
        }
    }
}

/** Zeigt, was der Server gerade tut, bis der Film von selbst startet. */
@Composable
fun CatalogSearchDialog(search: CatalogSearch, onClose: () -> Unit) = Sheet(onClose) {
    val app = LocalApp.current
    val target = search.target
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Words(if (target.episode == null) search.item.title else "${search.item.title} · S${target.season} E${target.episode}", size = 20.sp, weight = FontWeight.Black, lines = 2)
        val failure = search.failure
        if (failure != null) {
            Words(failure)
            Flow(12.dp) {
                ThemedButton("Schließen", onClose, isProminent = true)
                ThemedButton("Noch einmal versuchen", { app.catalog.play(search.item, target.season, target.episode) })
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                BusyRing(30.dp)
                Words(search.text, weight = FontWeight.Bold)
            }
            Words("Das kann ein paar Minuten dauern. Der Film startet von selbst.", size = 13.5.sp, weight = FontWeight.SemiBold, opacity = 0.75f)
            ThemedButton("Abbrechen", onClose)
        }
    }
}

/** Adresse der Servererweiterung. Meistens findet die App sie von selbst. */
@Composable
internal fun CatalogConnectPage() {
    val app = LocalApp.current
    val address = rememberTextFieldState(app.catalog.address.orEmpty())
    var problem by remember { mutableStateOf<String?>(null) }
    fun apply() {
        val client = app.client ?: return
        val text = address.text.toString()
        problem = if (CatalogClient.locate(client.baseUrl, text) == null) "Diese Adresse gehört nicht zu deinem Jellyfin-Server, oder sie ist nicht verschlüsselt." else null
        if (problem != null) return
        app.catalog.changeAddress(text)
        app.catalog.load(isForced = true)
    }
    FormPage {
        Section(
            "Pluuu Entdecken",
            "Die Erweiterung läuft auf demselben Rechner wie Jellyfin. Die App meldet sich dort mit deinem Jellyfin-Konto an, deshalb nimmt sie keine anderen Rechner an.",
        ) {
            if (app.catalog.isReachable == true) MessageRow(Symbols.CheckCircle, "Verbunden") else MessageRow(if (app.catalog.failure == null) Symbols.Info else Symbols.Warning, app.catalog.failure ?: "Wird geprüft …")
            Box(Modifier.padding(12.dp, 8.dp)) { Field(address, "Leer: neben Jellyfin, Anschluss 8790", Modifier.fillMaxWidth(), onAction = ::apply) }
            problem?.let { MessageRow(Symbols.Warning, it) }
            Box(Modifier.padding(12.dp, 8.dp)) { ThemedButton("Übernehmen und prüfen", ::apply, isProminent = true) }
        }
    }
}
