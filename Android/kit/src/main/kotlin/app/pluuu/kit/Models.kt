package app.pluuu.kit

import java.time.Instant
import java.time.OffsetDateTime
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy

/** Jellyfin schreibt JSON-Schlüssel groß ("RunTimeTicks"). */
val JellyfinJson = Json {
    ignoreUnknownKeys = true
    isLenient = true
    explicitNulls = false
    coerceInputValues = true
    namingStrategy = JsonNamingStrategy { _, _, name -> name.replaceFirstChar(Char::uppercaseChar) }
}

// Server und Anmeldung

@Serializable
data class PublicSystemInfo(val id: String? = null, val serverName: String? = null, val version: String? = null, val productName: String? = null)

@Serializable
data class QuickConnectState(val secret: String, val code: String, val authenticated: Boolean = false)

@Serializable
data class Credentials(val userId: String, val userName: String, val accessToken: String) {
    /** Das Token landet nie versehentlich in einem Protokoll. */
    override fun toString() = "Credentials($userName)"
}

@Serializable
internal data class AuthenticationResult(val user: UserInfo, val accessToken: String) {
    @Serializable
    data class UserInfo(val id: String, val name: String? = null)
}

// Mediathek

enum class ItemKind { Movie, Series, Season, Episode, Video, Channel, Collection, Other }

@Serializable
data class UserData(
    val playbackPositionTicks: Long? = null, val playedPercentage: Double? = null, val played: Boolean? = null, val unplayedItemCount: Int? = null,
    /** Wann zuletzt geschaut, zum Vergleich mit dem Stand anderer Dienste. */
    val lastPlayedDate: String? = null,
    val isFavorite: Boolean? = null,
) {
    /** Millisekunden seit 1970. */
    val lastPlayedAt: Long? get() = serverTime(lastPlayedDate)?.toEpochMilli()
}

/** Zeitangabe des Servers. Sie kommt mit sieben Nachkommastellen, die Java nicht liest. */
internal fun serverTime(text: String?): Instant? = text?.replace(Regex("\\.[0-9]+"), "")?.let { plain ->
    runCatching { OffsetDateTime.parse(plain).toInstant() }.recoverCatching { Instant.parse(plain + "Z") }.getOrNull()
}

