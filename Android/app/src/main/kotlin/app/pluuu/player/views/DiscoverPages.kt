package app.pluuu.player.views

import android.content.Intent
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
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import app.pluuu.kit.DiscoverDetails
import app.pluuu.kit.DiscoverItem
import app.pluuu.kit.DiscoverKind
import app.pluuu.kit.DiscoverPage
import app.pluuu.kit.DiscoverRow
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.TrackerCatalog
import app.pluuu.kit.TrackerException
import app.pluuu.kit.TrackerService
import app.pluuu.kit.WishItem
import app.pluuu.player.core.DiscoverFilter
import app.pluuu.player.core.DiscoverModel
import app.pluuu.player.core.Formats
import app.pluuu.player.design.BusyMascot
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.EmptyView
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Field
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Icon
import app.pluuu.player.design.Label
import app.pluuu.player.design.Lettering
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalRow
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import app.pluuu.player.design.entering
import app.pluuu.player.design.rounded
import app.pluuu.player.design.shape
import app.pluuu.player.design.textStyle
import app.pluuu.player.design.themedFrame
import java.io.IOException
import java.util.Locale
import kotlinx.coroutines.launch

/** Kataloge der Tracker: Merkliste, Empfehlungen und was gerade angesagt ist. Oben wechselt man zwischen den Diensten. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DiscoverScreen() {
    val (app, client, open) = Triple(LocalApp.current, LocalClient.current, LocalOpen.current)
    val center = app.discover
    val choice = center.chosen
    val model = center.model(if (choice.service in center.services) choice.service else center.services.first())
    LaunchedEffect(client) { center.prepare(client) }
    DisposableEffect(model) {
        model.isShown = true
        model.open()
        onDispose { model.isShown = false }
    }
    fun isWanted(item: DiscoverItem) = (choice.filter == DiscoverFilter.All || item.isMovie == (choice.filter == DiscoverFilter.Movies)) && (!choice.onlyServer || center.onServer(item) != null)
    val rows = model.rows.mapNotNull { row ->
        val isHidden = row.isMovies != null && choice.filter != DiscoverFilter.All && row.isMovies != (choice.filter == DiscoverFilter.Movies)
        val page = if (isHidden) null else model.page(row)
        page?.items?.filter(::isWanted)?.takeIf { it.isNotEmpty() }?.let { Triple(row, page, it) }
    }
    val list = @Composable {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 4.dp, bottom = 36.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item("dienste") { Choices { for (service in center.services) item(service) { ThemedButton(service.name, { center.chosen = choice.copy(service = service) }, isProminent = service == model.service) }
                item("wünsche") { ThemedButton("Wünsche", { open(Route.Wishes) }, symbol = Symbols.Plus) }
                if (app.trackers.isConnected(TrackerService.Trakt)) item("bibliothek") { ThemedButton("Trakt-Bibliothek", { open(Route.TraktLibrary) }, symbol = Symbols.BookmarkLine) }
            } }
            if (!TrackerCatalog.searchNeedsLogin(model.service) || model.isConnected) item("suche") { SearchField(model.service) }
            item("filter") {
                Choices {
                    items(DiscoverFilter.entries) { filter -> ThemedButton(filter.title, { center.chosen = choice.copy(filter = filter) }, isProminent = filter == choice.filter) }
                    item { ThemedButton("Auf meinem Server", { center.chosen = choice.copy(onlyServer = !choice.onlyServer) }, isProminent = choice.onlyServer, symbol = Symbols.Server) }
                    item { ThemedButton("Überrasch mich!", { model.surprise(::isWanted)?.let { open(Route.DiscoverDetail(it)) } }, symbol = Symbols.Dice) }
                    item { ThemedButton(null, { model.open(isForced = true) }, symbol = Symbols.Retry, label = "Neu laden") }
                }
            }
            if (!model.isConnected) item("anmelden") {
                ThemedPanel(Modifier.padding(horizontal = metrics.edge).widthIn(max = 720.dp)) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Words("Melde dich bei ${model.service} an, dann siehst du hier auch deine Merkliste und persönliche Vorschläge.", weight = FontWeight.SemiBold)
                        ThemedButton("Bei ${model.service} anmelden", { open(Route.Settings(SettingsPage.Tracker(model.service))) }, isProminent = true, symbol = Symbols.PersonCheck)
                    }
                }
            }
            items(rows, { (row) -> "${model.service}-${row.id}" }) { (row, page, items) -> DiscoverRowView(model.service, row, page, items) }
            if (rows.isEmpty()) item("leer") {
                Box(Modifier.fillMaxWidth().padding(vertical = 24.dp), Alignment.Center) {
                    val failure = model.failure
                    if (model.isLoading) BusyMascot()
                    else if (failure != null) FailureView(failure) { model.open(isForced = true) }
                    else EmptyView(if (choice.onlyServer) "Von diesen Titeln liegt gerade keiner auf deinem Server." else "${model.service} hat gerade nichts für diese Auswahl.")
                }
            } else if (model.isLoading) item("lädt") { Box(Modifier.fillMaxWidth(), Alignment.Center) { BusyRing() } }
            item("hinweis") { Credit(model.service) }
        }
    }
    if (LocalIsTv.current) list() else PullToRefreshBox(model.isLoading && rows.isNotEmpty(), { model.open(isForced = true) }) { list() }
}

/** Alles, was man bei Trakt gesammelt, gesehen, bewertet und in Listen geordnet hat. */
@Composable
fun TraktLibraryPage() {
    val (app, client) = LocalApp.current to LocalClient.current
    val library = app.discover.library
    val scope = rememberCoroutineScope()
    var filter by remember { mutableStateOf(DiscoverFilter.All) }
    LaunchedEffect(client) { app.discover.prepare(client) }
    LaunchedEffect(Unit) { library.load() }
    val rows = library.rows.mapNotNull { (row, page) ->
        val items = page.items.filter { filter == DiscoverFilter.All || it.isMovie == (filter == DiscoverFilter.Movies) }
        if (items.isEmpty()) null else Triple(row, page.copy(items = items, total = items.size), items)
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 4.dp, bottom = 36.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        item("filter") {
            Choices {
                items(DiscoverFilter.entries) { choice -> ThemedButton(choice.title, { filter = choice }, isProminent = choice == filter) }
                item { ThemedButton(null, { scope.launch { library.load(isForced = true) } }, symbol = Symbols.Retry, label = "Neu laden") }
            }
        }
        items(rows, { (row) -> row.id }) { (row, page, items) -> DiscoverRowView(TrackerService.Trakt, row, page, items) }
        item("stand") {
            Box(Modifier.fillMaxWidth().padding(vertical = 20.dp), Alignment.Center) {
                val failure = library.failure
                if (library.isLoading) if (rows.isEmpty()) BusyMascot() else BusyRing()
                else if (failure != null) FailureView(failure) { scope.launch { library.load(isForced = true) } }
                else if (rows.isEmpty()) EmptyView("In deiner Trakt-Bibliothek ist noch nichts.")
            }
        }
        item("hinweis") { Credit(TrackerService.Trakt) }
    }
}

