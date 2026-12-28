package app.pluuu.player.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.session.MediaSession
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.JellyfinMediaSource
import app.pluuu.kit.LosslessAudio
import app.pluuu.kit.MediaBadges
import app.pluuu.kit.PlaybackPlan
import app.pluuu.kit.SharedHttp
import app.pluuu.kit.StreamCandidate
import app.pluuu.kit.StreamMethod
import app.pluuu.kit.StreamProbe
import app.pluuu.kit.Ticks
import app.pluuu.kit.TrackingEvent
import app.pluuu.kit.TranscodeSelection
import app.pluuu.kit.VersionInfo
import app.pluuu.kit.playbackPlan
import app.pluuu.kit.reportProgress
import app.pluuu.kit.reportStart
import app.pluuu.kit.reportStop
import app.pluuu.player.BuildConfig
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Formats
import app.pluuu.player.core.attempt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Eine Ton- oder Untertitelspur, wie der Player sie in der Datei findet. */
@OptIn(UnstableApi::class)
class PlayerTrack(internal val group: Tracks.Group, private val index: Int) {
    private val format: Format = group.getTrackFormat(index)
    val isAudio = group.type == C.TRACK_TYPE_AUDIO
    val isSelected = group.isTrackSelected(index)
    val isSupported = group.isTrackSupported(index)
    internal val selection get() = TrackSelectionOverride(group.mediaTrackGroup, index)

    private val codec: String = when (format.sampleMimeType) {
        MimeTypes.AUDIO_TRUEHD -> "truehd"
        MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_E_AC3_JOC -> "eac3"
        MimeTypes.AUDIO_AC3 -> "ac3"
        MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_DTS_HD, MimeTypes.AUDIO_DTS_EXPRESS, MimeTypes.AUDIO_DTS_X -> "dts"
        MimeTypes.AUDIO_AAC -> "aac"
        MimeTypes.AUDIO_RAW -> "pcm_"
        else -> format.sampleMimeType?.substringAfter('/')?.removePrefix("x-").orEmpty()
    }
    private val profile = if (format.sampleMimeType == MimeTypes.AUDIO_DTS_HD) "DTS-HD" else null

    val formatName: String
        get() = if (isAudio) MediaBadges.audioName(codec, profile, format.sampleMimeType == MimeTypes.AUDIO_E_AC3_JOC, format.sampleMimeType == MimeTypes.AUDIO_DTS_X) else subtitleName

    private val subtitleName: String
        get() {
            val type = format.codecs?.takeIf { format.sampleMimeType == MimeTypes.APPLICATION_MEDIA3_CUES } ?: format.sampleMimeType.orEmpty()
            return when (type) {
                MimeTypes.APPLICATION_SUBRIP -> "SRT"
                MimeTypes.TEXT_SSA -> "ASS"
                MimeTypes.TEXT_VTT, MimeTypes.APPLICATION_MP4VTT -> "VTT"
                MimeTypes.APPLICATION_PGS -> "PGS"
                MimeTypes.APPLICATION_VOBSUB -> "DVD"
                MimeTypes.APPLICATION_DVBSUBS -> "DVB"
                MimeTypes.APPLICATION_TTML -> "TTML"
                else -> ""
            }
        }

    val title: String
        get() {
            val language = Formats.language(format.language) ?: format.label ?: "Unbekannt"
            return listOfNotNull(
                language, formatName.ifEmpty { null }, if (isAudio) MediaBadges.channelLayout(format.channelCount) else null,
                if (isAudio && LosslessAudio.isLossless(codec, profile)) "Lossless" else null, if (format.selectionFlags and C.SELECTION_FLAG_FORCED != 0) "Erzwungen" else null,
                if (format.roleFlags and C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND != 0) "Für Hörgeschädigte" else null,
                // Der Name aus der Datei hilft, wenn es mehrere Spuren in derselben Sprache gibt.
                format.label?.takeIf { it != language && it.length < 60 }, if (!isSupported) "geht auf diesem Gerät nicht" else null,
            ).joinToString(" · ")
        }
}