@Serializable
data class JellyfinItem(
    val id: String,
    val name: String? = null,
    val type: String? = null,
    val collectionType: String? = null,
    /** Bei Wiedergabelisten: „Video“ oder „Audio“. */
    val mediaType: String? = null,
    /** Titel in der Sprache des Landes, aus dem der Film kommt. */
    val originalTitle: String? = null,
    val overview: String? = null,
    val genres: List<String>? = null,
    val tags: List<String>? = null,
    val productionYear: Int? = null,
    val officialRating: String? = null,
    val communityRating: Double? = null,
    val runTimeTicks: Long? = null,
    val indexNumber: Int? = null,
    val parentIndexNumber: Int? = null,
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonId: String? = null,
    val imageTags: Map<String, String>? = null,
    val backdropImageTags: List<String>? = null,
    val parentBackdropItemId: String? = null,
    val parentBackdropImageTags: List<String>? = null,
    val seriesPrimaryImageTag: String? = null,
    val userData: UserData? = null,
    val mediaSources: List<JellyfinMediaSource>? = null,
    val people: List<JellyfinPerson>? = null,
    val chapters: List<JellyfinChapter>? = null,
    /** Nur beim laufenden Titel eines anderen Geräts: die Spuren der Quelle, die dort läuft. */
    val mediaStreams: List<JellyfinStream>? = null,
    /** Kennungen bei Datenbanken wie IMDb und TMDB. Der Name der Datenbank ist der Schlüssel. */
    val providerIds: Map<String, String?>? = null,
    /** Nur bei Sendern: Programmplatz und laufende Sendung. */
    val channelNumber: String? = null,
    val currentProgram: LiveProgram? = null,
    /** Vorschaubilder zum Spulen, je Quelle und Breite. */
    val trickplay: Map<String, Map<String, TrickplayInfo>>? = null,
    /** Trailer im Internet, meistens bei YouTube. */
    val remoteTrailers: List<RemoteTrailer>? = null,
) {
    val title: String get() = name ?: "Ohne Titel"

    val kind: ItemKind
        get() = when (type) {
            "Movie" -> ItemKind.Movie
            "Series" -> ItemKind.Series
            "Season" -> ItemKind.Season
            "Episode" -> ItemKind.Episode
            "Video", "MusicVideo", "Trailer", "Recording" -> ItemKind.Video
            "TvChannel", "LiveTvChannel" -> ItemKind.Channel
            "CollectionFolder", "UserView", "Folder", "BoxSet", "Playlist" -> ItemKind.Collection
            else -> ItemKind.Other
        }

    val isPlayable: Boolean get() = kind in setOf(ItemKind.Movie, ItemKind.Episode, ItemKind.Video, ItemKind.Channel)
    val runtimeSeconds: Double? get() = runTimeTicks?.let(Ticks::seconds)
    val resumeSeconds: Double get() = Ticks.seconds(userData?.playbackPositionTicks ?: 0)
    val isPlayed: Boolean get() = userData?.played == true
    val isFavorite: Boolean get() = userData?.isFavorite == true
    val isPlaylist: Boolean get() = type == "Playlist"

    /** Sammlungen und Wiedergabelisten spielt man als Ganzes, Mediatheken nicht. */
    val isList: Boolean get() = isPlaylist || type == "BoxSet"

    /** Was sich als gesehen markieren lässt. */
    val canBePlayed: Boolean get() = kind in setOf(ItemKind.Movie, ItemKind.Episode, ItemKind.Video, ItemKind.Series, ItemKind.Season)

    /** Anime erkennt man je nach Datenbank des Servers am Genre, am Schlagwort oder an der Herkunft der Daten. */
    val isAnime: Boolean
        get() = (genres.orEmpty() + tags.orEmpty()).any { it.contains("anime", ignoreCase = true) } ||
            providerIds.orEmpty().any { (name, id) -> !id.isNullOrEmpty() && name.lowercase() in setOf("anilist", "anidb", "myanimelist") }

    /** Nichts spricht dagegen: Das Genre fehlt oder heißt nur „Animation“. Dann hilft eine Nachfrage bei AniList. */
    val couldBeAnime: Boolean
        get() = isAnime || (kind == ItemKind.Movie || kind == ItemKind.Series) &&
            (genres.isNullOrEmpty() || genres.any { it.contains("anim", ignoreCase = true) || it.contains("zeichentrick", ignoreCase = true) })

    /** Derselbe Titel, als Anime gekennzeichnet. */
    fun asAnime(): JellyfinItem = if (isAnime) this else copy(tags = tags.orEmpty() + "Anime")

    /** "S2 E5" für Episoden, sonst null. */
    val episodeLabel: String?
        get() = if (kind != ItemKind.Episode || indexNumber == null) null else parentIndexNumber?.let { "S$it E$indexNumber" } ?: "E$indexNumber"

    /** Musik, Bücher und Live-TV zeigt die App nicht an. Gemischte Mediatheken haben keinen Typ. */
    val isVideoLibrary: Boolean
        get() = collectionType.orEmpty() in setOf("", "unknown", "movies", "tvshows", "homevideos", "musicvideos", "boxsets", "folders")

    fun imageTag(name: String): String? = imageTags?.get(name)
}

@Serializable
data class JellyfinPerson(val id: String, val name: String? = null, val role: String? = null, val type: String? = null, val primaryImageTag: String? = null) {
    val isActor: Boolean get() = type == "Actor" || type == "GuestStar"
}

/** Eine Sendung im Fernsehprogramm. */
@Serializable
data class LiveProgram(
    val id: String = "", val name: String? = null, val episodeTitle: String? = null, val overview: String? = null, val startDate: String? = null, val endDate: String? = null,
    val channelId: String? = null, val imageTags: Map<String, String>? = null, val isSeries: Boolean? = null,
) {
    val title: String get() = name ?: "Ohne Titel"
    val start: Instant? get() = serverTime(startDate)
    val end: Instant? get() = serverTime(endDate)

    /** Wie viel der Sendung zu einem Zeitpunkt schon vorbei ist, von 0 bis 1. */
    fun progress(now: Instant): Double? {
        val (start, end) = (start ?: return null) to (end ?: return null)
        val length = (end.toEpochMilli() - start.toEpochMilli()).toDouble()
        return if (length <= 0) null else ((now.toEpochMilli() - start.toEpochMilli()) / length).coerceIn(0.0, 1.0)
    }
}