/** Knöpfe nebeneinander, die sich auf schmalen Bildschirmen zur Seite schieben lassen. */
@Composable
private fun Choices(content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) =
    LazyRow(contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), content = content)

@Composable
private fun SearchField(service: TrackerService) {
    val (open, focus) = LocalOpen.current to LocalFocusManager.current
    val input = rememberTextFieldState()
    Field(
        input, "$service durchsuchen", Modifier.padding(horizontal = metrics.edge).fillMaxWidth().widthIn(max = 720.dp), KeyboardOptions(imeAction = ImeAction.Search),
        {
            val term = input.text.trim().toString()
            if (term.isNotEmpty()) {
                focus.clearFocus()
                open(Route.DiscoverList(service, null, term))
            }
        },
        symbol = Symbols.Search, hasClear = true,
    )
}

// Texte

/** Jeder Dienst schreibt vor, wie die App ihn nennen muss. */
private fun credit(service: TrackerService) = when (service) {
    TrackerService.Trakt -> "Listen und Bilder von Trakt. Pluuu Player nutzt Trakt, wird von Trakt aber weder unterstützt noch geprüft."
    TrackerService.WeTrakr -> "Listen von WeTrakr, Bilder von TMDB. Pluuu Player nutzt TMDB, wird von TMDB aber weder unterstützt noch geprüft."
    else -> "Listen und Bilder von $service."
}

@Composable
private fun Credit(service: TrackerService) = Words(credit(service), Modifier.padding(horizontal = metrics.edge), 12.sp, FontWeight.SemiBold, opacity = 0.7f)

private fun symbol(row: DiscoverRow) = when (row.id.substringBefore('-')) {
    DiscoverRow.WATCHLIST, "sammlung", "eigene" -> Symbols.Bookmark
    "gesehen" -> Symbols.CheckCircle
    DiscoverRow.UPCOMING, "naechste", "erwartet", "vorgemerkt" -> Symbols.Calendar
    "empfohlen", "passend" -> Symbols.ThumbUp
    "angesagt", "heute" -> Symbols.Trending
    "kino", "heimkino" -> Symbols.Film
    else -> Symbols.Star
}

