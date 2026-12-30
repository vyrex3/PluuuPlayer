package app.pluuu.kit

import java.io.IOException
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeParseException
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.Request

@Serializable
enum class DiscoverKind { Movie, Show, Anime }

/**
 * Ein Titel aus dem Katalog eines Dienstes, für den Bereich „Erkunden“.
 * @param id Nummer beim Dienst. Filme und Serien zählen dort getrennt.
 * @param rating Von 0 bis 10.
 * @param note Was die Liste über den Titel sagt, etwa „2.172 schauen gerade“.
 * @param episode Nächste Folge, etwa „S2 E3“.
 * @param date Sekunden seit 1970.
 * @param ids Kennungen, Schlüssel klein geschrieben: "imdb", "tmdb", "tvdb", "anilist", "mal".
 */
@Serializable
data class DiscoverItem(
    val service: TrackerService, val id: String, val kind: DiscoverKind, val title: String, val otherTitle: String? = null, val year: Int? = null, val poster: String? = null,
    val backdrop: String? = null, val rating: Double? = null, val minutes: Int? = null, val episodes: Int? = null, val overview: String? = null, val genres: List<String> = emptyList(),
    val trailer: String? = null, val link: String? = null, val note: String? = null, val episode: String? = null, val date: Long? = null, val ids: Map<String, String> = emptyMap(),
) {
    val isMovie: Boolean get() = kind == DiscoverKind.Movie
    val key: String get() = "$service-${if (isMovie) "film" else "serie"}-$id"
}

/**
 * Eine Reihe im Bereich „Erkunden“.
 * @param needsLogin Gibt es nur mit Anmeldung, etwa die Merkliste.
 * @param hasMore Lässt sich über die erste Seite hinaus blättern.
 * @param isMovies null: gemischt.
 */
data class DiscoverRow(val id: String, val title: String, val needsLogin: Boolean = false, val hasMore: Boolean = true, val isMovies: Boolean? = null) {
    companion object {
        const val WATCHLIST = "merkliste"
        const val UPCOMING = "demnaechst"
    }
}

/** @param total Wie viele es insgesamt gibt, falls der Dienst es sagt. */
@Serializable
data class DiscoverPage(val items: List<DiscoverItem> = emptyList(), val total: Int? = null, val hasMore: Boolean = false)

/**
 * Ein angefangener Titel und die Stelle, die sich ein Dienst gemerkt hat. Eine Zeit in Sekunden kennen die Dienste nicht.
 * @param item Film oder Serie.
 * @param progress In Prozent.
 * @param at Millisekunden seit 1970.
 */
data class PausedTitle(val item: DiscoverItem, val season: Int?, val number: Int?, val progress: Double, val at: Long) {
    companion object {
        /** Stelle in Sekunden bei einer Laufzeit. Ganz am Anfang oder am Ende lohnt sich das Weiterschauen nicht. */
        fun seconds(progress: Double, runtime: Double?): Double? = runtime?.takeIf { it > 0 && progress in 0.5..97.0 }?.let { it * progress / 100 }
    }
}

/** Ein Film oder eine Serie vom eigenen Server, so wie ein Dienst sie kennt. null, wenn die passende Kennung fehlt. */
fun JellyfinItem.asDiscoverItem(service: TrackerService): DiscoverItem? {
    val ids = providerIds.orEmpty().mapNotNull { (name, id) -> id?.takeIf { it.isNotEmpty() }?.let { name.lowercase() to it } }.toMap()
    val number = if (service == TrackerService.AniList) ids["anilist"]?.takeIf { it.toIntOrNull() != null } ?: return null else ""
    if (service != TrackerService.AniList && ids.keys.none { it in setOf("imdb", "tmdb", "tvdb") }) return null
    return DiscoverItem(service, number, if (kind == ItemKind.Movie) DiscoverKind.Movie else if (isAnime && service != TrackerService.Trakt) DiscoverKind.Anime else DiscoverKind.Show, title, originalTitle, productionYear, ids = ids)
}

data class DiscoverDetails(val item: DiscoverItem, val related: List<DiscoverItem>)

/** Kataloge der Dienste: Merkliste, Empfehlungen, Angesagtes, Suche. */
class TrackerCatalog(private val client: TrackerClient) {
    private val service = client.service

    /** Lädt eine Seite einer Reihe. Seiten beginnen bei 1. */
    suspend fun load(row: DiscoverRow, page: Int = 1, token: TrackerToken? = null): DiscoverPage = withContext(Dispatchers.Default) {
        when (service) {
            TrackerService.Trakt -> loadTrakt(row.id, page, token)
            TrackerService.Simkl -> loadSimkl(row.id, page, token)
            TrackerService.WeTrakr -> loadWeTrakr(row.id, page, token)
            TrackerService.AniList -> loadAniList(listOf(row), page, token)[row.id] ?: DiscoverPage()
            TrackerService.MyAnimeList -> DiscoverPage()
        }
    }

    /** Lädt mehrere Reihen und meldet jede, sobald sie da ist. AniList erlaubt nur 30 Anfragen in der Minute, dort holt eine Anfrage alle auf einmal. */
    suspend fun loadAll(rows: List<DiscoverRow>, token: TrackerToken?, found: (DiscoverRow, DiscoverPage?, Exception?) -> Unit) {
        val wanted = rows.filter { !it.needsLogin || token != null }
        if (service == TrackerService.AniList) {
            for (group in wanted.groupBy { it.needsLogin }.values) expected({ error -> group.forEach { found(it, null, error) } }) {
                val pages = withContext(Dispatchers.Default) { loadAniList(group, 1, token) }
                group.forEach { found(it, pages[it.id] ?: DiscoverPage(), null) }
            }
            return
        }
        suspend fun one(row: DiscoverRow) = expected({ found(row, null, it) }) { found(row, load(row, 1, token), null) }
        // Eigene Listen nacheinander, so verlangt es Simkl. Der Rest liegt fertig bereit und darf gleichzeitig kommen.
        coroutineScope {
            launch { for (row in wanted) if (row.needsLogin) one(row) }
            for (row in wanted) if (!row.needsLogin) launch { one(row) }
        }
    }

    private suspend fun expected(failed: (Exception) -> Unit, action: suspend () -> Unit) = try {
        action()
    } catch (error: TrackerException) {
        failed(error)
    } catch (error: IOException) {
        failed(error)
    }