@Serializable
data class ItemsPage(val items: List<JellyfinItem> = emptyList(), val totalRecordCount: Int? = null)

// Medien

@Serializable
data class JellyfinMediaSource(
    val id: String? = null,
    val name: String? = null,
    val container: String? = null,
    @SerialName("ETag") val eTag: String? = null,
    val path: String? = null,
    val protocol: String? = null,
    val isRemote: Boolean? = null,
    val requiredHttpHeaders: Map<String, String?>? = null,
    val runTimeTicks: Long? = null,
    val size: Long? = null,
    val bitrate: Int? = null,
    val supportsDirectPlay: Boolean? = null,
    val supportsTranscoding: Boolean? = null,
    val transcodingUrl: String? = null,
    /** Gesetzt, wenn der Server einen Sender geöffnet hat. */
    val liveStreamId: String? = null,
    val isInfiniteStream: Boolean? = null,
    val mediaStreams: List<JellyfinStream>? = null,
    /** Gesetzt, wenn die Datei zu einem anderen Eintrag desselben Titels gehört. Abgespielt wird dann dieser. */
    @Transient val owner: JellyfinItem? = null,
) {
    val isLive: Boolean get() = liveStreamId != null || isInfiniteStream == true

    /** Eine Quelle im Netz, die der Server noch nie geöffnet hat. Vorschläge prüft er erst dann, und das kann dauern. */
    val isUnchecked: Boolean get() = !isLive && videoStream == null && (protocol == "Http" || path?.startsWith("http", ignoreCase = true) == true)
    val videoStream: JellyfinStream? get() = mediaStreams?.firstOrNull { it.type == "Video" }
    val audioStreams: List<JellyfinStream> get() = mediaStreams.orEmpty().filter { it.type == "Audio" }
    val subtitleStreams: List<JellyfinStream> get() = mediaStreams.orEmpty().filter { it.type == "Subtitle" }
    /** Datenrate der ganzen Datei in Bit je Sekunde. Nennt der Server sie nicht, ergibt sie sich aus Größe und Länge. */
    val totalBitrate: Double?
        get() = bitrate?.takeIf { it > 0 }?.toDouble() ?: size?.takeIf { it > 0 }?.let { size -> runTimeTicks?.let(Ticks::seconds)?.takeIf { it > 0 }?.let { size * 8 / it } }
    internal val mainAudio: JellyfinStream? get() = audioStreams.firstOrNull { it.isDefault == true } ?: audioStreams.firstOrNull()
}

@Serializable
data class JellyfinStream(
    val index: Int? = null,
    val type: String? = null,
    val codec: String? = null,
    val profile: String? = null,
    val language: String? = null,
    val title: String? = null,
    val displayTitle: String? = null,
    val isDefault: Boolean? = null,
    val isForced: Boolean? = null,
    val isHearingImpaired: Boolean? = null,
    val isExternal: Boolean? = null,
    val deliveryMethod: String? = null,
    val deliveryUrl: String? = null,
    val width: Int? = null,
    val height: Int? = null,
    val channels: Int? = null,
    val videoRangeType: String? = null,
    val audioSpatialFormat: String? = null,
    val bitRate: Int? = null,
    val bitDepth: Int? = null,
    val averageFrameRate: Double? = null,
)

@Serializable
internal data class PlaybackInfoResponse(val mediaSources: List<JellyfinMediaSource>? = null, val playSessionId: String? = null, val errorCode: String? = null)

/** Jellyfin rechnet Zeiten in Ticks zu 100 Nanosekunden. */
object Ticks {
    fun seconds(ticks: Long): Double = ticks / 10_000_000.0
    fun from(seconds: Double): Long = if (seconds.isFinite() && seconds > 0) (seconds * 10_000_000).toLong() else 0
}
