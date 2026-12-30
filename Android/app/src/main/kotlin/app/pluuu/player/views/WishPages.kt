package app.pluuu.player.views

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableStateSetOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.DiscoverItem
import app.pluuu.kit.DiscoverKind
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.TrackerService
import app.pluuu.kit.WishChoice
import app.pluuu.kit.WishException
import app.pluuu.kit.WishFolder
import app.pluuu.kit.WishItem
import app.pluuu.kit.WishState
import app.pluuu.player.core.WishTexts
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
import app.pluuu.player.design.LinkRow
import app.pluuu.player.design.LocalFocusMemory
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalRow
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.MascotMessage
import app.pluuu.player.design.MessageRow
import app.pluuu.player.design.PickerRow
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.ProgressLine
import app.pluuu.player.design.Section
import app.pluuu.player.design.SectionTitle
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.ValueRow
import app.pluuu.player.design.Words
import app.pluuu.player.design.entering
import app.pluuu.player.design.rounded
import app.pluuu.player.design.shape
import app.pluuu.player.design.themedFrame
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Filme und Serien wünschen, die auf dem Server noch fehlen, und sehen, was gerade lädt. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WishesPage() {
    val (app, open) = LocalApp.current to LocalOpen.current
    val wishes = app.wishes
    val connect = { open(Route.Settings(SettingsPage.Wishes)) }
    if (!wishes.isConnected) return Centered {
        MascotMessage("Wünsch dir was!", "Verbinde Seerr, Radarr oder Sonarr. Dann suchst du hier Filme und Serien, die auf deinem Server noch fehlen, und ein Druck holt sie.") {
            ThemedButton("Jetzt verbinden", connect, isProminent = true, symbol = Symbols.Plus)
        }
    }
    LaunchedEffect(wishes.saved.seerr, wishes.saved.radarr, wishes.saved.sonarr) {
        wishes.load()
        while (true) {
            delay(10_000)
            wishes.refresh()
        }
    }
    val rows = listOf(Triple("Lädt gerade", wishes.queue, null), Triple("Deine Wünsche", wishes.requests, null)).filter { it.second.isNotEmpty() } + wishes.rows.map { row -> Triple(row.title, row.items, row) }
    val list = @Composable {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 4.dp, bottom = 36.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item("suche") {
                Row(Modifier.padding(horizontal = metrics.edge).widthIn(max = 760.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    WishSearch(Modifier.weight(1f))
                    if (LocalIsTv.current) ThemedButton(null, { wishes.load(isForced = true) }, symbol = Symbols.Retry, label = "Neu laden")
                    ThemedButton(null, connect, symbol = Symbols.Gear, label = "Verbindung einstellen")
                }
            }
            items(rows, { it.first }) { (title, items, row) -> WishRowView(title, items, row?.more?.let { { open(Route.WishList(row.title, row)) } }) }
            if (rows.isEmpty()) item("leer") {
                Box(Modifier.fillMaxWidth().padding(vertical = 24.dp), Alignment.Center) {
                    val failure = wishes.failure
                    if (wishes.isLoading) BusyMascot()
                    else if (failure != null) FailureView(failure) { wishes.load(isForced = true) }
                    else EmptyView(if (wishes.hasSeerr) "Seerr hat gerade keine Vorschläge." else WishTexts.hint(wishes.hasRadarr, wishes.hasSonarr))
                }
            } else if (wishes.isLoading) item("lädt") { Box(Modifier.fillMaxWidth(), Alignment.Center) { BusyRing() } }
            if (wishes.hasSeerr) item("hinweis") {
                Words("Listen aus deinem Seerr, Bilder von TMDB. Pluuu Player nutzt TMDB, wird von TMDB aber weder unterstützt noch geprüft.", Modifier.padding(horizontal = metrics.edge), 12.sp, FontWeight.SemiBold, opacity = 0.7f)
            }
        }
    }
    if (LocalIsTv.current) list() else PullToRefreshBox(wishes.isLoading && rows.isNotEmpty(), { wishes.load(isForced = true) }) { list() }
}