    suspend fun search(term: String, page: Int = 1, token: TrackerToken? = null): DiscoverPage = withContext(Dispatchers.Default) {
        when (service) {
            TrackerService.Trakt -> pages(getTrakt("/search/movie,show?query=${encoded(term)}&extended=full,images&page=$page&limit=$PAGE", token), page) { trakt(it) }
            TrackerService.Simkl ->
                pages(getSimkl("https://api.simkl.com/search/all", token, "q" to term, "extended" to "full", "page" to "$page", "limit" to "$PAGE"), page) { simkl(it, null) }
            TrackerService.WeTrakr -> pages(getWeTrakr("/search?q=${encoded(term)}&filter_type=media&page=$page&limit=$PAGE", token), page, ::weTrakr)
            else -> aniListPage(
                client.graphQl("query(\$t:String,\$p:Int){ Page(page:\$p,perPage:$PAGE){ pageInfo { hasNextPage } media(search:\$t,type:ANIME,isAdult:false,sort:SEARCH_MATCH){ $MEDIA } } }") {
                    put("t", term)
                    put("p", page)
                }["Page"],
            )
        }
    }

    /** Beschreibung, Trailer und ähnliche Titel. Was nicht zu bekommen ist, bleibt, wie es war. */
    suspend fun details(item: DiscoverItem): DiscoverDetails = withContext(Dispatchers.Default) {
        // Was nur die Liste wusste, bleibt stehen.
        fun DiscoverItem.keeping() = copy(note = item.note, date = item.date, episode = item.episode)
        try {
            when (service) {
                TrackerService.Trakt -> coroutineScope {
                    val path = "/${if (item.isMovie) "movies" else "shows"}/${item.id}"
                    val german = async { quiet { getTrakt("$path/translations/de", null) } }
                    val related = async { quiet { getTrakt("$path/related?extended=full,images&limit=20", null) } }
                    val found = trakt(getTrakt("$path?extended=full,images", null).json, item.kind) ?: item
                    // Die Listen gibt es nur auf Englisch, zu jedem Titel aber fast immer auch eine deutsche Beschreibung.
                    val local = german.await()?.json.list()
                    val title = local.firstNotNullOfOrNull { it.text("title").filled() }
                    DiscoverDetails(
                        found.copy(
                            title = title ?: found.title, otherTitle = if (title == null || title == found.title) found.otherTitle else found.title,
                            overview = local.firstNotNullOfOrNull { it.text("overview").filled() } ?: found.overview,
                        ).keeping(),
                        items(related.await()?.json) { trakt(it, item.kind) },
                    )
                }
                TrackerService.Simkl -> {
                    val folder = when (item.kind) {
                        DiscoverKind.Movie -> "movies"
                        DiscoverKind.Anime -> "anime"
                        DiscoverKind.Show -> "tv"
                    }
                    val json = getSimkl("https://api.simkl.com/$folder/${item.id}", null, "extended" to "full").json
                    DiscoverDetails((simkl(json, item.kind) ?: item).keeping(), items(json["users_recommendations"]) { simkl(it, item.kind) })
                }
                TrackerService.WeTrakr -> coroutineScope {
                    val (kind, level) = if (item.isMovie) "movies" to "movie" else "shows" to "show"
                    val related = async { quiet { getWeTrakr("/$kind/${item.id}/similar?limit=20&extended=${level}_level_1", null) } }
                    val found = weTrakr(getWeTrakr("/$kind/${item.id}?append=videos&extended=${level}_level_1,${level}_level_2", null).json) ?: item
                    DiscoverDetails(found.keeping(), items(related.await()?.json, ::weTrakr))
                }
                else -> {
                    val media = client.graphQl(
                        "query(\$id:Int){ Media(id:\$id){ $MEDIA recommendations(sort:RATING_DESC,perPage:20){ nodes { mediaRecommendation { type isAdult $MEDIA } } } } }",
                    ) { put("id", item.id.toInt()) }["Media"]
                    DiscoverDetails((aniList(media) ?: item).keeping(), items(media["recommendations"]["nodes"]) { recommendation(it["mediaRecommendation"]) })
                }
            }
        } catch (_: TrackerException) {
            DiscoverDetails(item, emptyList())
        } catch (_: IOException) {
            DiscoverDetails(item, emptyList())
        }
    }

    /** Angefangene Filme und Folgen, der zuletzt geschaute zuerst. */
    suspend fun paused(token: TrackerToken, limit: Int = 30): List<PausedTitle> = withContext(Dispatchers.Default) {
        val found = when (service) {
            TrackerService.Trakt -> getTrakt("/sync/playback?extended=full,images&page=1&limit=$limit", token).json.list().map(::pausedTrakt)
            TrackerService.Simkl -> getSimkl("https://api.simkl.com/sync/playback", token, "limit" to "$limit").json.list().map(::pausedSimkl)
            TrackerService.WeTrakr -> coroutineScope {
                val movies = async { getWeTrakr("/sync/tracking/playing/movies?limit=$limit&extended=movie_level_1", token).json.list() }
                val episodes = async { getWeTrakr("/sync/tracking/playing/episodes?limit=$limit&extended=show_level_1", token).json.list() }
                (movies.await() + episodes.await()).map(::pausedWeTrakr)
            }
            else -> emptyList()
        }
        found.filterNotNull().sortedByDescending { it.at }.take(limit)
    }

    /** Setzt einen Titel auf die Merkliste oder nimmt ihn herunter. */
    suspend fun setWatchlist(item: DiscoverItem, isOn: Boolean, token: TrackerToken) {
        if (service != TrackerService.AniList) return check(client.send(watchlistRequest(item, isOn, token)).second)
        val id = item.id.toInt()
        val entry = client.graphQl("query(\$id:Int){ Media(id:\$id){ mediaListEntry { id status } } }", token) { put("id", id) }["Media"]["mediaListEntry"]
        val status = entry.text("status")
        if (isOn) {
            // Läuft oder fertig soll nie wieder zu „geplant“ werden.
            if (status != null && status != "PLANNING") throw TrackerException(TrackerFailure.AlreadyListed)
            if (status == null) client.graphQl("mutation(\$id:Int){ SaveMediaListEntry(mediaId:\$id, status:PLANNING){ id } }", token) { put("id", id) }
        } else if (status == "PLANNING") entry.number("id")?.let { entryId ->
            client.graphQl("mutation(\$id:Int){ DeleteMediaListEntry(id:\$id){ deleted } }", token) { put("id", entryId) }
        }
    }

    internal fun watchlistRequest(item: DiscoverItem, isOn: Boolean, token: TrackerToken): Request {
        val address = when (service) {
            TrackerService.Trakt -> "https://api.trakt.tv/sync/watchlist" + if (isOn) "" else "/remove"
            TrackerService.Simkl -> simklAddress(if (isOn) "https://api.simkl.com/sync/add-to-list" else "https://api.simkl.com/sync/history/remove")
            else -> "https://api.wetrakr.com/sync/tracking" + if (isOn) "" else "/remove"
        }
        return entryRequest(address, item, token) {
            if (service == TrackerService.Simkl && isOn) put("to", "plantowatch")
            if (service == TrackerService.WeTrakr) put("status", "planning")
        }
    }