/** Verbindet Jellyfin mit dem Player: startet Titel, meldet den Fortschritt und räumt auf. Läuft auf dem Thread der Oberfläche. */
@OptIn(UnstableApi::class)
class PlaybackController(private val context: Context, private val app: AppModel) {
    var player by mutableStateOf<ExoPlayer?>(null)
        private set
    var item by mutableStateOf<JellyfinItem?>(null)
        private set
    var plan by mutableStateOf<PlaybackPlan?>(null)
        private set

    /** Der Weg, über den der Film gerade läuft. */
    var active by mutableStateOf<StreamCandidate?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set

    /** Kurzer Hinweis über dem Bild, zum Beispiel wenn Spulen nicht geht. */
    var notice by mutableStateOf<String?>(null)
        private set
    var isFinished by mutableStateOf(false)
        private set
    var isPaused by mutableStateOf(false)
        private set
    var hasPicture by mutableStateOf(false)
        private set
    var isBuffering by mutableStateOf(false)
        private set
    var position by mutableDoubleStateOf(0.0)
        private set
    var buffered by mutableDoubleStateOf(0.0)
        private set
    var speed by mutableFloatStateOf(1f)
        private set
    var audioTracks by mutableStateOf<List<PlayerTrack>>(emptyList())
        private set
    var subtitleTracks by mutableStateOf<List<PlayerTrack>>(emptyList())
        private set
    var cues by mutableStateOf(CueGroup.EMPTY_TIME_ZERO)
        private set
    var videoSize by mutableStateOf(VideoSize.UNKNOWN)
        private set
    var videoFormat by mutableStateOf<Format?>(null)
        private set
    private var engineDuration by mutableDoubleStateOf(0.0)
    private var audioEncoding by mutableStateOf(C.ENCODING_INVALID)

    private var client: JellyfinClient? = null
    private var session: MediaSession? = null
    private var opening: Job? = null
    private var loading: CompletableDeferred<String?>? = null
    private var ticking: Job? = null
    private var retries = 0
    private var retriedAt = 0L
    private var hasReportedStart = false
    private var lastTracked = TrackingEvent.Stop
    private var selection = TranscodeSelection()

    val isLive: Boolean get() = item?.kind == ItemKind.Channel || plan?.source?.isLive == true
    val isTranscoding: Boolean get() = active?.method == StreamMethod.Transcode
    val isBusy: Boolean get() = failure == null && (!hasPicture || isBuffering)

    /** Länge des Films. Kennt der Player sie nicht, gilt die Angabe des Servers. */
    val duration: Double get() = if (engineDuration > 0) engineDuration else plan?.source?.runTimeTicks?.let(Ticks::seconds) ?: item?.runtimeSeconds ?: 0.0

    // Starten und stoppen

