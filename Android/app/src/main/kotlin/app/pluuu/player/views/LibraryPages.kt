package app.pluuu.player.views

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.ImageShape
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.JellyfinPerson
import app.pluuu.kit.LiveProgram
import app.pluuu.kit.TitlePager
import app.pluuu.kit.TitleQuery
import app.pluuu.kit.TitleSort
import app.pluuu.player.core.Category
import app.pluuu.player.core.Formats
import app.pluuu.player.core.HomeModel
import app.pluuu.player.core.attempt
import app.pluuu.player.core.title
import app.pluuu.player.core.withFreshStates
import app.pluuu.player.design.BusyMascot
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.ChoiceDialog
import app.pluuu.player.design.EmptyView
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.Mascot
import app.pluuu.player.design.MascotCorner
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
import app.pluuu.player.design.shape
import app.pluuu.player.design.themedFrame
import java.time.Instant
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val pageEnd = 36.dp

@Composable
fun Centered(content: @Composable () -> Unit) = Box(Modifier.fillMaxSize(), Alignment.Center) { content() }

// Startseite

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomePage(model: HomeModel, isWide: Boolean, onFigure: () -> Unit, onCategory: (Category) -> Unit) {
    val app = LocalApp.current
    val scope = rememberCoroutineScope()
    var isRefreshing by remember { mutableStateOf(false) }
    LaunchedEffect(app.libraryVersion) { model.load(app.libraryVersion) }
    val shelves = model.shelves
    if (shelves == null) return Centered { model.failure?.let { text -> FailureView(text) { scope.launch { model.load(app.libraryVersion, isForced = true) } } } ?: BusyMascot() }
    val list = @Composable {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = pageEnd), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            // Auf großen Bildschirmen sitzt die Figur oben in der Leiste.
            if (!isWide) item("figur") { MascotCorner(88.dp, onFigure, Modifier.padding(horizontal = metrics.edge)) }
            if (!isWide) item("kategorien") { CategoryTiles(onCategory) }
            items(shelves, { it.id }) { ShelfRow(it) }
            if (!model.isComplete) item("lädt") { Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { BusyRing() } }
            else if (shelves.isEmpty()) item("leer") { Box(Modifier.fillMaxWidth(), Alignment.Center) { EmptyView("Auf dem Server gibt es noch keine Filme oder Serien.") } }
        }
    }
    if (LocalIsTv.current) list() else PullToRefreshBox(isRefreshing, {
        scope.launch {
            isRefreshing = true
            model.load(app.libraryVersion, isForced = true)
            isRefreshing = false
        }
    }) { list() }
}