@Composable
private fun WishSearch(modifier: Modifier) {
    val (open, focus) = LocalOpen.current to LocalFocusManager.current
    val input = rememberTextFieldState()
    Field(
        input, "Film oder Serie suchen", modifier, KeyboardOptions(imeAction = ImeAction.Search),
        {
            val term = input.text.trim().toString()
            if (term.isNotEmpty()) {
                focus.clearFocus()
                open(Route.WishList("„$term“ wünschen", null, term))
            }
        },
        symbol = Symbols.Search, hasClear = true,
    )
}

@Composable
private fun WishRowView(title: String, items: List<WishItem>, onAll: (() -> Unit)?) {
    val (metrics, app) = metrics to LocalApp.current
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
            itemsIndexed(items, { _, item -> item.key }) { index, item -> CompositionLocalProvider(LocalRow provides title) { WishCard(app.wishes.latest(item), Modifier.width(metrics.posterWidth), index) } }
        }
    }
}

/** Plakat mit dem Stand des Wunsches und dem Fortschritt des Downloads. */
@Composable
private fun WishCard(item: WishItem, modifier: Modifier = Modifier, order: Int = 0) {
    val (app, open, theme) = Triple(LocalApp.current, LocalOpen.current, LocalTheme.current)
    val state = WishTexts.state(item)
    val show = { open(Route.WishDetail(item)) }
    Column(modifier.entering(order), Arrangement.spacedBy(8.dp)) {
        Pressable(show, label = listOfNotNull(item.title, item.year?.toString(), state).joinToString(", "), shape = theme.spec.frame.shape(14f), focusScale = 1.08f, place = item.key) {
            Box(Modifier.fillMaxWidth().aspectRatio(2f / 3).themedFrame()) {
                RemoteImage(app.discover.picture(item.poster), Modifier.fillMaxSize())
                if (state != null) Box(Modifier.padding(6.dp).background(Color.Black.copy(alpha = 0.78f), rounded(7f)).padding(6.dp, 2.dp)) { Words(state, size = 10.5.sp, weight = FontWeight.Bold, color = Color.White, lines = 1) }
                val progress = item.progress
                if (item.state == WishState.Loading && progress != null) ProgressLine(progress.toFloat(), Modifier.align(Alignment.BottomCenter).padding(8.dp))
            }
        }
        // Auch der Titel reagiert auf Tippen, die Fernbedienung wählt aber nur das Bild aus.
        Column(Modifier.pointerInput(item.key) { detectTapGestures { show() } }) {
            Words(item.title, size = 13.sp, weight = FontWeight.ExtraBold, lines = 1)
            Words(WishTexts.left(item) ?: listOfNotNull(item.rating?.let { "★ %.1f".format(Locale.GERMANY, it) }, item.year?.toString(), if (item.isMovie) "Film" else "Serie").joinToString(" · "), size = 11.sp, weight = FontWeight.SemiBold, opacity = 0.75f, lines = 1)
        }
    }
}