    /** Bewertet mit 1 bis 10. */
    suspend fun rate(item: DiscoverItem, stars: Int, token: TrackerToken) {
        if (service == TrackerService.AniList) client.graphQl("mutation(\$id:Int,\$s:Int){ SaveMediaListEntry(mediaId:\$id, scoreRaw:\$s){ id } }", token) {
            put("id", item.id.toInt())
            put("s", stars.coerceIn(1, 10) * 10)
        } else check(client.send(rateRequest(item, stars, token)).second)
    }

    internal fun rateRequest(item: DiscoverItem, stars: Int, token: TrackerToken): Request {
        val address = when (service) {
            TrackerService.Trakt -> "https://api.trakt.tv/sync/ratings"
            TrackerService.Simkl -> simklAddress("https://api.simkl.com/sync/ratings")
            else -> "https://api.wetrakr.com/sync/ratings"
        }
        return entryRequest(address, item, token) { put("rating", stars.coerceIn(1, 10)) }
    }

    /** Nimmt einen Titel in die eigene Sammlung auf oder wieder heraus. Das kennt nur Trakt. */
    suspend fun setCollection(item: DiscoverItem, isOn: Boolean, token: TrackerToken) = check(client.send(collectionRequest(item, isOn, token)).second)
    internal fun collectionRequest(item: DiscoverItem, isOn: Boolean, token: TrackerToken) = entryRequest("https://api.trakt.tv/sync/collection" + if (isOn) "" else "/remove", item, token) {}

    /** Schickt einen Titel unter „movies“, „shows“ oder „anime“, mit den Kennungen, an denen der Dienst ihn sicher erkennt. */
    private fun entryRequest(address: String, item: DiscoverItem, token: TrackerToken, more: JsonObjectBuilder.() -> Unit): Request {
        val group = if (item.isMovie) "movies" else if (item.kind == DiscoverKind.Anime && service == TrackerService.Simkl) "anime" else "shows"
        val name = mapOf(TrackerService.Trakt to "trakt", TrackerService.Simkl to "simkl")[service]
        val number = item.id.toIntOrNull()
        return client.jsonRequest(address, token) {
            putJsonArray(group) {
                addJsonObject {
                    put("ids", if (name != null && number != null) buildJsonObject { put(name, number) } else client.jsonIds(item.ids))
                    more()
                }
            }
        }
    }

    /** Eigene Listen, die jemand bei Trakt angelegt hat. */
    suspend fun ownLists(token: TrackerToken): List<DiscoverRow> = withContext(Dispatchers.Default) {
        if (service != TrackerService.Trakt) return@withContext emptyList()
        getTrakt("/users/me/lists?page=1&limit=50", token).json.list().mapNotNull { list ->
            val id = list.node("ids").idText("trakt") ?: return@mapNotNull null
            if ((list.number("item_count") ?: 0) == 0) null else DiscoverRow("$OWN_LIST$id", list.text("name") ?: "Liste", needsLogin = true, hasMore = false)
        }
    }

    // Trakt

    /** Sammlung, Gesehenes und Bewertungen. */
    private suspend fun loadLibrary(row: String, token: TrackerToken?): DiscoverPage {
        val type = if (row.endsWith("filme")) "movies" else "shows"
        val (path, moment) = when (row.substringBefore('-')) {
            "sammlung" -> "/sync/collection/$type" to if (type == "movies") "collected_at" else "last_collected_at"
            "gesehen" -> "/sync/watched/$type" to "last_watched_at"
            "bewertet" -> "/sync/ratings/$type" to "rated_at"
            else -> "/users/me/lists/${row.removePrefix(OWN_LIST)}/items" to "listed_at"
        }
        // Bei Serien kämen sonst alle Folgen mit.
        val extended = if (type == "shows" && !row.startsWith("bewertet")) "full,images,noseasons" else "full,images"
        val found = getTrakt("$path?extended=$extended&page=1&limit=1000", token).json.list().sortedByDescending { it.moment(moment) ?: 0 }.mapNotNull { entry ->
            val note = when {
                row.startsWith("bewertet") -> entry.number("rating")?.let { "Deine Wertung: $it" }
                row.startsWith("gesehen") && type == "movies" -> entry.number("plays")?.takeIf { it > 1 }?.let { "$it-mal gesehen" }
                else -> null
            }
            trakt(entry, if (type == "movies") DiscoverKind.Movie else DiscoverKind.Show)?.copy(note = note)
        }.distinctBy { it.key }
        return DiscoverPage(found, found.size)
    }

    private suspend fun loadTrakt(row: String, page: Int, token: TrackerToken?): DiscoverPage {
        if (row.substringBefore('-') in setOf("sammlung", "gesehen", "bewertet", OWN_LIST.dropLast(1))) return loadLibrary(row, token)
        val full = "extended=full,images"
        val kind = if (row.endsWith("filme") || row == "kino") DiscoverKind.Movie else DiscoverKind.Show
        val type = if (kind == DiscoverKind.Movie) "movies" else "shows"
        return when (row) {
            DiscoverRow.WATCHLIST -> {
                val saved = getTrakt("/sync/watchlist?$full&page=1&limit=250", token).json.list().sortedByDescending { it.moment("listed_at") ?: 0 }.mapNotNull { trakt(it) }.distinctBy { it.key }
                DiscoverPage(saved, saved.size)
            }
            DiscoverRow.UPCOMING -> DiscoverPage(
                onePerShow(
                    getTrakt("/calendars/my/shows/${LocalDate.now()}/14?$full", token).json.list()
                        .mapNotNull { trakt(it)?.copy(date = it.moment("first_aired"), episode = episodeName(it["episode"], "season", "number")) },
                ),
            )
            "empfohlen-filme", "empfohlen-serien" ->
                DiscoverPage(items(getTrakt("/recommendations/$type?$full&limit=$PAGE&ignore_collected=true&ignore_watchlisted=true", token).json) { trakt(it, kind) })
            "kino" -> DiscoverPage(items(getTrakt("/movies/boxoffice?$full", null).json) { entry ->
                trakt(entry)?.copy(note = entry.decimal("revenue")?.let { "%.1f Mio. $ am Wochenende".format(Locale.GERMANY, it / 1e6) })
            })
            else -> {
                val list = when (row.substringBefore('-')) {
                    "angesagt" -> "trending"
                    "beliebt" -> "popular"
                    else -> "anticipated"
                }
                pages(getTrakt("/$type/$list?$full&page=$page&limit=$PAGE", null), page) { trakt(it, kind) }
            }
        }
    }