/** Die vier Kategorien als große Knöpfe auf der Startseite. */
@Composable
private fun CategoryTiles(onCategory: (Category) -> Unit) = Row(Modifier.padding(horizontal = metrics.edge, vertical = 4.dp), Arrangement.spacedBy(10.dp)) {
    val theme = LocalTheme.current
    Category.entries.forEachIndexed { index, category ->
        Pressable({ onCategory(category) }, Modifier.weight(1f).entering(index), label = category.title, shape = theme.spec.frame.shape(14f)) {
            Column(
                Modifier.fillMaxWidth().themedFrame().background(theme.colors.surface.color).padding(vertical = 13.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally,
            ) {
                Icon(category.symbol, 28.dp, theme.colors.accent.color)
                Words(category.title, size = 12.5.sp, weight = FontWeight.ExtraBold, color = theme.colors.surface.text, lines = 1)
            }
        }
    }
}

// Mediathek auf dem Handy

/** Umschalter zwischen den Kategorien. „Ordner" zeigt die Mediatheken so, wie sie auf dem Server angelegt sind. */
object LibraryHub {
    var selected by mutableStateOf<Category?>(Category.Movies)
}

@Composable
fun LibraryHub() = Column(Modifier.fillMaxSize()) {
    val state = rememberLazyListState()
    // Die gewählte Kategorie rückt ganz ins Bild.
    LaunchedEffect(LibraryHub.selected) { state.animateScrollToItem((Category.entries.indexOf(LibraryHub.selected).takeIf { it >= 0 } ?: Category.entries.size).let { if (it < 2) 0 else it - 1 }) }
    LazyRow(state = state, contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        items(Category.entries + null) { category ->
            ThemedButton(category?.title ?: "Ordner", { LibraryHub.selected = category }, isProminent = category == LibraryHub.selected, symbol = category?.symbol ?: Symbols.Folder)
        }
    }
    Box(Modifier.weight(1f)) { LibraryHub.selected?.let { CategoryPage(it) } ?: FoldersPage() }
}

// Kategorien

@Composable
fun CategoryPage(category: Category) {
    if (category == Category.Live) return LiveTvPage()
    val (app, client) = LocalApp.current to LocalClient.current
    val model = remember(category, client) { app.model(category, client) }
    LaunchedEffect(model, app.libraryVersion) { model.open(app.libraryVersion) }
    PosterGrid(model.items, model::loadMore) {
        item("filter", { GridItemSpan(maxLineSpan) }) { Bleeding { Filters(model.genres, model.genre, model.sort, model::show) } }
        if (model.genre == null) items(model.shelves.size, { "reihe-${model.shelves[it].id}" }, { GridItemSpan(maxLineSpan) }) { Bleeding { ShelfRow(model.shelves[it]) } }
        item("titel", { GridItemSpan(maxLineSpan) }) { SectionTitle(model.genre ?: "Alle ${category.title}") }
        titles(model.items)
        item("stand", { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(vertical = 20.dp), Alignment.Center) {
                val failure = model.failure
                if (failure != null) FailureView(failure, retry = model::loadMore) else if (!model.isFinished) BusyRing() else if (model.items.isEmpty()) EmptyView(
                    if (category == Category.Anime) "Die App erkennt Anime am Genre oder Schlagwort „Anime“ oder an einer Mediathek mit „Anime“ im Namen."
                    else "Hier gibt es auf dem Server noch nichts.",
                )
            }
        }
    }
}

/** Reicht über den Rand des Rasters hinaus, damit Reihen bis zur Kante laufen. */
@Composable
private fun Bleeding(content: @Composable () -> Unit) {
    val edge = metrics.edge
    Box(Modifier.layoutWider(edge)) { content() }
}

private fun Modifier.layoutWider(edge: Dp) = this.then(
    Modifier.layout { measurable, constraints ->
        val extra = edge.roundToPx() * 2
        val placeable = measurable.measure(constraints.copy(minWidth = constraints.maxWidth + extra, maxWidth = constraints.maxWidth + extra))
        layout(constraints.maxWidth, placeable.height) { placeable.place(-extra / 2, 0) }
    },
)

@Composable
private fun Filters(genres: List<String>, genre: String?, sort: TitleSort, onShow: (String?, TitleSort) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    LazyRow(Modifier.focusRestorer(), contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        item("sortieren") { ThemedButton(sort.title, { isOpen = true }, symbol = Symbols.Sort, label = "Sortieren nach ${sort.title}") }
        item("alle") { ThemedButton("Alle", { onShow(null, sort) }, isProminent = genre == null) }
        items(genres, { it }) { name -> ThemedButton(name, { onShow(name, sort) }, isProminent = genre == name) }
    }
    if (isOpen) ChoiceDialog("Sortieren nach", TitleSort.entries, sort, { it.title }, { isOpen = false }) {
        isOpen = false
        onShow(genre, it)
    }
}

@Composable
fun PosterGrid(items: List<*>, onNearEnd: () -> Unit, content: LazyGridScope.() -> Unit) {
    val state = rememberLazyGridState()
    val isNearEnd by remember { derivedStateOf { (state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) >= state.layoutInfo.totalItemsCount - 14 } }
    // Schon vor dem Ende nachladen, dann merkt man beim Scrollen nichts davon.
    LaunchedEffect(isNearEnd, items.size) { if (isNearEnd && items.isNotEmpty()) onNearEnd() }
    LazyVerticalGrid(
        posterColumns(), Modifier.fillMaxSize(), state, PaddingValues(metrics.edge, 4.dp, metrics.edge, pageEnd), horizontalArrangement = Arrangement.spacedBy(metrics.spacing),
        verticalArrangement = Arrangement.spacedBy(metrics.spacing), content = content,
    )
}

fun LazyGridScope.titles(items: List<JellyfinItem>) = itemsIndexed(items.distinctBy { it.id }, { _, item -> item.id }) { index, item -> ItemCard(item, order = index % 8) }

// Seiten, die nur aus einem Raster bestehen

@Composable
private fun GridPage(emptyMessage: String, next: suspend (Int) -> List<JellyfinItem>) {
    var items by remember { mutableStateOf<List<JellyfinItem>>(emptyList()) }
    var isFinished by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var request by remember { mutableIntStateOf(1) }
    var done by remember { mutableIntStateOf(0) }
    LaunchedEffect(request) {
        if (isFinished || done == request) return@LaunchedEffect
        try {
            // Ändert sich die Mediathek beim Blättern, kann ein Titel doppelt kommen.
            val fresh = next(items.size).filter { new -> items.none { it.id == new.id } }
            items = items + fresh
            isFinished = fresh.isEmpty()
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = Formats.errorText(error)
        }
        done = request
    }
    // Nach dem Anschauen stimmen die Häkchen wieder.
    val (app, client) = LocalApp.current to LocalClient.current
    var version by remember { mutableIntStateOf(app.libraryVersion) }
    LaunchedEffect(app.libraryVersion) {
        if (version == app.libraryVersion) return@LaunchedEffect
        version = app.libraryVersion
        val before = items
        val fresh = client.withFreshStates(before)
        if (items.take(before.size) == before) items = fresh + items.drop(before.size)
    }
    fun more() {
        if (done != request || isFinished) return
        failure = null
        request++
    }
    if (items.isEmpty()) return Centered { failure?.let { text -> FailureView(text, retry = ::more) } ?: if (isFinished) EmptyView(emptyMessage) else BusyMascot() }
    PosterGrid(items, ::more) {
        titles(items)
        if (!isFinished) item("stand", { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { failure?.let { text -> FailureView(text, retry = ::more) } ?: BusyRing() }
        }
    }
}

@Composable
fun FolderPage(folder: JellyfinItem) = LocalClient.current.let { client -> GridPage("Dieser Ordner ist leer.") { client.titles(folder, it).items } }

@Composable
fun GenrePage(genre: String) {
    val client = LocalClient.current
    val pager = remember(genre) { TitlePager(listOf(TitleQuery(listOf("Movie", "Series"), genre = genre, sort = TitleSort.Rating))) }
    GridPage("Zu diesem Genre gibt es auf dem Server nichts.") { pager.next(client::titles) }
}

@Composable
fun PersonPage(person: JellyfinPerson) = LocalClient.current.let { client ->
    GridPage("Auf dem Server gibt es nichts weiter mit ${person.name ?: "dieser Person"}.") { if (it > 0) emptyList() else client.titles(person) }
}

/** Die Mediatheken so, wie sie auf dem Server angelegt sind. */
@Composable
fun FoldersPage() {
    val (client, open) = LocalClient.current to LocalOpen.current
    var libraries by remember { mutableStateOf<List<JellyfinItem>?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) {
        failure = null
        try {
            libraries = client.libraries().filter { it.isVideoLibrary }
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = Formats.errorText(error)
        }
    }
    val shown = libraries ?: return Centered { failure?.let { text -> FailureView(text) { attempt++ } } ?: BusyMascot() }
    LazyVerticalGrid(
        GridCells.Adaptive(if (LocalIsTv.current) 200.dp else 160.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(metrics.edge, 6.dp, metrics.edge, pageEnd),
        horizontalArrangement = Arrangement.spacedBy(metrics.spacing), verticalArrangement = Arrangement.spacedBy(metrics.spacing),
    ) { itemsIndexed(shown, { _, item -> item.id }) { index, library -> LibraryCard(library, index) { open(Route.Folder(library)) } } }
}

@Composable
private fun LibraryCard(library: JellyfinItem, number: Int, onOpen: () -> Unit) {
    val client = LocalClient.current
    val theme = LocalTheme.current
    val url = client.imageUrl(library, ImageShape.Landscape, 700)
    var posters by remember { mutableStateOf<List<String>?>(null) }
    // Hat eine Mediathek kein eigenes Bild, zeigt ihre Kachel Plakate daraus.
    LaunchedEffect(library.id) { if (url == null) posters = attempt { client.titles(library, limit = 8).items.mapNotNull { client.imageUrl(it, ImageShape.Poster, 400) }.take(3) }.orEmpty() }
    Column(Modifier.entering(number), Arrangement.spacedBy(8.dp)) {
        Pressable(onOpen, label = library.title, shape = theme.spec.frame.shape(14f), focusScale = 1.08f) {
            Box(Modifier.fillMaxWidth().aspectRatio(16f / 9).themedFrame(), Alignment.Center) {
                if (url != null) RemoteImage(url, Modifier.fillMaxSize()) else {
                    Box(Modifier.fillMaxSize().background(listOf(theme.colors.highlight, theme.colors.accent, theme.colors.surface)[number % 3].color))
                    val shown = posters.orEmpty()
                    if (shown.isEmpty()) Mascot(70.dp, isAlive = false)
                    // Bis zu drei Plakate, aufgefächert wie Spielkarten.
                    shown.forEachIndexed { index, poster ->
                        val place = index - (shown.size - 1) / 2f
                        RemoteImage(
                            poster, Modifier.offset((place * 44).dp, (14 + 6 * abs(place)).dp).rotate(place * 11).size(62.dp, 93.dp).clip(rounded(7f)).border(2.dp, theme.outline, rounded(7f)),
                        )
                    }
                }
            }
        }
        Words(library.title, size = 14.sp, weight = FontWeight.ExtraBold, lines = 1)
    }
}

// Live-TV

/** Senderliste. Ein Druck schaltet ein, langes Drücken oder das Info-Zeichen zeigt, was danach kommt. */
@Composable
fun LiveTvPage() {
    val (app, client) = LocalApp.current to LocalClient.current
    val model = remember(client) { app.live(client) }
    val scope = rememberCoroutineScope()
    var now by remember { mutableStateOf(Instant.now()) }
    // Einmal pro Minute rücken die Balken der laufenden Sendungen weiter.
    LaunchedEffect(model) {
        while (true) {
            model.open()
            now = Instant.now()
            delay(60_000)
        }
    }
    val channels = model.channels ?: return Centered { model.failure?.let { text -> FailureView(text) { scope.launch { model.open() } } } ?: BusyMascot() }
    if (channels.isEmpty()) return Centered { MascotMessage("Keine Sender", "Auf deinem Server ist noch kein Live-TV eingerichtet. Das geht in Jellyfin im Dashboard unter „Live-TV“.") }
    LazyVerticalGrid(
        GridCells.Adaptive(300.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(metrics.edge, 6.dp, metrics.edge, pageEnd), horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) { itemsIndexed(channels.distinctBy { it.id }, { _, item -> item.id }) { index, channel -> ChannelRow(channel, now, index) } }
}

@Composable
private fun ChannelRow(channel: JellyfinItem, now: Instant, order: Int) {
    val (app, open) = LocalApp.current to LocalOpen.current
    val program = channel.currentProgram
    val progress = program?.progress(now)
    // Der Rand lässt Platz für den Rahmen, der am Fernseher die Auswahl zeigt.
    ThemedPanel(Modifier.fillMaxWidth().entering(order % 8), 12.dp) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Pressable({ app.play(channel) }, Modifier.weight(1f), { open(Route.Channel(channel)) }, "${channel.title} einschalten", rounded(10f), focusScale = 1.01f) {
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    ChannelLogo(channel, Modifier.size(76.dp, 56.dp))
                    Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                        Words(listOfNotNull(channel.channelNumber, channel.title).joinToString(" · "), size = 12.sp, weight = FontWeight.Bold, opacity = 0.75f, lines = 1)
                        Words(program?.title ?: "Keine Programmdaten", weight = FontWeight.ExtraBold, lines = 2)
                        if (progress != null) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            ProgressLine(progress.toFloat(), Modifier.weight(1f), 5.dp)
                            Words("bis ${Formats.clock(program.end)}", size = 11.sp, weight = FontWeight.SemiBold)
                        }
                    }
                }
            }
            Pressable({ open(Route.Channel(channel)) }, label = "Programm von ${channel.title}") { Icon(Symbols.Info, 24.dp, modifier = Modifier.padding(8.dp)) }
        }
    }
}