    private fun makePlayer(): ExoPlayer {
        val renderers = object : DefaultRenderersFactory(context) {
            override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink {
                val sink = DefaultAudioSink.Builder(context).setEnableFloatOutput(enableFloatOutput).setEnableAudioOutputPlaybackParameters(enableAudioTrackPlaybackParams)
                // Ohne Durchreichen decodiert das Gerät alles selbst.
                if (!app.settings.passesAudioThrough) sink.setAudioCapabilities(AudioCapabilities.DEFAULT_AUDIO_CAPABILITIES)
                return sink.build()
            }
        }.setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON).setEnableDecoderFallback(true)
        // Ein Fire TV Stick hat wenig Speicher. Der Puffer nimmt sich höchstens ein Drittel davon.
        val memory = (Runtime.getRuntime().maxMemory() / 3).coerceIn(24_000_000, 150_000_000).toInt()
        val buffer = DefaultLoadControl.Builder().setBufferDurationsMs(30_000, 120_000, 1_500, 3_000).setTargetBufferBytes(memory).setPrioritizeTimeOverSizeThresholds(false).build()
        val network = ResolvingDataSource.Factory(OkHttpDataSource.Factory(SharedHttp).setUserAgent("PluuuPlayer/${BuildConfig.VERSION_NAME}")) { spec ->
            // Das Token bekommt nur der eigene Server, fremde Quellen nur ihre eigenen Angaben.
            val url = spec.uri.toString()
            val own = client?.takeIf { it.owns(url) }?.let { mapOf("Authorization" to it.authorizationHeader) }
            val way = active ?: trying
            spec.withAdditionalHeaders(own ?: way?.headers?.filterKeys { it != "Authorization" }.orEmpty())
        }
        val sources = DefaultMediaSourceFactory(DefaultDataSource.Factory(context, network), DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true))
        val player = ExoPlayer.Builder(context, renderers).setMediaSourceFactory(sources).setLoadControl(buffer).setSeekBackIncrementMs(10_000).setSeekForwardIncrementMs(10_000)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true).setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK).build()
        player.addListener(listener)
        player.addAnalyticsListener(object : AnalyticsListener {
            override fun onAudioTrackInitialized(eventTime: AnalyticsListener.EventTime, audioTrackConfig: AudioSink.AudioTrackConfig) {
                audioEncoding = audioTrackConfig.encoding
            }

            override fun onVideoInputFormatChanged(eventTime: AnalyticsListener.EventTime, format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?) {
                videoFormat = format
            }
        })
        return player
    }

    /** Weg, der gerade geprüft wird. */
    private var trying: StreamCandidate? = null

    fun start(item: JellyfinItem, version: String? = null, fromBeginning: Boolean = false) {
        val client = app.client ?: return
        // Die nächste Folge läuft möglichst in derselben Qualität und Sprache weiter.
        val previous = plan?.source?.takeIf { item.seriesId != null && item.seriesId == this.item?.seriesId }
        track(TrackingEvent.Stop)
        finishReporting()
        this.client = client
        this.item = item
        retries = 0
        position = 0.0
        engineDuration = 0.0
        val local = if (version == null) app.downloads.plan(item) else null
        val resume = (if (local != null) app.downloads[item.id]?.position else null) ?: item.resumeSeconds
        open(version, previous, TranscodeSelection(), if (fromBeginning) 0.0 else resume, local)
    }

    /** Nach einem Fehler noch einmal, an derselben Stelle. */
    fun retry() {
        retries = 0
        open(plan?.source?.id, null, selection, if (isLive) 0.0 else position, plan?.takeIf { active?.method == StreamMethod.Local })
    }

    /** Wechselt auf eine andere Fassung des Films und bleibt an derselben Stelle. */
    fun selectVersion(id: String?) {
        if (id != plan?.source?.id) open(id, null, TranscodeSelection(), position)
    }

    /** Öffnet den Film und probiert dabei alle Wege der Reihe nach, bis einer läuft. */
    private fun open(version: String?, like: JellyfinMediaSource?, selection: TranscodeSelection, position: Double, local: PlaybackPlan? = null) {
        val (item, client) = (item ?: return) to (client ?: return)
        finishReporting()
        opening?.cancel()
        loading?.cancel()
        // Schließt man den Film, bevor er läuft, bleibt die gemerkte Stelle auf dem Server so erhalten.
        this.position = position
        this.selection = selection
        failure = null
        notice = null
        isFinished = false
        hasPicture = false
        active = null
        speed = 1f
        audioEncoding = C.ENCODING_INVALID
        videoFormat = null
        cues = CueGroup.EMPTY_TIME_ZERO
        val player = player ?: makePlayer().also {
            player = it
            session = MediaSession.Builder(context, it).setId("pluuu").build()
        }
        opening = app.scope.launch {
            try {
                val plan = local ?: client.playbackPlan(item.id, app.codecs.profile, version, like, selection)
                val support = if (plan.source.isLive || local != null) emptyMap() else StreamProbe.support(plan.candidates)
                this@PlaybackController.plan = plan
                var ways = plan.ordered(support)
                // Eine Auswahl für den Server gilt nur in dessen umgewandelter Fassung.
                if (selection != TranscodeSelection()) ways.filter { it.method == StreamMethod.Transcode }.takeIf { it.isNotEmpty() }?.let { ways = it }
                var lastError: String? = null
                for (way in ways) {
                    trying = way
                    lastError = attempt(player, plan, way, item, position)
                    if (lastError != null) continue
                    active = way
                    startReporting(plan, way.method, client)
                    track(TrackingEvent.Start)
                    return@launch
                }
                failure = JellyfinException.notPlayable(lastError?.let { "Keine der Quellen läuft auf diesem Gerät" }).message
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
        }
    }

    private suspend fun attempt(player: ExoPlayer, plan: PlaybackPlan, way: StreamCandidate, item: JellyfinItem, position: Double): String? {
        val waiting = CompletableDeferred<String?>()
        loading = waiting
        val subtitles = plan.externalSubtitles.map { subtitle ->
            MediaItem.SubtitleConfiguration.Builder(Uri.parse(subtitle.url)).setMimeType(
                when (subtitle.format) {
                    "ass", "ssa" -> MimeTypes.TEXT_SSA
                    "vtt", "webvtt" -> MimeTypes.TEXT_VTT
                    "ttml" -> MimeTypes.APPLICATION_TTML
                    "pgssub", "sup" -> MimeTypes.APPLICATION_PGS
                    else -> MimeTypes.APPLICATION_SUBRIP
                },
            ).setLanguage(subtitle.language).setLabel(subtitle.title).setSelectionFlags(if (subtitle.isForced) C.SELECTION_FLAG_FORCED else 0)
                .setRoleFlags(if (subtitle.isHearingImpaired) C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND else 0).build()
        }
        val title = item.seriesName?.let { "$it – ${item.title}" } ?: item.title
        val media = MediaItem.Builder().setUri(way.url).setSubtitleConfigurations(if (way.method == StreamMethod.Transcode) emptyList() else subtitles)
            .setMediaMetadata(MediaMetadata.Builder().setTitle(title).build())
        if (way.isPlaylist) media.setMimeType(MimeTypes.APPLICATION_M3U8)
        val settings = app.settings
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverrides().setPreferredAudioLanguage(settings.audioLanguage.ifEmpty { null })
            .setPreferredTextLanguage(settings.subtitleLanguage.ifEmpty { null }).setTrackTypeDisabled(C.TRACK_TYPE_TEXT, settings.subtitleLanguage.isEmpty())
            .setSelectUndeterminedTextLanguage(false).build()
        player.setPlaybackSpeed(1f)
        // Eine umgewandelte Fassung beginnt an der gewünschten Stelle, denn der Server erzeugt sie erst beim Abrufen.
        player.setMediaItem(media.build(), if (position > 5 && !plan.source.isLive) (position * 1000).toLong() else C.TIME_UNSET)
        player.playWhenReady = true
        player.prepare()
        return waiting.await()
    }

    /** Beendet den Film und gibt den Player frei. Fertig, sobald der Server die letzte Stelle kennt. */
    fun stop() {
        track(TrackingEvent.Stop)
        opening?.cancel()
        loading?.cancel()
        finishReporting()
        ticking?.cancel()
        session?.release()
        session = null
        player?.release()
        player = null
        item = null
        plan = null
        active = null
        failure = null
        isFinished = false
        hasPicture = false
    }

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            isBuffering = state == Player.STATE_BUFFERING
            when (state) {
                Player.STATE_READY -> {
                    engineDuration = player?.duration?.takeIf { it != C.TIME_UNSET && !isLive }?.let { it / 1000.0 } ?: 0.0
                    loading?.complete(null)
                    tick()
                }
                Player.STATE_ENDED -> if (loading?.isActive == true) loading?.complete("Leere Datei") else interrupted()
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            if (loading?.isActive == true) loading?.complete(error.errorCodeName) else interrupted(error)
        }

        override fun onTracksChanged(tracks: Tracks) {
            fun of(type: Int) = tracks.groups.filter { it.type == type }.flatMap { group -> (0 until group.length).map { PlayerTrack(group, it) } }
            audioTracks = of(C.TRACK_TYPE_AUDIO)
            subtitleTracks = of(C.TRACK_TYPE_TEXT)
            // Kennt der Chip das Bildformat nicht, liefe nur der Ton. Dann wandelt besser der Server um.
            val hasVideo = tracks.containsType(C.TRACK_TYPE_VIDEO)
            if (hasVideo && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true) && loading?.isActive == true) loading?.complete("Bildformat")
        }

        override fun onRenderedFirstFrame() {
            hasPicture = true
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            isPaused = !playWhenReady
            if (active != null && !isFinished) track(if (playWhenReady) TrackingEvent.Start else TrackingEvent.Pause)
        }

        override fun onVideoSizeChanged(size: VideoSize) {
            videoSize = size
        }

        override fun onCues(cueGroup: CueGroup) {
            cues = cueGroup
        }

        override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) = read()
    }

    private fun read() {
        val player = player ?: return
        if (loading?.isActive == true) return
        position = player.currentPosition / 1000.0
        buffered = player.bufferedPosition / 1000.0
        // Läuft es wieder eine Weile, darf die nächste Störung von vorn zählen.
        if (retries > 0 && System.currentTimeMillis() - retriedAt > 60_000) retries = 0
    }

    private fun tick() {
        if (ticking?.isActive == true) return
        ticking = app.scope.launch {
            while (true) {
                read()
                delay(250)
            }
        }
    }

    /** Der Film ist zu Ende oder die Verbindung ist abgerissen. */
    private fun interrupted(error: PlaybackException? = null) {
        val isCut = error != null || isLive || duration > 0 && position < duration - maxOf(60.0, duration * 0.05)
        if (!isCut) {
            track(TrackingEvent.Stop)
            position = duration
            isFinished = true
            return
        }
        if (retries >= 4) {
            failure = if (isLive) "Der Sender liefert kein Bild mehr. Versuch es später noch einmal." else "Die Verbindung zur Quelle ist abgerissen."
            return
        }
        retriedAt = System.currentTimeMillis()
        val at = if (isLive) 0.0 else position
        val source = plan?.source?.id
        val local = plan?.takeIf { active?.method == StreamMethod.Local }
        opening?.cancel()
        opening = app.scope.launch {
            delay(++retries * 1000L)
            open(source, null, selection, at, local)
        }
    }

    suspend fun nextEpisode(): JellyfinItem? {
        val (item, client) = (item ?: return null) to (client ?: return null)
        return try {
            client.nextEpisode(item)
        } catch (_: JellyfinException) {
            app.downloads.episodeAfter(item)
        }
    }

    // Steuerung

    fun togglePause() = switchPause(!isPaused)

    fun switchPause(isPaused: Boolean) {
        val player = player ?: return
        // Am Ende stehen geblieben: noch einmal von vorn.
        if (!isPaused && isFinished) seekTo(0.0)
        player.playWhenReady = !isPaused
    }

    fun skip(seconds: Double) = seekTo(position + seconds)

    fun seekTo(seconds: Double) {
        val player = player ?: return
        if (!player.isCurrentMediaItemSeekable && hasPicture) {
            notice = "Diese Quelle erlaubt kein Spulen. Versuch es im Menü mit einer anderen Version."
            app.scope.launch {
                delay(4000)
                notice = null
            }
            return
        }
        val target = if (duration > 0 && !isLive) seconds.coerceIn(0.0, duration) else seconds.coerceAtLeast(0.0)
        isFinished = false
        position = target
        player.seekTo((target * 1000).toLong())
    }

    fun seekToLive() = player?.seekToDefaultPosition()

    fun changeSpeed(speed: Float) {
        this.speed = speed
        player?.setPlaybackSpeed(speed)
    }

    fun select(track: PlayerTrack) {
        val player = player ?: return
        val type = if (track.isAudio) C.TRACK_TYPE_AUDIO else C.TRACK_TYPE_TEXT
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setOverrideForType(track.selection).setTrackTypeDisabled(type, false).build()
    }

    fun turnOffSubtitles() {
        val player = player ?: return
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
    }

    // Was gerade läuft

    private val isPassedThrough: Boolean
        get() = audioEncoding !in setOf(
            C.ENCODING_INVALID, C.ENCODING_PCM_16BIT, C.ENCODING_PCM_8BIT, C.ENCODING_PCM_24BIT, C.ENCODING_PCM_32BIT, C.ENCODING_PCM_FLOAT, C.ENCODING_PCM_16BIT_BIG_ENDIAN,
        )

    /** Kurze Angaben für den Player, zum Beispiel ["Dolby Vision", "Dolby Atmos"]. */
    val formatLabels: List<String>
        get() {
            if (!hasPicture) return emptyList()
            val video = when {
                videoFormat?.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION -> "Dolby Vision"
                videoFormat?.colorInfo?.colorTransfer == C.COLOR_TRANSFER_ST2084 -> plan?.source?.videoStream?.videoRangeType?.let(MediaBadges::dynamicRange)?.firstOrNull { it == "HDR10+" } ?: "HDR10"
                videoFormat?.colorInfo?.colorTransfer == C.COLOR_TRANSFER_HLG -> "HLG"
                else -> "SDR"
            }
            val audio = audioTracks.firstOrNull { it.isSelected }?.formatName?.let { if (isPassedThrough || !it.startsWith("D")) it else "$it → PCM" }
            return listOfNotNull(video, audio)
        }

    val sourceTitle: String
        get() = when (active?.method) {
            StreamMethod.Remote -> "Original, direkt"
            StreamMethod.Server -> "Original vom Server"
            StreamMethod.Transcode -> "Vom Server umgewandelt"
            StreamMethod.Local -> "Auf diesem Gerät"
            null -> "–"
        }

    val versionTitle: String? get() = plan?.source?.let { VersionInfo(it).title }

    // Fortschritt melden

    /** Meldet nur echte Wechsel. Spulen, Nachladen und ein Wechsel der Version zählen nicht. */
    private fun track(next: TrackingEvent) {
        val (item, client) = (item ?: return) to (client ?: return)
        if (next == lastTracked || item.kind == ItemKind.Channel) return
        lastTracked = next
        app.trackers.report(next, item, if (duration > 0) position / duration * 100 else 0.0, client)
    }

    private var reporting: Job? = null

    private fun startReporting(plan: PlaybackPlan, method: StreamMethod, client: JellyfinClient) {
        hasReportedStart = true
        reporting = app.scope.launch {
            // Ohne Verbindung läuft der Film trotzdem weiter.
            attempt { client.reportStart(plan, method, position) }
            while (true) {
                delay(10_000)
                attempt { client.reportProgress(plan, method, position, isPaused) }
            }
        }
    }

    /** Meldet dem Server die letzte Position. */
    private fun finishReporting() {
        reporting?.cancel()
        if (!hasReportedStart) return
        val (plan, client, active) = Triple(plan ?: return, client ?: return, active ?: return)
        hasReportedStart = false
        val at = if (isFinished) duration else position
        val isLocal = active.method == StreamMethod.Local
        item?.let { if (isLocal) app.downloads.remember(at, duration, it) }
        app.scope.launch {
            val isKnown = attempt { client.reportStop(plan, active.method, at) } != null
            if (isKnown && isLocal) app.downloads.markSynced(plan.itemId)
            if (!plan.source.isLive) app.libraryChanged()
        }
    }
}