    private suspend fun getTrakt(path: String, token: TrackerToken?) = get("https://api.trakt.tv$path", token)

    // Simkl

    private suspend fun loadSimkl(row: String, page: Int, token: TrackerToken?): DiscoverPage {
        if (row == DiscoverRow.WATCHLIST) {
            val all = mutableListOf<Pair<DiscoverItem, Long>>()
            for ((path, kind) in listOf("movies" to DiscoverKind.Movie, "shows" to DiscoverKind.Show, "anime" to DiscoverKind.Anime)) {
                val json = getSimkl("https://api.simkl.com/sync/all-items/$path/plantowatch", token, "extended" to "ids_only").json
                for (entry in listOf("movies", "shows", "anime").flatMap { json[it].list() })
                    simkl(entry.node("movie") ?: entry.node("show") ?: entry.node("anime"), kind)?.let { all += it to (entry.moment("added_to_watchlist_at") ?: 0) }
            }
            val items = all.sortedByDescending { it.second }.map { it.first }.distinctBy { it.key }
            return DiscoverPage(items, items.size)
        }
        val kind = if (row.endsWith("serien")) DiscoverKind.Show else if (row.endsWith("anime")) DiscoverKind.Anime else DiscoverKind.Movie
        val folder = when (kind) {
            DiscoverKind.Movie -> "movies"
            DiscoverKind.Show -> "tv"
            DiscoverKind.Anime -> "anime"
        }
        val isToday = row.startsWith("heute")
        // Die erste Seite kommt aus der kleinen Datei. Erst wer weiterblättert, braucht die große mit 500 Titeln.
        val size = if (page == 1) 100 else 500
        val address = if (row == "heimkino") "https://data.simkl.in/discover/dvd/releases_$size.json"
        else "https://data.simkl.in/discover/trending/$folder/${if (isToday) "today" else "month"}_$size.json"
        val found = items(getSimkl(address, null).json) { entry ->
            val count = entry.number("watched").positive().takeIf { row != "heimkino" }
            simkl(entry, kind)?.copy(note = count?.let { "${grouped(it)} Zuschauer" })
        }
        return DiscoverPage(found.drop((page - 1) * PAGE).take(PAGE), if (page == 1) null else found.size, page * PAGE < 500 && (page == 1 || found.size > page * PAGE))
    }

    private fun simklAddress(address: String, vararg fields: Pair<String, String>) =
        "$address?" + TrackerClient.form(*fields, "client_id" to client.clientId, "app-name" to "pluuu-player", "app-version" to client.appVersion)

    private suspend fun getSimkl(address: String, token: TrackerToken?, vararg fields: Pair<String, String>) = get(simklAddress(address, *fields), token)

    // WeTrakr

    private suspend fun loadWeTrakr(row: String, page: Int, token: TrackerToken?): DiscoverPage {
        val both = listOf("movies" to "movie", "shows" to "show")
        return when (row) {
            DiscoverRow.WATCHLIST -> {
                val saved = both.flatMap { (type, level) -> items(getWeTrakr("/sync/tracking/planning/$type?limit=100&extended=${level}_level_1", token).json, ::weTrakr) }
                DiscoverPage(saved, saved.size)
            }
            DiscoverRow.UPCOMING -> {
                val today = LocalDate.now()
                val days = getWeTrakr("/calendar/shows?start=$today&end=${today.plusDays(14)}&tz=Europe/Berlin&mode=following", token).json.node("days")
                DiscoverPage(onePerShow(days?.values.orEmpty().flatMap { it.list() }.mapNotNull { entry ->
                    // Die Folge kennt die Nummer der Serie nur neben den Angaben zur Serie.
                    val (show, id) = (entry.node("show") ?: return@mapNotNull null) to (entry.idText("media_id") ?: return@mapNotNull null)
                    weTrakr(JsonObject(show + mapOf("id" to JsonPrimitive(id), "type" to JsonPrimitive("show"))))
                        ?.copy(date = entry.moment("air_datetime") ?: entry.moment("air_date"), episode = episodeName(entry, "season_number", "number"))
                }))
            }
            // Eigene Empfehlungen gibt der Dienst nicht heraus. Ähnliches zu dem, was zuletzt auf die Merkliste kam, trifft es aber gut.
            "passend" -> DiscoverPage(both.flatMap { (type, level) ->
                val newest = items(getWeTrakr("/sync/tracking/planning/$type?limit=1", token).json, ::weTrakr).firstOrNull()
                if (newest == null) emptyList() else items(getWeTrakr("/$type/${newest.id}/similar?limit=12&extended=${level}_level_1", null).json, ::weTrakr)
            })
            else -> {
                val list = row.substringBefore('-')
                val kind = if (row.endsWith("filme")) "movie" else "show"
                val path = mapOf("angesagt" to "trending", "beliebt" to "popular")[list] ?: "planning"
                pages(getWeTrakr("/discover/$path?filter_type=$kind&page=$page&limit=$PAGE&extended=${kind}_level_1", null), page) { entry ->
                    weTrakr(entry)?.copy(
                        note = when (list) {
                            "vorgemerkt" -> entry.number("people_planning").positive()?.let { "${grouped(it)}-mal vorgemerkt" }
                            "angesagt" -> entry.number("people_watched").positive()?.let { "${grouped(it)} Zuschauer" }
                            else -> null
                        },
                    )
                }.copy(total = null)
            }
        }
    }

    private suspend fun getWeTrakr(path: String, token: TrackerToken?) = get("https://api.wetrakr.com$path", token)

    // AniList