private fun rating(item: DiscoverItem) = item.rating?.let { "★ %.1f".format(Locale.GERMANY, it) }
private fun length(item: DiscoverItem) = item.episodes?.let { if (it == 1) "1 Folge" else "$it Folgen" }
private fun duration(item: DiscoverItem) = item.minutes?.let { Formats.shortDuration(it * 60.0) }
private fun whenText(item: DiscoverItem) = item.date?.let { listOfNotNull(Formats.upcoming(it), item.episode).joinToString(" · ") }

// Reihen und Kacheln

/** Überschrift mit Anzahl, darunter die Plakate. */
@Composable
private fun DiscoverRowView(service: TrackerService, row: DiscoverRow, page: DiscoverPage, items: List<DiscoverItem>) {
    val (metrics, isTv, open) = Triple(metrics, LocalIsTv.current, LocalOpen.current)
    val theme = LocalTheme.current
    val showAll = { open(Route.DiscoverList(service, row)) }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.padding(horizontal = metrics.edge).entering(x = (-40).dp, y = 0.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Icon(symbol(row), 22.dp, theme.colors.accent.color)
            Box(Modifier.weight(1f, fill = false)) { SectionTitle(row.title) }
            val count = page.total?.takeIf { it > 0 }?.let { "%,d".format(Locale.GERMANY, it) }
            if (page.hasMore && !isTv) Pressable(showAll, label = "Alle anzeigen: ${row.title}", shape = Capsule) {
                Row(Modifier.padding(8.dp, 6.dp), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
                    Words(count ?: "Alle", size = 14.sp, weight = FontWeight.ExtraBold, lines = 1)
                    Icon(Symbols.ChevronRight, 18.dp)
                }
            } else if (count != null) Words(count, size = 14.sp, weight = FontWeight.Bold, opacity = 0.75f, lines = 1)
        }
        LazyRow(Modifier.focusRestorer(), contentPadding = PaddingValues(horizontal = metrics.edge, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(metrics.spacing)) {
            itemsIndexed(items, { _, item -> item.key }) { index, item ->
                CompositionLocalProvider(LocalRow provides row.id) { DiscoverCard(item, Modifier.width(metrics.posterWidth), index) }
            }
            // Mit der Fernbedienung ist das Ende der Reihe leichter zu erreichen als ein kleiner Knopf darüber.
            if (page.hasMore && isTv) item("alle") {
                Pressable(showAll, Modifier.width(metrics.posterWidth), label = "Alle anzeigen: ${row.title}", shape = theme.spec.frame.shape(14f), focusScale = 1.08f) {
                    Column(Modifier.fillMaxWidth().aspectRatio(2f / 3).themedFrame().background(theme.colors.surface.color), Arrangement.spacedBy(6.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                        Icon(Symbols.ChevronRight, 36.dp, theme.colors.accent.color)
                        Words("Alle anzeigen", size = 13.sp, weight = FontWeight.ExtraBold, color = theme.colors.surface.text, lines = 1)
                    }
                }
            }
        }
    }
}

/** Plakat aus dem Katalog eines Dienstes. Ein Zeichen zeigt, was auf dem eigenen Server liegt. */
@Composable
private fun DiscoverCard(item: DiscoverItem, modifier: Modifier = Modifier, order: Int = 0) {
    val (app, open, theme) = Triple(LocalApp.current, LocalOpen.current, LocalTheme.current)
    val isOnServer = app.discover.onServer(item) != null
    Column(modifier.entering(order), Arrangement.spacedBy(8.dp)) {
        Pressable(
            { open(Route.DiscoverDetail(item)) }, label = listOfNotNull(item.title, item.year?.toString(), if (isOnServer) "auf deinem Server" else null).joinToString(", "),
            shape = theme.spec.frame.shape(14f), focusScale = 1.08f, place = item.key,
        ) {
            Box(Modifier.fillMaxWidth().aspectRatio(2f / 3).themedFrame()) {
                RemoteImage(app.discover.picture(item.poster), Modifier.fillMaxSize())
                Column(Modifier.padding(6.dp), Arrangement.spacedBy(4.dp)) { listOfNotNull(whenText(item) ?: item.note, length(item)).forEach { Badge(it) } }
                if (isOnServer) Box(
                    Modifier.align(Alignment.BottomEnd).padding(7.dp).size(25.dp).background(theme.colors.accent.color, Capsule).border(2.dp, theme.outline, Capsule), Alignment.Center,
                ) { Icon(Symbols.Play, 14.dp, theme.colors.accent.text) }
            }
        }
        // Auch der Titel reagiert auf Tippen, die Fernbedienung wählt aber nur das Bild aus.
        Column(Modifier.pointerInput(item) { detectTapGestures { open(Route.DiscoverDetail(item)) } }) {
            Words(item.title, size = 13.sp, weight = FontWeight.ExtraBold, lines = 1)
            val facts = listOfNotNull(rating(item), item.year?.toString(), if (LocalIsTv.current) null else item.minutes?.let { "$it Min." }).joinToString(" · ")
            if (facts.isNotEmpty()) Words(facts, size = 11.sp, weight = FontWeight.SemiBold, opacity = 0.75f, lines = 1)
        }
    }
}

@Composable
private fun Badge(text: String) = Box(Modifier.background(Color.Black.copy(alpha = 0.74f), rounded(7f)).padding(6.dp, 2.dp)) {
    BasicText(
        text, style = textStyle(10.5.sp, FontWeight.Bold, Color.White), maxLines = 1, overflow = TextOverflow.Ellipsis, autoSize = TextAutoSize.StepBased(minFontSize = 7.5.sp, maxFontSize = 10.5.sp, stepSize = 0.5.sp),
    )
}

// Alle Titel einer Reihe oder die Treffer einer Suche

@Composable
fun DiscoverListPage(route: Route.DiscoverList) {
    val (app, client) = LocalApp.current to LocalClient.current
    val model = remember { app.discover.model(route.service) }
    var items by remember { mutableStateOf<List<DiscoverItem>>(emptyList()) }
    var isFinished by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var wanted by remember { mutableIntStateOf(1) }
    var loaded by remember { mutableIntStateOf(0) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(client) { app.discover.prepare(client) }
    LaunchedEffect(wanted, retry) {
        if (isFinished || wanted <= loaded) return@LaunchedEffect
        failure = null
        failure = caught {
            val page = route.row?.let { model.load(it, wanted) } ?: model.search(route.term, wanted)
            items = (items + page.items).distinctBy { it.key }
            isFinished = !page.hasMore
            loaded = wanted
        }
    }
    val problem = failure
    if (items.isEmpty()) Centered {
        if (problem != null) FailureView(problem) { retry++ }
        else if (!isFinished) BusyMascot()
        else EmptyView(if (route.row != null) "Hier gibt es gerade nichts." else "${route.service} kennt nichts zu „${route.term}“.")
    } else PosterGrid(items, { if (!isFinished && loaded == wanted) wanted++ }) {
        itemsIndexed(items, { _, item -> item.key }) { index, item -> DiscoverCard(item, order = index % 8) }
        if (!isFinished) item("mehr", { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(16.dp), Alignment.Center) { if (problem != null) FailureView(problem) { retry++ } else BusyRing() }
        }
    }
}

/** Führt etwas beim Dienst aus und gibt zurück, was schiefging. */
private suspend fun caught(action: suspend () -> Unit): String? = try {
    action()
    null
} catch (error: TrackerException) {
    Formats.trackerError(error)
} catch (error: IOException) {
    Formats.trackerError(error)
}

// Ein Titel

/** Alles zu einem Titel aus dem Katalog: Beschreibung, Trailer, Merkliste, Bewertung und der Weg zum eigenen Server. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun DiscoverDetailPage(item: DiscoverItem) {
    val (app, client, metrics) = Triple(LocalApp.current, LocalClient.current, metrics)
    val model = remember { app.discover.model(item.service) }
    var details by remember { mutableStateOf<DiscoverDetails?>(null) }
    var found by remember { mutableStateOf<JellyfinItem?>(null) }
    var isSearching by remember { mutableStateOf(true) }
    LaunchedEffect(item) {
        launch { details = model.details(item) }
        found = app.discover.findOnServer(item, client)
        isSearching = false
    }
    val shown = details?.item ?: item
    val edge = Modifier.padding(horizontal = metrics.edge)
    val content = @Composable {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            item("kopf") { PageHeader(app.discover.picture(shown.backdrop ?: shown.poster), shown.title) { shown.otherTitle?.let { Lettering(it, 16.sp, lines = 1) } } }
            item("angaben") {
                val kind = when (shown.kind) {
                    DiscoverKind.Movie -> "Film"
                    DiscoverKind.Show -> "Serie"
                    DiscoverKind.Anime -> "Anime"
                }
                val facts = listOfNotNull(kind, shown.year?.toString(), duration(shown), length(shown), rating(shown), whenText(shown) ?: shown.note) + shown.genres.take(4)
                Flow(8.dp, edge) { facts.forEachIndexed { index, text -> Sticker(text, Modifier.entering(index)) } }
            }
            item("knöpfe") { DetailButtons(model, shown, found, isSearching, edge.entering(3)) }
            if (!shown.overview.isNullOrEmpty()) item("inhalt") { ThemedPanel(edge.widthIn(max = 860.dp).entering(5)) { Words(shown.overview!!) } }
            val related = details?.related.orEmpty()
            if (related.isNotEmpty()) item("ähnlich") { DiscoverRowView(item.service, DiscoverRow("aehnlich", "Das könnte dir auch gefallen"), DiscoverPage(related), related) }
            item("hinweis") { Credit(item.service) }
        }
    }
    if (LocalIsTv.current) CompositionLocalProvider(LocalBringIntoViewSpec provides OnlyWhenHidden) { content() } else content()
}

/** Kennt der Dienst die Nummer bei TMDB, geht es direkt zum Titel. Sonst muss die Suche helfen, etwa bei Anime. */
private fun wishRoute(item: DiscoverItem): Route = item.ids["tmdb"]?.toIntOrNull()?.let {
    Route.WishDetail(WishItem(it, item.isMovie, item.title, item.otherTitle, item.year, item.poster, item.backdrop, item.overview, item.rating, tvdbId = if (item.isMovie) null else item.ids["tvdb"]?.toIntOrNull()))
} ?: Route.WishList("„${item.title}“ wünschen", null, item.title)

@Composable
private fun DetailButtons(model: DiscoverModel, item: DiscoverItem, found: JellyfinItem?, isSearching: Boolean, modifier: Modifier) {
    val (open, context, isTv) = Triple(LocalOpen.current, LocalContext.current, LocalIsTv.current)
    val scope = rememberCoroutineScope()
    var isWorking by remember { mutableStateOf(false) }
    var isRating by remember { mutableStateOf(false) }
    var stars by remember { mutableStateOf<Int?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    fun work(done: String, action: suspend () -> Unit) {
        if (isWorking) return
        isWorking = true
        message = null
        scope.launch {
            message = caught(action) ?: done
            isWorking = false
        }
    }
    fun launchPage(address: String) {
        if (!address.startsWith("http")) return
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, address.toUri())) }.onFailure { message = "Auf diesem Gerät lässt sich das nicht öffnen." }
    }
    Column(modifier, Arrangement.spacedBy(14.dp)) {
        Flow(12.dp) {
            if (found != null) ThemedButton("Auf deinem Server öffnen", { open(Route.of(found)) }, isProminent = true, symbol = Symbols.Play)
            else if (!isSearching && LocalApp.current.wishes.isConnected) ThemedButton("Wünschen", { open(wishRoute(item)) }, isProminent = true, symbol = Symbols.Plus)
            else Box(Modifier.padding(vertical = 13.dp)) { if (isSearching) Label(Symbols.Search, "Suche auf deinem Server …") else Label(Symbols.Info, "Nicht auf deinem Server") }
            if (model.isConnected) {
                val isSaved = model.isOnWatchlist(item)
                ThemedButton(
                    if (isSaved) "Von der Merkliste nehmen" else "Auf die Merkliste", { work(if (isSaved) "Von der Merkliste genommen." else "Steht jetzt auf deiner Merkliste.") { model.setWatchlist(item, !isSaved) } },
                    symbol = if (isSaved) Symbols.Bookmark else Symbols.BookmarkLine, isEnabled = !isWorking, place = "merkliste",
                )
                ThemedButton(stars?.let { "Bewertet: $it" } ?: "Bewerten", { isRating = !isRating }, isProminent = isRating, symbol = Symbols.Star, place = "bewerten")
            }
            item.trailer?.let { ThemedButton("Trailer", { launchPage(it) }, symbol = Symbols.Trailer) }
            // Fernseher haben meist keinen Browser.
            if (!isTv) item.link?.let { ThemedButton("Bei ${item.service} ansehen", { launchPage(it) }, symbol = Symbols.OpenOutside) }
            if (!model.isConnected) ThemedButton("Bei ${item.service} anmelden", { open(Route.Settings(SettingsPage.Tracker(item.service))) }, symbol = Symbols.PersonCheck)
        }
        if (isRating) Flow(8.dp) {
            for (value in 1..10) ThemedButton("$value", {
                work("Mit $value von 10 bewertet.") {
                    model.rate(item, value)
                    stars = value
                    isRating = false
                }
            }, isProminent = stars == value, label = "Mit $value bewerten")
        }
        message?.let { Words(it, weight = FontWeight.Bold) }
    }
}