/** Treffer einer Suche oder eine ganze Reihe als Raster. */
@Composable
fun WishListPage(route: Route.WishList) {
    val app = LocalApp.current
    var items by remember { mutableStateOf<List<WishItem>>(emptyList()) }
    var isFinished by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var wanted by remember { mutableIntStateOf(1) }
    var loaded by remember { mutableIntStateOf(0) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(wanted, retry) {
        if (isFinished || wanted <= loaded) return@LaunchedEffect
        failure = null
        try {
            val page = route.row?.more?.invoke(wanted) ?: app.wishes.search(route.term, wanted)
            items = (items + page.items).distinctBy { it.key }
            isFinished = !page.hasMore
            loaded = wanted
        } catch (error: WishException) {
            failure = error.message
        }
    }
    val problem = failure
    if (items.isEmpty()) Centered {
        if (problem != null) FailureView(problem) { retry++ } else if (!isFinished) BusyMascot() else EmptyView(if (route.row != null) "Hier gibt es gerade nichts." else "Zu „${route.term}“ ist nichts bekannt.")
    } else PosterGrid(items, { if (!isFinished && loaded == wanted) wanted++ }) {
        itemsIndexed(items, { _, item -> item.key }) { index, item -> WishCard(app.wishes.latest(item), order = index % 8) }
        if (!isFinished) item("mehr", { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(16.dp), Alignment.Center) { if (problem != null) FailureView(problem) { retry++ } else BusyRing() }
        }
    }
}

/** Ein Titel zum Wünschen, bei Serien mit Staffeln zum Auswählen. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun WishDetailPage(item: WishItem) {
    val (app, client, open) = Triple(LocalApp.current, LocalClient.current, LocalOpen.current)
    val (wishes, scope) = app.wishes to rememberCoroutineScope()
    var details by remember { mutableStateOf<WishItem?>(null) }
    var found by remember { mutableStateOf<JellyfinItem?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    val chosen = remember { mutableStateSetOf<Int>() }
    LaunchedEffect(item.key) {
        launch {
            try {
                details = wishes.details(item)
            } catch (error: WishException) {
                message = error.message
            }
        }
        app.discover.prepare(client)
        val kind = if (item.isMovie) DiscoverKind.Movie else DiscoverKind.Show
        found = app.discover.findOnServer(DiscoverItem(TrackerService.Trakt, "", kind, item.title, item.otherTitle, item.year, ids = listOfNotNull(item.tmdbId.takeIf { it > 0 }?.let { "tmdb" to "$it" }, item.tvdbId?.let { "tvdb" to "$it" }).toMap()), client)
    }
    fun work(done: String, action: suspend () -> Unit) {
        if (isWorking) return
        isWorking = true
        message = null
        scope.launch {
            message = try {
                action()
                chosen.clear()
                // Der Dienst kennt danach auch den Stand jeder Staffel.
                details = wishes.details(item)
                done
            } catch (error: WishException) {
                error.message
            }
            isWorking = false
        }
    }
    val shown = wishes.latest(details ?: item)
    val edge = Modifier.padding(horizontal = metrics.edge)
    val content = @Composable {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            item("kopf") { PageHeader(app.discover.picture(shown.backdrop ?: shown.poster), shown.title) { shown.otherTitle?.let { Lettering(it, 16.sp, lines = 1) } } }
            item("angaben") {
                val facts = listOfNotNull(
                    if (shown.isMovie) "Film" else "Serie", shown.year?.toString(), shown.rating?.let { "★ %.1f".format(Locale.GERMANY, it) }, WishTexts.state(shown), WishTexts.left(shown), shown.by?.let { "Gewünscht von $it" },
                )
                Flow(8.dp, edge) { facts.forEachIndexed { index, text -> Sticker(text, Modifier.entering(index)) } }
            }
            val progress = shown.progress
            if (shown.state == WishState.Loading && progress != null) item("fortschritt") { ProgressLine(progress.toFloat(), edge.widthIn(max = 520.dp).fillMaxWidth(), 12.dp) }
            item("knöpfe") {
                Column(edge.entering(3), Arrangement.spacedBy(14.dp)) {
                    Flow(12.dp) {
                        found?.let { ThemedButton("Auf deinem Server öffnen", { open(Route.of(it)) }, isProminent = true, symbol = Symbols.Play) }
                        val seasons = chosen.sorted()
                        val (usesSeerr, goesDirect) = wishes.usesSeerr(shown) to wishes.goesDirect(shown)
                        if (isWorking) Box(Modifier.padding(vertical = 10.dp)) { BusyRing(26.dp) }
                        else if (!usesSeerr && !goesDirect) Box(Modifier.padding(vertical = 13.dp)) { Label(Symbols.Info, WishTexts.missing(shown)) }
                        else if (shown.isOpen) {
                            val text = if (shown.isMovie) if (usesSeerr) "Wünschen" else "Zu Radarr hinzufügen"
                            else if (seasons.isEmpty()) "Alle fehlenden Staffeln wünschen" else if (seasons.size == 1) "Staffel ${seasons[0]} wünschen" else "${seasons.size} Staffeln wünschen"
                            ThemedButton(text, { work("Ist gewünscht. Sobald es da ist, findest du es in deiner Mediathek.") { wishes.wish(shown, seasons.ifEmpty { null }) } }, isProminent = found == null, symbol = Symbols.Plus, place = "wünschen")
                        }
                        if (!isWorking && usesSeerr && goesDirect && shown.isOpen) ThemedButton(
                            if (shown.isMovie) "Direkt zu Radarr" else "Direkt zu Sonarr",
                            { work(if (shown.isMovie) "Radarr sucht den Film jetzt." else "Sonarr sucht die Serie jetzt.") { wishes.addDirectly(shown, seasons.ifEmpty { null }) } }, symbol = Symbols.Download,
                        )
                        if (!isWorking && shown.state == WishState.Pending && shown.requestId != null)
                            ThemedButton("Wunsch zurücknehmen", { work("Der Wunsch ist zurückgenommen.") { wishes.withdraw(shown) } }, symbol = Symbols.Close)
                    }
                    message?.let { Words(it, weight = FontWeight.Bold) }
                }
            }
            if (!shown.isMovie && shown.seasons.isNotEmpty()) item("staffeln") {
                Column(edge, Arrangement.spacedBy(12.dp)) {
                    SectionTitle("Staffeln")
                    Flow(10.dp) {
                        for (season in shown.seasons) {
                            ThemedButton(
                                WishTexts.season(season), { if (!chosen.remove(season.number)) chosen.add(season.number) }, isProminent = season.number in chosen,
                                symbol = if (season.state == WishState.Available) Symbols.Check else null, isEnabled = season.isOpen && !isWorking, place = "staffel ${season.number}",
                            )
                        }
                    }
                }
            }
            if (!shown.overview.isNullOrEmpty()) item("inhalt") { ThemedPanel(edge.widthIn(max = 860.dp).entering(5)) { Words(shown.overview!!) } }
        }
    }
    if (LocalIsTv.current) CompositionLocalProvider(LocalBringIntoViewSpec provides OnlyWhenHidden) { content() } else content()
}

/** Seerr, Radarr und Sonarr verbinden. */
@Composable
internal fun WishConnectPage() {
    val app = LocalApp.current
    val (wishes, open) = app.wishes to LocalOpen.current
    FormPage {
        var isWorking by remember { mutableStateOf(false) }
        // Verschwindet der gedrückte Knopf, springt die Auswahl am Fernseher sonst ins Menü.
        val memory = LocalFocusMemory.current
        fun work(onFailure: (String?) -> Unit, next: String, action: suspend () -> Unit) {
            if (isWorking) return
            isWorking = true
            onFailure(null)
            // Die Verbindung soll auch dann fertig werden, wenn man die Seite schon verlassen hat.
            app.scope.launch {
                try {
                    action()
                    memory?.wanted = "|$next"
                } catch (error: WishException) {
                    onFailure(error.message)
                }
                isWorking = false
            }
        }
        val address = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Next)
        val saved = wishes.saved
        if (wishes.hasSeerr) Section("Seerr", "Neue Wünsche gehen an Seerr. Ob sie erst jemand freigeben muss, legt der Verwalter dort fest.") {
            MessageRow(Symbols.CheckCircle, "Verbunden als ${saved.account}")
            ValueRow("Adresse", saved.seerr.orEmpty())
            LinkRow(Symbols.Sparkles, "Wünsche öffnen") { open(Route.Wishes) }
            LinkRow(Symbols.Logout, "Seerr trennen", isDestructive = true, onClick = wishes::disconnectSeerr)
        } else {
            val (where, key) = rememberTextFieldState() to rememberTextFieldState()
            var usesKey by remember { mutableStateOf(false) }
            var failure by remember { mutableStateOf<String?>(null) }
            val connect = { work({ failure = it }, "Wünsche öffnen") { wishes.connectSeerr(where.text.toString(), if (usesKey) key.text.trim().toString() else null) } }
            Section(
                "Seerr", if (usesKey) "Den Schlüssel findest du in Seerr unter Einstellungen, Allgemein. Er bleibt verschlüsselt auf diesem Gerät."
                else "Für Filme und Serien, auch mit Jellyseerr. Die App meldet dich dort mit deinem Jellyfin-Konto an, ein Passwort brauchst du nicht.",
            ) {
                Column(Modifier.padding(14.dp, 8.dp), Arrangement.spacedBy(10.dp)) {
                    Field(where, "Adresse von Seerr", Modifier.fillMaxWidth(), address)
                    if (usesKey) Field(key, "API-Schlüssel von Seerr", Modifier.fillMaxWidth(), isSecret = true)
                    if (isWorking) BusyRing(30.dp) else Flow(10.dp) {
                        ThemedButton(if (usesKey) "Verbinden" else "Mit Jellyfin verbinden", connect, isProminent = true)
                        ThemedButton(if (usesKey) "Lieber mit Jellyfin" else "Lieber mit Schlüssel", { usesKey = !usesKey })
                    }
                    failure?.let { Words(it, weight = FontWeight.Bold) }
                }
            }
        }
        @Composable
        fun connect(name: String, kind: String, action: suspend (String, String) -> Unit) {
            val (where, key) = rememberTextFieldState() to rememberTextFieldState()
            var failure by remember { mutableStateOf<String?>(null) }
            Section(name, "Nur für $kind. Den Schlüssel findest du in $name unter Settings, General, Security. Er bleibt verschlüsselt auf diesem Gerät.") {
                Column(Modifier.padding(14.dp, 8.dp), Arrangement.spacedBy(10.dp)) {
                    Field(where, "Adresse von $name", Modifier.fillMaxWidth(), address)
                    Field(key, "API-Schlüssel von $name", Modifier.fillMaxWidth(), isSecret = true)
                    if (isWorking) BusyRing(30.dp) else ThemedButton("$name verbinden", { work({ failure = it }, "$name trennen") { action(where.text.toString(), key.text.trim().toString()) } }, isProminent = true)
                    failure?.let { Words(it, weight = FontWeight.Bold) }
                }
            }
        }
        if (wishes.hasRadarr) ConnectedService(
            "Radarr", if (wishes.hasSeerr) "Zeigt, was gerade lädt. Mit „Direkt zu Radarr“ geht ein Film auch ohne Seerr dorthin." else "Neue Filme gehen direkt an Radarr und werden sofort gesucht.",
            saved.radarr.orEmpty(), saved.profile, wishes::radarrChoices, { wishes.setRadarr(profile = it) }, wishes::disconnectRadarr,
        ) { folders -> FolderRow("Ordner", folders, saved.folder) { wishes.setRadarr(folder = it) } }
        else connect("Radarr", "Filme", wishes::connectRadarr)
        if (wishes.hasSonarr) ConnectedService(
            "Sonarr", if (wishes.hasSeerr) "Zeigt, was gerade lädt. Mit „Direkt zu Sonarr“ geht eine Serie auch ohne Seerr dorthin." else "Neue Serien gehen direkt an Sonarr und werden sofort gesucht.",
            saved.sonarr.orEmpty(), saved.sonarrProfile, wishes::sonarrChoices, { wishes.setSonarr(profile = it) }, wishes::disconnectSonarr,
        ) { folders ->
            FolderRow("Ordner", folders, saved.sonarrFolder) { wishes.setSonarr(folder = it) }
            if (folders.size > 1) FolderRow("Ordner für Anime", folders, saved.animeFolder ?: saved.sonarrFolder) { wishes.setSonarr(anime = it) }
        }
        else connect("Sonarr", "Serien", wishes::connectSonarr)
    }
}