    private suspend fun loadAniList(rows: List<DiscoverRow>, page: Int, token: TrackerToken?): Map<String, DiscoverPage> {
        val result = mutableMapOf<String, DiscoverPage>()
        if (token != null && rows.any { it.id == DiscoverRow.WATCHLIST || it.id == DiscoverRow.UPCOMING }) {
            val viewer = client.graphQl("{ Viewer { id } }", token) {}["Viewer"].number("id") ?: throw TrackerException(TrackerFailure.InvalidResponse)
            val lists = client.graphQl(
                "query(\$u:Int){ MediaListCollection(userId:\$u,type:ANIME,status_in:[PLANNING,CURRENT,REPEATING],sort:ADDED_TIME_DESC){ lists { entries { status media { $MEDIA } } } } }", token,
            ) { put("u", viewer) }["MediaListCollection"]["lists"]
            val (planned, active) = lists.list().flatMap { it["entries"].list() }.partition { it.text("status") == "PLANNING" }
            val saved = planned.mapNotNull { aniList(it["media"]) }.distinctBy { it.key }
            result[DiscoverRow.WATCHLIST] = DiscoverPage(saved, saved.size)
            result[DiscoverRow.UPCOMING] = DiscoverPage(onePerShow(active.mapNotNull { entry ->
                val airing = entry["media"].node("nextAiringEpisode") ?: return@mapNotNull null
                aniList(entry["media"])?.copy(date = airing.decimal("airingAt")?.toLong(), episode = "Folge ${airing.number("episode")}")
            }))
        }
        if (token != null && rows.any { it.id == "empfohlen" }) {
            val found = client.graphQl(
                "{ Page(perPage:50){ recommendations(onList:true,sort:RATING_DESC){ media { title { romaji english } } mediaRecommendation { type isAdult mediaListEntry { status } $MEDIA } } } }", token,
            ) {}["Page"]["recommendations"]
            // Was schon auf einer Liste steht, muss niemand mehr empfehlen.
            result["empfohlen"] = DiscoverPage(items(found) { entry ->
                val media = entry["mediaRecommendation"]
                if (media.node("mediaListEntry") != null) null else recommendation(media)?.copy(note = aniListTitle(entry["media"])?.let { "Wegen $it" })
            })
        }
        val open = rows.filter { !it.needsLogin }
        if (open.isEmpty()) return result
        val seasons = seasons(LocalDate.now())
        val parts = open.joinToString(" ") { row ->
            val filter = when (row.id) {
                "season" -> "season:${seasons.first.first},seasonYear:${seasons.first.second},sort:POPULARITY_DESC"
                "naechste" -> "season:${seasons.second.first},seasonYear:${seasons.second.second},sort:POPULARITY_DESC"
                "beste" -> "sort:SCORE_DESC"
                "filme" -> "format:MOVIE,sort:POPULARITY_DESC"
                else -> "sort:TRENDING_DESC"
            }
            "${row.id}: Page(page:\$p,perPage:$PAGE){ pageInfo { hasNextPage } media(type:ANIME,isAdult:false,$filter){ $MEDIA } }"
        }
        val data = client.graphQl("query(\$p:Int){ $parts }") { put("p", page) }
        for (row in open) result[row.id] = aniListPage(data[row.id])
        return result
    }

    // Gemeinsames

    private class Answer(val json: JsonElement?, val total: Int?, val pageCount: Int?)

    private suspend fun get(address: String, token: TrackerToken?): Answer {
        val response = client.http.newCall(client.request(address, token).get().build()).await()
        val (text, status) = response.text() to response.code
        check(status)
        return Answer(TrackerClient.read(text), response.header("X-Pagination-Item-Count")?.toIntOrNull(), response.header("X-Pagination-Page-Count")?.toIntOrNull())
    }

    /** Für Zugaben, ohne die es auch geht. */
    private suspend fun quiet(request: suspend () -> Answer): Answer? = try {
        request()
    } catch (error: CancellationException) {
        throw error
    } catch (_: TrackerException) {
        null
    } catch (_: IOException) {
        null
    }

    private fun pages(answer: Answer, page: Int, read: (JsonElement?) -> DiscoverItem?) = DiscoverPage(items(answer.json, read), answer.total, answer.pageCount != null && page < answer.pageCount)