/** Senderlogos sind verschieden breit und oft durchsichtig. Ein heller Grund macht jedes davon sichtbar. */
@Composable
private fun ChannelLogo(channel: JellyfinItem, modifier: Modifier) = Box(modifier.background(Color(0xFFEDEDED), rounded(8f)).padding(6.dp), Alignment.Center) {
    val url = LocalClient.current.imageUrl(channel, ImageShape.Poster, 240)
    if (url == null) Words(channel.title.take(3).uppercase(), size = 16.sp, weight = FontWeight.Black, color = Color.Black, opacity = 0.7f) else RemoteImage(url, Modifier.fillMaxSize(), fits = true)
}

/** Programm eines Senders: jetzt und danach. */
@Composable
fun ChannelPage(channel: JellyfinItem) {
    val (app, client) = LocalApp.current to LocalClient.current
    var programs by remember { mutableStateOf<List<LiveProgram>?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(channel.id) {
        try {
            programs = client.programs(channel.id)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = Formats.errorText(error)
        }
    }
    LazyColumn(Modifier.fillMaxSize().widthIn(max = 900.dp), contentPadding = PaddingValues(metrics.edge, 6.dp, metrics.edge, pageEnd), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
                ChannelLogo(channel, Modifier.size(110.dp, 80.dp))
                ThemedButton("Einschalten", { app.play(channel) }, isProminent = true, symbol = Symbols.Play)
            }
        }
        items(programs.orEmpty()) { program ->
            val progress = program.progress(Instant.now()) ?: 0.0
            // Auswählbar, damit man mit der Fernbedienung durch das Programm scrollen kann.
            Pressable({ app.play(channel) }, shape = rounded(18f), focusScale = 1.01f) {
                ThemedPanel(Modifier.fillMaxWidth()) {
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        Words(Formats.clock(program.start), size = 16.sp, weight = FontWeight.Black)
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
        item {
            if (programs == null && failure == null) BusyRing()
            if (programs?.isEmpty() == true) ThemedPanel { Words("Für diesen Sender gibt es keine Programmdaten.") }
            failure?.let { ThemedPanel { Words(it) } }
        }
    }
}