/** Radarr oder Sonarr, wenn die Verbindung steht. */
@Composable
private fun ConnectedService(
    name: String, note: String, address: String, profile: Int?, load: suspend () -> Pair<List<WishChoice>, List<WishFolder>>, onProfile: (Int) -> Unit, onDisconnect: () -> Unit, folderRows: @Composable (List<WishFolder>) -> Unit,
) {
    var choices by remember { mutableStateOf<Pair<List<WishChoice>, List<WishFolder>>?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(address) {
        try {
            choices = load()
        } catch (error: WishException) {
            failure = error.message
        }
    }
    Section(name, note) {
        MessageRow(Symbols.CheckCircle, "Verbunden")
        ValueRow("Adresse", address)
        val (profiles, folders) = choices ?: (emptyList<WishChoice>() to emptyList())
        if (profiles.isNotEmpty()) PickerRow("Qualität", profiles, profiles.firstOrNull { it.id == profile } ?: profiles[0], { it.name }) { onProfile(it.id) }
        if (folders.isNotEmpty()) folderRows(folders)
        failure?.let { MessageRow(Symbols.Warning, it) }
        LinkRow(Symbols.Logout, "$name trennen", isDestructive = true, onClick = onDisconnect)
    }
}

@Composable
private fun FolderRow(title: String, folders: List<WishFolder>, chosen: String?, onChoose: (String) -> Unit) =
    PickerRow(title, folders, folders.firstOrNull { it.path == chosen } ?: folders[0], { folder -> folder.path + folder.freeGigabytes?.let { " · %,.0f GB frei".format(Locale.GERMANY, it) }.orEmpty() }) { onChoose(it.path) }