    companion object {
        private const val PAGE = 40
        private const val MEDIA = "id idMal title { romaji english } coverImage { extraLarge large } bannerImage averageScore episodes duration seasonYear startDate { year } format genres " +
            "description(asHtml:false) trailer { id site } siteUrl nextAiringEpisode { airingAt episode }"

        val services = listOf(TrackerService.Trakt, TrackerService.Simkl, TrackerService.WeTrakr, TrackerService.AniList)

        /** Simkl sucht nur für angemeldete Benutzer. */
        fun searchNeedsLogin(service: TrackerService) = service == TrackerService.Simkl

        /** Simkl verlangt, dass seine Listen den Namen und das Wort „Trending“ oder „Popular“ im Titel tragen. */
        /** Vorsilbe für selbst angelegte Listen. */
        const val OWN_LIST = "eigene-"

        /** Reihen der eigenen Bibliothek. Selbst angelegte Listen kommen mit [ownLists] dazu. */
        fun library(service: TrackerService): List<DiscoverRow> = if (service != TrackerService.Trakt) emptyList() else listOf(
            DiscoverRow(DiscoverRow.WATCHLIST, "Merkliste", true, false), DiscoverRow("sammlung-filme", "Deine Filme", true, false, true), DiscoverRow("sammlung-serien", "Deine Serien", true, false, false),
            DiscoverRow("gesehen-filme", "Gesehene Filme", true, false, true), DiscoverRow("gesehen-serien", "Gesehene Serien", true, false, false),
            DiscoverRow("bewertet-filme", "Bewertete Filme", true, false, true), DiscoverRow("bewertet-serien", "Bewertete Serien", true, false, false),
        )

        fun rows(service: TrackerService): List<DiscoverRow> {
            val watchlist = DiscoverRow(DiscoverRow.WATCHLIST, "Merkliste", true, false)
            val upcoming = DiscoverRow(DiscoverRow.UPCOMING, "Demnächst", true, false, false)
            fun movies(id: String, title: String) = DiscoverRow("$id-filme", title, isMovies = true)
            fun shows(id: String, title: String) = DiscoverRow("$id-serien", title, isMovies = false)
            return when (service) {
                TrackerService.Trakt -> listOf(
                    watchlist, upcoming, movies("empfohlen", "Empfohlene Filme").copy(needsLogin = true, hasMore = false), shows("empfohlen", "Empfohlene Serien").copy(needsLogin = true, hasMore = false),
                    movies("angesagt", "Angesagte Filme"), shows("angesagt", "Angesagte Serien"), movies("beliebt", "Beliebte Filme"), shows("beliebt", "Beliebte Serien"),
                    movies("erwartet", "Heiß erwartete Filme"), shows("erwartet", "Heiß erwartete Serien"), DiscoverRow("kino", "An der Kinokasse", hasMore = false, isMovies = true),
                )
                TrackerService.Simkl -> listOf(
                    watchlist, movies("heute", "Simkl Trending: Filme"), shows("heute", "Simkl Trending: Serien"), DiscoverRow("heute-anime", "Simkl Trending: Anime", isMovies = false),
                    movies("monat", "Simkl Popular: Filme des Monats"), shows("monat", "Simkl Popular: Serien des Monats"), DiscoverRow("monat-anime", "Simkl Popular: Anime des Monats", isMovies = false),
                    DiscoverRow("heimkino", "Neu fürs Heimkino", isMovies = true),
                )
                TrackerService.WeTrakr -> listOf(
                    watchlist, upcoming, DiscoverRow("passend", "Passend zu deiner Merkliste", true, false), movies("angesagt", "Angesagte Filme"), shows("angesagt", "Angesagte Serien"),
                    movies("beliebt", "Beliebte Filme"), shows("beliebt", "Beliebte Serien"), movies("vorgemerkt", "Oft vorgemerkte Filme"), shows("vorgemerkt", "Oft vorgemerkte Serien"),
                )
                TrackerService.AniList -> listOf(
                    watchlist, upcoming.copy(isMovies = null), DiscoverRow("empfohlen", "Empfohlen für dich", true, false), DiscoverRow("angesagt", "Gerade angesagt"),
                    DiscoverRow("season", "Beliebt in dieser Season"), DiscoverRow("naechste", "Nächste Season"), DiscoverRow("beste", "Bestbewertet"), DiscoverRow("filme", "Anime-Filme", isMovies = true),
                )
                TrackerService.MyAnimeList -> emptyList()
            }
        }

        /** Diese Dienste merken sich, wo man aufgehört hat. */
        fun keepsPosition(service: TrackerService) = service in setOf(TrackerService.Trakt, TrackerService.Simkl, TrackerService.WeTrakr)

        internal fun pausedTrakt(entry: JsonElement?): PausedTitle? = trakt(entry)?.let { pausedTitle(it, entry["episode"], "season", "number", entry, "progress", "paused_at") }

        internal fun pausedSimkl(entry: JsonElement?): PausedTitle? {
            val (media, kind) = entry.node("movie")?.let { it to DiscoverKind.Movie } ?: entry.node("anime")?.let { it to DiscoverKind.Anime } ?: (entry.node("show") to DiscoverKind.Show)
            val (item, episode) = (simkl(media, kind) ?: return null) to entry["episode"]
            // Simkl zählt Anime ohne Staffeln. Jellyfin zählt wie TVDB, und diese Nummern nennt Simkl daneben.
            return if (episode.number("tvdb_number") != null) pausedTitle(item, episode, "tvdb_season", "tvdb_number", entry, "progress", "paused_at")
            else pausedTitle(item, episode, "season", "number", entry, "progress", "paused_at")
        }

        internal fun pausedWeTrakr(entry: JsonElement?): PausedTitle? {
            val show = entry.node("show")
            // Bei Folgen steht die Serie nur mit Titel und Kennungen dabei, ohne zu sagen, dass es eine ist.
            if (show != null) return weTrakr(JsonObject(show + ("type" to JsonPrimitive("show"))))
                ?.let { pausedTitle(it, entry, "season_number", "number", entry["playback"], "progress_percent", "tracked_at") }
            return weTrakr(entry)?.takeIf { it.isMovie }?.let { pausedTitle(it, null, "", "", entry["playback"], "progress_percent", "tracked_at") }
        }

        private fun pausedTitle(item: DiscoverItem, episode: JsonElement?, season: String, number: String, state: JsonElement?, progress: String, time: String): PausedTitle? {
            val (percent, at) = (state.decimal(progress) ?: return null) to (serverTime(state.text(time))?.toEpochMilli() ?: return null)
            if (item.isMovie) return PausedTitle(item, null, null, percent, at)
            return episode.number(number)?.let { PausedTitle(item, episode.number(season) ?: 1, it, percent, at) }
        }

        internal fun check(status: Int) {
            if (status in 200..299 || status == 409) return
            throw when (status) {
                401 -> TrackerException(TrackerFailure.SignedOut)
                404 -> TrackerException(TrackerFailure.UnknownTitle)
                420, 426 -> TrackerException(TrackerFailure.ListFull)
                429 -> TrackerException(TrackerFailure.Busy)
                else -> TrackerException(TrackerFailure.Http, status)
            }
        }

        /** @param entry Der Titel selbst oder ein Eintrag, der ihn unter "movie" oder "show" enthält. */
        internal fun trakt(entry: JsonElement?, kind: DiscoverKind = DiscoverKind.Movie): DiscoverItem? {
            val media = entry.node("movie") ?: entry.node("show") ?: entry
            val type = if (entry.node("movie") != null) DiscoverKind.Movie else if (entry.node("show") != null) DiscoverKind.Show else kind
            val ids = media.node("ids")
            val (id, title) = (ids.idText("trakt") ?: return null) to (media.text("title") ?: return null)
            fun image(name: String) = (media["images"][name].list().firstOrNull() as? JsonPrimitive)?.contentOrNull.filled()?.let { if (it.startsWith("http")) it else "https://$it" }
            return DiscoverItem(
                TrackerService.Trakt, id, type, title, other(media.text("original_title"), title), media.number("year"), image("poster"), image("fanart"), score(media.decimal("rating")),
                media.number("runtime").positive(), media.number("aired_episodes").positive(), media.text("overview"), genreNames(media), media.text("trailer"),
                "https://trakt.tv/${if (type == DiscoverKind.Movie) "movies" else "shows"}/${ids.text("slug") ?: id}", ids = knownIds(ids),
                note = entry.number("watchers")?.let { "${grouped(it)} schauen gerade" } ?: entry.number("list_count")?.let { "Auf ${grouped(it)} Listen" },
            )
        }

        /** @param kind null: steht beim Eintrag selbst. */
        internal fun simkl(entry: JsonElement?, kind: DiscoverKind?): DiscoverItem? {
            val ids = entry.node("ids")
            val (id, title) = (ids.idText("simkl_id") ?: ids.idText("simkl") ?: return null) to (entry.text("title") ?: return null)
            val genres = entry["genres"].list().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
            // Titel für Erwachsene haben in Vorschlägen nichts verloren.
            if (genres.any { it == "Hentai" || it == "Erotica" }) return null
            val type = kind ?: when (entry.text("endpoint_type") ?: entry.text("type")) {
                "movies", "movie" -> DiscoverKind.Movie
                "anime" -> DiscoverKind.Anime
                else -> DiscoverKind.Show
            }
            val folder = when (type) {
                DiscoverKind.Movie -> "movies"
                DiscoverKind.Anime -> "anime"
                DiscoverKind.Show -> "tv"
            }
            val release = entry.text("release_date").orEmpty()
            val trailer = entry.text("trailer").filled() ?: entry["trailers"].list().firstNotNullOfOrNull { it.text("youtube").filled() }
            return DiscoverItem(
                TrackerService.Simkl, id, type, entry.text("title_en").filled() ?: title, other(entry.text("title_romaji"), title),
                entry.number("year") ?: (if ('/' in release) release.takeLast(4) else release.take(4)).toIntOrNull(),
                entry.text("poster").filled()?.let { "https://wsrv.nl/?url=https://simkl.in/posters/${it}_m.webp&q=90" },
                entry.text("fanart").filled()?.let { "https://wsrv.nl/?url=https://simkl.in/fanart/${it}_medium.webp&q=90" },
                listOf("imdb", "simkl", "mal").firstNotNullOfOrNull { score(entry["ratings"][it].decimal("rating")) },
                entry.number("runtime").positive() ?: minutes(entry.text("runtime")),
                if (type == DiscoverKind.Movie) null else (entry.number("total_episodes") ?: entry.number("ep_count")).positive(),
                entry.text("overview"), genres.map(::genreName).distinct(), trailer?.let { "https://www.youtube.com/watch?v=$it" },
                "https://simkl.com/$folder/$id/${ids.text("slug").orEmpty()}".trimEnd('/'), ids = knownIds(ids),
            )
        }

        internal fun weTrakr(entry: JsonElement?): DiscoverItem? {
            val media = entry.node("movie") ?: entry.node("show") ?: entry.node("media") ?: entry
            val (id, title) = (media.idText("id") ?: return null) to (media.text("title") ?: return null)
            if (media.isTrue("adult")) return null
            val type = media.text("type")
            val kind = if (type == "movie" || type == null && media.text("release_date") != null) DiscoverKind.Movie else DiscoverKind.Show
            val trailer = media["videos"].list().filter { it.text("site") == "YouTube" && it.text("type") == "Trailer" }.sortedByDescending { it.text("iso_639_1") == "de" }
                .firstNotNullOfOrNull { it.text("key").filled() }
            return DiscoverItem(
                TrackerService.WeTrakr, id, kind, title, other(media.text("original_title"), title), (media.text("release_date") ?: media.text("first_air_date"))?.take(4)?.toIntOrNull(),
                media.text("poster_path").filled()?.let { "https://image.tmdb.org/t/p/w342$it" }, media.text("backdrop_path").filled()?.let { "https://image.tmdb.org/t/p/w1280$it" },
                score(media.decimal("rating")), media.number("runtime").positive() ?: (media["episode_run_time"].list().firstOrNull() as? JsonPrimitive)?.doubleOrNull?.toInt().positive(),
                media.number("number_of_episodes").positive(), media.text("overview"), genreNames(media), trailer?.let { "https://www.youtube.com/watch?v=$it" },
                "https://wetrakr.com/${if (kind == DiscoverKind.Movie) "movie" else "show"}/$id", ids = knownIds(media.node("ids")),
            )
        }

        private fun aniListTitle(media: JsonElement?) = media["title"].text("english").filled() ?: media["title"].text("romaji").filled()

        internal fun aniList(media: JsonElement?): DiscoverItem? {
            val (id, title) = (media.idText("id") ?: return null) to (aniListTitle(media) ?: return null)
            val isMovie = media.text("format") == "MOVIE"
            val trailer = media["trailer"].text("id")?.let { key ->
                when (media["trailer"].text("site")) {
                    "youtube" -> "https://www.youtube.com/watch?v=$key"
                    "dailymotion" -> "https://www.dailymotion.com/video/$key"
                    else -> null
                }
            }
            return DiscoverItem(
                TrackerService.AniList, id, if (isMovie) DiscoverKind.Movie else DiscoverKind.Anime, title, other(media["title"].text("romaji"), title),
                media.number("seasonYear") ?: media["startDate"].number("year"), media["coverImage"].text("extraLarge") ?: media["coverImage"].text("large"), media.text("bannerImage"),
                score(media.decimal("averageScore")?.let { it / 10 }), media.number("duration").positive(), if (isMovie) null else media.number("episodes").positive(), plainText(media.text("description")),
                genreNames(media), trailer, media.text("siteUrl"), ids = mapOf("anilist" to id) + (media.idText("idMal")?.let { mapOf("mal" to it) }.orEmpty()),
            )
        }

        private fun recommendation(media: JsonElement?) = if (media.text("type") != "ANIME" || media.isTrue("isAdult")) null else aniList(media)

        /** Die Gesamtzahl stimmt bei AniList nicht, das sagt der Dienst selbst. */
        private fun aniListPage(page: JsonElement?) = DiscoverPage(items(page["media"], ::aniList), null, page["pageInfo"].isTrue("hasNextPage"))

        /** Diese und die nächste Season. Der Winter gehört bei AniList zum neuen Jahr. */
        internal fun seasons(today: LocalDate): Pair<Pair<String, Int>, Pair<String, Int>> {
            val names = listOf("WINTER", "SPRING", "SUMMER", "FALL")
            // Der Dezember zählt schon zum Winter.
            val index = if (today.monthValue == 12) 4 else (today.monthValue - 1) / 3
            return (names[index % 4] to today.year + index / 4) to (names[(index + 1) % 4] to today.year + (index + 1) / 4)
        }

        /** „1h 45m“ oder „55m“ in Minuten. */
        internal fun minutes(text: String?): Int? {
            fun part(unit: String) = Regex("(\\d+)\\s*$unit").find(text.orEmpty())?.groupValues?.get(1)?.toIntOrNull() ?: 0
            return (part("h") * 60 + part("m")).positive()
        }

        /** AniList mischt trotz Bitte um reinen Text einzelne HTML-Zeichen in die Beschreibung. */
        internal fun plainText(text: String?): String? {
            val plain = (text ?: return null).replace(Regex("\\s*<br\\s*/?>\\s*"), "\n").replace(Regex("<[^>]+>"), "")
            return Regex("&(#x?[0-9a-fA-F]+|[a-zA-Z]+);").replace(plain) { match ->
                val name = match.groupValues[1]
                val code = if (name.startsWith("#x")) name.drop(2).toIntOrNull(16) else if (name.startsWith("#")) name.drop(1).toIntOrNull() else null
                if (code != null && Character.isValidCodePoint(code)) String(Character.toChars(code)) else entities[name] ?: match.value
            }.replace(Regex("\n{3,}"), "\n\n").trim()
        }

        private val entities = mapOf(
            "amp" to "&", "lt" to "<", "gt" to ">", "quot" to "\"", "apos" to "'", "nbsp" to " ", "mdash" to "—", "ndash" to "–", "hellip" to "…", "rsquo" to "’", "lsquo" to "‘", "rdquo" to "”",
            "ldquo" to "“", "eacute" to "é", "uuml" to "ü", "ouml" to "ö", "auml" to "ä", "szlig" to "ß",
        )

        private val german = mapOf(
            "action" to "Action", "adventure" to "Abenteuer", "animation" to "Animation", "children" to "Kinder", "comedy" to "Komödie", "crime" to "Krimi", "documentary" to "Dokumentation",
            "family" to "Familie", "fantasy" to "Fantasy", "history" to "Historie", "holiday" to "Feiertage", "music" to "Musik", "mystery" to "Mystery", "romance" to "Romantik",
            "science-fiction" to "Science-Fiction", "sci-fi" to "Science-Fiction", "sci-fi-fantasy" to "Sci-Fi & Fantasy", "action-adventure" to "Action & Abenteuer", "war-politics" to "Krieg & Politik",
            "slice-of-life" to "Alltag", "sports" to "Sport", "supernatural" to "Übernatürliches", "superhero" to "Superhelden", "suspense" to "Spannung", "psychological" to "Psychologisch",
            "war" to "Krieg", "biography" to "Biografie", "short" to "Kurzfilm", "special-interest" to "Spezialthema", "news" to "Nachrichten", "talk-show" to "Talkshow", "game-show" to "Spielshow",
        )

        /** Deutscher Name eines Genres, sonst der des Dienstes mit großem Anfangsbuchstaben. */
        internal fun genreName(genre: String): String =
            german[genre.lowercase().replace(Regex("[^a-z0-9]+"), "-").trim('-')] ?: genre.replaceFirstChar(Char::uppercase).replace('-', ' ')

        private fun genreNames(media: JsonElement?) = media["genres"].list().mapNotNull { (it as? JsonPrimitive)?.contentOrNull.filled() }.map(::genreName).distinct()

        private fun items(list: JsonElement?, read: (JsonElement?) -> DiscoverItem?) = list.list().mapNotNull(read).distinctBy { it.key }

        /** Im Kalender steht jede Serie nur mit ihrer nächsten Folge. */
        private fun onePerShow(items: List<DiscoverItem>) = items.filter { it.date != null }.sortedBy { it.date }.distinctBy { it.key }

        private fun episodeName(node: JsonElement?, season: String, number: String) = node.number(number)?.let { "S${node.number(season) ?: 1} E$it" }
        private fun knownIds(ids: JsonElement?) = listOf("imdb", "tmdb", "tvdb", "anilist", "mal").mapNotNull { name -> ids.idText(name)?.let { name to it } }.toMap()
        private fun grouped(number: Int) = "%,d".format(Locale.GERMANY, number)
        private fun score(rating: Double?) = rating?.takeIf { it > 0 }?.let { (it * 10).roundToInt() / 10.0 }
        private fun other(other: String?, title: String) = other.filled()?.takeIf { it != title }
        private fun Int?.positive() = this?.takeIf { it > 0 }
        private fun String?.filled() = this?.takeIf { it.isNotBlank() }

        // Lesen aus JSON. Fehlt etwas oder ist es anders als gedacht, kommt null heraus.

        private operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.get(name)
        private fun JsonElement?.node(name: String): JsonObject? = this[name] as? JsonObject
        private fun JsonElement?.list(): List<JsonElement> = (this as? JsonArray).orEmpty()
        private fun JsonElement?.text(name: String): String? = (this[name] as? JsonPrimitive)?.takeIf { it.isString }?.content
        private fun JsonElement?.decimal(name: String): Double? = (this[name] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
        private fun JsonElement?.number(name: String): Int? = decimal(name)?.toInt()
        private fun JsonElement?.isTrue(name: String): Boolean = (this[name] as? JsonPrimitive)?.booleanOrNull == true

        /** Kennungen kommen je nach Dienst als Zahl oder als Text. */
        private fun JsonElement?.idText(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull.filled()
        private fun JsonElement?.moment(name: String): Long? = text(name)?.let { text ->
            try {
                if (text.length == 10) LocalDate.parse(text).atStartOfDay(ZoneOffset.UTC).toEpochSecond() else if (text.endsWith("Z")) Instant.parse(text).epochSecond else OffsetDateTime.parse(text).toEpochSecond()
            } catch (_: DateTimeParseException) {
                null
            }
        }
    }
}

/** Erkennt Titel eines Dienstes auf dem eigenen Server wieder, erst an den Kennungen, sonst an Name und Jahr. */
class TitleMatcher(titles: List<JellyfinItem>) {
    private val ids = HashMap<String, JellyfinItem>()
    private val names = HashMap<String, MutableList<JellyfinItem>>()

    init {
        for (item in titles) {
            val isMovie = item.kind == ItemKind.Movie
            for ((name, id) in item.providerIds.orEmpty()) {
                val database = database(name)
                if (database != null && !id.isNullOrEmpty() && "$database-$isMovie-$id" !in ids) ids["$database-$isMovie-$id"] = item
            }
            names.getOrPut("$isMovie-${AnimeMatcher.normalized(item.title)}") { mutableListOf() } += item
        }
    }

    fun find(item: DiscoverItem): JellyfinItem? {
        item.ids.firstNotNullOfOrNull { (name, id) -> ids["$name-${item.isMovie}-$id"] }?.let { return it }
        for (title in listOfNotNull(item.title, item.otherTitle)) {
            val series = if (item.isMovie) title else seriesTitle(title)
            // Spätere Staffeln sind bei Anime-Diensten eigene Einträge mit eigenem Jahr, auf dem Server gehören sie zur selben Serie.
            val isLaterSeason = series != title
            names["${item.isMovie}-${AnimeMatcher.normalized(series)}"]?.firstOrNull { known ->
                val (year, wanted) = known.productionYear to item.year
                isLaterSeason || year == null || wanted == null || abs(year - wanted) <= 1
            }?.let { return it }
        }
        return null
    }

    companion object {
        private fun database(name: String) = when (val known = name.lowercase()) {
            "imdb", "tmdb", "tvdb", "anilist", "mal" -> known
            "myanimelist" -> "mal"
            else -> null
        }

        private val laterSeason = Regex(
            "[\\s:,\\-–]*\\b(the\\s+)?(final\\s+season|season\\s+\\d+|\\d+(st|nd|rd|th)\\s+season|(first|second|third|fourth|fifth)\\s+season|part\\s+\\d+|cour\\s+\\d+)\\b.*$", RegexOption.IGNORE_CASE,
        )

        /** Name der Serie ohne Angaben wie „Season 2“, „2nd Season“, „Part 2“ oder „II“. */
        fun seriesTitle(title: String): String = title.replace(laterSeason, "").replace(Regex("\\s+(II|III|IV|V|VI)$"), "").trim().ifEmpty { title }
    }
}
