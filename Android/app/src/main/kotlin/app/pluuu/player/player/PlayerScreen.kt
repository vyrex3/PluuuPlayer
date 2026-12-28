package app.pluuu.player.player

import android.app.Activity
import android.content.pm.ActivityInfo
import android.graphics.Typeface
import android.view.SurfaceView
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import app.pluuu.kit.VersionInfo
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Formats
import app.pluuu.player.core.PlayRequest
import app.pluuu.player.core.PlayerLook
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.FailureView
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Sticker
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.Words
import app.pluuu.player.design.rounded
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private enum class Menu { Audio, Subtitles, More }

/** Der Player über der ganzen Fläche: Bild, Untertitel und Bedienung für Finger und Fernbedienung. */
@OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(app: AppModel, request: PlayRequest, isInPicture: Boolean, onClose: () -> Unit) {
    val playback = app.playback
    val look = app.playerLook
    var isShown by remember { mutableStateOf(true) }
    var touches by remember { mutableIntStateOf(0) }
    var menu by remember { mutableStateOf<Menu?>(null) }
    var fills by remember { mutableStateOf(false) }
    fun touch() {
        isShown = true
        touches++
    }
    FullScreen(playback, app.settings.matchesFrameRate && LocalIsTv.current)
    LaunchedEffect(request) { playback.start(request.item, request.versionId, request.fromBeginning) }
    // Nach vier Sekunden Ruhe verschwindet die Bedienung.
    LaunchedEffect(touches, playback.isPaused, playback.isBusy, menu) {
        if (playback.isPaused || playback.isBusy || menu != null) return@LaunchedEffect
        delay(4000)
        isShown = false
    }
    LaunchedEffect(playback.isFinished) {
        if (!playback.isFinished) return@LaunchedEffect
        val next = if (app.settings.playsNextEpisode) playback.nextEpisode() else null
        // Wurde inzwischen zurückgespult, darf die nächste Folge nicht mehr starten.
        if (!playback.isFinished) return@LaunchedEffect
        if (next == null) onClose() else playback.start(next)
    }
    BackHandler { if (isShown && !playback.isPaused && !playback.isBusy && app.codecs.isTv) isShown = false else onClose() }

    CompositionLocalProvider(LocalTheme provides look.theme(app.theme), LocalInk provides if (look.usesOwnColors) look.controls.color else Color.White) {
        val focus = remember { FocusRequester() }
        Box(
            Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown || playback.failure != null) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.MediaPlayPause, Key.Spacebar -> playback.togglePause()
                    Key.MediaPlay -> playback.switchPause(false)
                    Key.MediaPause -> playback.switchPause(true)
                    Key.MediaFastForward -> playback.skip(look.skipSeconds.toDouble())
                    Key.MediaRewind -> playback.skip(-look.skipSeconds.toDouble())
                    // Ist die Bedienung ausgeblendet, springen links und rechts direkt. Alles andere blendet sie ein.
                    Key.DirectionLeft, Key.DirectionRight -> if (isShown) return@onPreviewKeyEvent false.also { touches++ }
                    else playback.skip(look.skipSeconds * if (event.key == Key.DirectionLeft) -1.0 else 1.0)
                    Key.DirectionUp, Key.DirectionDown -> if (isShown) return@onPreviewKeyEvent false.also { touches++ }
                    Key.DirectionCenter, Key.Enter -> if (isShown) return@onPreviewKeyEvent false.also { touches++ } else playback.togglePause()
                    else -> return@onPreviewKeyEvent false
                }
                touch()
                true
            },
        ) {
            Picture(playback, look, fills)
            if (!isInPicture) {
                // Fängt das Tippen neben den Knöpfen ab. Doppelt links oder rechts springt.
                Box(
                    Modifier.fillMaxSize().focusRequester(focus).focusable().pointerInput(Unit) {
                        detectTapGestures(
                            onDoubleTap = {
                                playback.skip(app.playerLook.skipSeconds * if (it.x < size.width / 2) -1.0 else 1.0)
                                touches++
                            },
                        ) { if (isShown) isShown = false else touch() }
                    },
                )
                AnimatedVisibility(isShown, enter = fadeIn(), exit = fadeOut()) { Controls(app, playback, look, fills, { fills = !fills }, { menu = it }, ::touch, onClose) }
                playback.notice?.let {
                    Words(it, Modifier.align(Alignment.Center).padding(top = 180.dp).background(Color.Black.copy(alpha = 0.7f), rounded(12f)).padding(16.dp, 10.dp), color = Color.White, weight = FontWeight.Bold)
                }
                playback.failure?.let { message ->
                    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.75f)), Alignment.Center) {
                        CompositionLocalProvider(LocalInk provides Color.White) { FailureView(message) { playback.start(playback.item ?: request.item, request.versionId, false) } }
                    }
                }
                // Ohne sichtbare Knöpfe braucht die Fernbedienung trotzdem ein Ziel.
                LaunchedEffect(isShown) { if (!isShown) runCatching { focus.requestFocus() } }
            }
        }
        menu?.let { TrackMenu(app, playback, it) { menu = null } }
    }
    DisposableEffect(Unit) { onDispose { playback.stop() } }
}

/** Bild im richtigen Seitenverhältnis, darüber die Untertitel. */
@OptIn(UnstableApi::class)
@Composable
private fun Picture(playback: PlaybackController, look: PlayerLook, fills: Boolean) = BoxWithConstraints(Modifier.fillMaxSize().clipToBounds(), Alignment.Center) {
    val size = playback.videoSize
    val ratio = if (size.height > 0) size.width * size.pixelWidthHeightRatio / size.height else 16f / 9
    val screen = maxWidth / maxHeight
    val isWider = ratio > screen
    val width = if (isWider != fills) maxWidth else maxHeight * ratio
    val player = playback.player
    AndroidView(::SurfaceView, Modifier.requiredSize(width, width / ratio), onRelease = { player?.clearVideoSurfaceView(it) }) { player?.setVideoSurfaceView(it) }
    AndroidView(::SubtitleView, Modifier.requiredSize(minOf(width, maxWidth), minOf(width / ratio, maxHeight))) { view ->
        val box = if (look.hasSubtitleBox) 0xA6000000.toInt() else 0
        view.setApplyEmbeddedStyles(true)
        view.setStyle(CaptionStyleCompat(look.subtitleColor.color.toArgb(), box, 0, if (look.hasSubtitleBox) CaptionStyleCompat.EDGE_TYPE_NONE else CaptionStyleCompat.EDGE_TYPE_OUTLINE, 0xFF000000.toInt(), Typeface.DEFAULT_BOLD))
        view.setFractionalTextSize(SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * look.subtitleSize)
        view.setCues(playback.cues.cues)
    }
}

@Composable
private fun Controls(
    app: AppModel, playback: PlaybackController, look: PlayerLook, fills: Boolean, onFill: () -> Unit, onMenu: (Menu) -> Unit, onTouch: () -> Unit, onClose: () -> Unit,
) {
    val isTv = LocalIsTv.current
    val focus = remember { FocusRequester() }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = look.dimming)).safeDrawingPadding().padding(if (isTv) 40.dp else 14.dp)) {
        Row(Modifier.align(Alignment.TopStart), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            if (!isTv) Round(Symbols.Close, "Schließen", onClose)
            Column(Modifier.widthIn(max = 620.dp), Arrangement.spacedBy(6.dp)) {
                val item = playback.item
                Words(item?.seriesName ?: item?.title.orEmpty(), size = 19.sp, weight = FontWeight.ExtraBold, lines = 1)
                val detail = listOfNotNull(item?.episodeLabel, if (item?.seriesName != null) item.title else null, item?.currentProgram?.title).joinToString(" · ")
                if (detail.isNotEmpty()) Words(detail, size = 14.sp, weight = FontWeight.Bold, opacity = 0.85f, lines = 1)
                if (look.showsFormats) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { playback.formatLabels.forEach { Sticker(it) } }
            }
        }
        TransportButtons(
            look, !playback.isPaused, playback.isBusy, Modifier.align(Alignment.Center), Modifier.focusRequester(focus),
            onSkip = {
                playback.skip(it.toDouble())
                onTouch()
            },
        ) {
            playback.togglePause()
            onTouch()
        }
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth(), Arrangement.spacedBy(6.dp)) {
            Row(Modifier.align(Alignment.End), Arrangement.spacedBy(if (isTv) 18.dp else 8.dp)) {
                Round(Symbols.Volume, "Tonspur") { onMenu(Menu.Audio) }
                Round(Symbols.Subtitles, "Untertitel") { onMenu(Menu.Subtitles) }
                if (playback.item?.seriesId != null) Round(Symbols.Next, "Nächste Folge") { app.scope.launch { playback.nextEpisode()?.let { playback.start(it) } } }
                Round(if (fills) Symbols.Fit else Symbols.Fill, if (fills) "Ganzes Bild" else "Bildschirm füllen", onFill)
                Round(Symbols.Sliders, "Mehr") { onMenu(Menu.More) }
            }
            if (playback.isLive) Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Sticker("LIVE")
                Pressable({ playback.seekToLive() }, label = "Zum laufenden Bild") { Words("Zum laufenden Bild", Modifier.padding(8.dp), weight = FontWeight.Bold) }
            } else Scrubber(playback, look, onTouch)
        }
    }
    LaunchedEffect(Unit) { if (isTv) runCatching { focus.requestFocus() } }
}

@Composable
private fun Round(symbol: String, label: String, onClick: () -> Unit) = Pressable(onClick, label = label, shape = Capsule) {
    Box(Modifier.size(46.dp).background(Color.Black.copy(alpha = 0.35f), Capsule), Alignment.Center) { Icon(symbol, 24.dp) }
}

/** Zeitleiste zum Ziehen. Mit der Fernbedienung springen links und rechts, gehalten immer schneller. */
@Composable
private fun Scrubber(playback: PlaybackController, look: PlayerLook, onTouch: () -> Unit) {
    var target by remember { mutableStateOf<Double?>(null) }
    var streak by remember { mutableIntStateOf(0) }
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val duration = playback.duration.coerceAtLeast(1.0)
    val time = (target ?: playback.position).coerceIn(0.0, duration)
    // Erst springen, wenn die Taste kurz ruht. Sonst lädt der Player bei jedem Schritt neu.
    LaunchedEffect(target, streak) {
        val wanted = target ?: return@LaunchedEffect
        if (streak == 0) return@LaunchedEffect
        delay(450)
        playback.seekTo(wanted)
        target = null
        streak = 0
    }
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Words(Formats.playbackTime(time), size = 14.sp, weight = FontWeight.Bold)
        SeekTrack(
            look.bar, (time / duration).toFloat(),
            Modifier.weight(1f).height(42.dp).semantics {
                contentDescription = "Zeitleiste"
                stateDescription = Formats.playbackTime(time)
            }.onKeyEvent { event ->
                val way = if (event.key == Key.DirectionLeft) -1 else if (event.key == Key.DirectionRight) 1 else return@onKeyEvent false
                if (event.type == KeyEventType.KeyDown) {
                    streak++
                    target = (time + way * look.skipSeconds * (1 + streak / 6)).coerceIn(0.0, duration)
                    onTouch()
                }
                true
            }.focusable(interactionSource = interaction).pointerInput(Unit) { detectTapGestures { playback.seekTo(it.x / size.width * playback.duration) } }.pointerInput(Unit) {
                detectHorizontalDragGestures(
                    onDragEnd = {
                        target?.let(playback::seekTo)
                        target = null
                    },
                    onDragCancel = { target = null },
                ) { event, _ ->
                    target = (event.position.x / size.width).coerceIn(0f, 1f) * playback.duration
                    onTouch()
                }
            },
            (playback.buffered / duration).toFloat(), isFocused || target != null,
        )
        Words("-" + Formats.playbackTime(duration - time), size = 14.sp, weight = FontWeight.Bold)
    }
}

@Composable
private fun TrackMenu(app: AppModel, playback: PlaybackController, menu: Menu, onClose: () -> Unit) = Sheet(onClose) {
    val focus = remember { FocusRequester() }
    @Composable
    fun Choice(text: String, isSelected: Boolean, isFirst: Boolean = false, action: () -> Unit) = Pressable(
        {
            action()
            onClose()
        },
        Modifier.fillMaxWidth().then(if (isFirst) Modifier.focusRequester(focus) else Modifier), shape = rounded(10f), focusScale = 1.01f,
    ) {
        Row(Modifier.fillMaxWidth().padding(12.dp, 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Icon(if (isSelected) Symbols.CheckCircle else Symbols.Circle, 20.dp)
            Words(text, weight = if (isSelected) FontWeight.ExtraBold else FontWeight.SemiBold)
        }
    }
    @Composable
    fun Title(text: String) = Words(text, Modifier.padding(12.dp, 10.dp, 12.dp, 4.dp), 18.sp, FontWeight.Black)
    Column(Modifier.verticalScroll(rememberScrollState())) {
        when (menu) {
            Menu.Audio -> {
                Title("Tonspur")
                playback.audioTracks.forEachIndexed { index, track -> Choice(track.title, track.isSelected, index == 0) { playback.select(track) } }
                if (playback.audioTracks.isEmpty()) Words("Dieser Titel hat keine Tonspuren.", Modifier.padding(12.dp))
            }
            Menu.Subtitles -> {
                Title("Untertitel")
                Choice("Aus", playback.subtitleTracks.none { it.isSelected }, true) { playback.turnOffSubtitles() }
                playback.subtitleTracks.forEach { track -> Choice(track.title, track.isSelected) { playback.select(track) } }
            }
            Menu.More -> {
                Title("Tempo")
                listOf(0.75f, 1f, 1.25f, 1.5f, 2f).forEachIndexed { index, speed -> Choice(if (speed == 1f) "Normal" else "${"$speed".replace('.', ',')}×", playback.speed == speed, index == 0) { playback.changeSpeed(speed) } }
                val versions = playback.plan?.versions.orEmpty()
                if (versions.size > 1) {
                    Title("Version")
                    for (version in versions) {
                        val info = VersionInfo(version)
                        Choice((listOf(info.title) + info.badges.take(3)).joinToString(" · "), version.id == playback.plan?.source?.id) { playback.selectVersion(version.id) }
                    }
                }
                Title("Quelle")
                Words(listOfNotNull(playback.sourceTitle, playback.versionTitle).joinToString("\n"), Modifier.padding(12.dp, 4.dp))
            }
        }
    }
    if (app.codecs.isTv) LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** Blendet Leisten aus, hält den Bildschirm wach und stellt den Fernseher auf die Bildrate des Films um. */
@OptIn(UnstableApi::class)
@Composable
private fun FullScreen(playback: PlaybackController, matchesFrameRate: Boolean) {
    val activity = LocalContext.current as Activity
    val window = activity.window
    // Auf dem Handy dreht sich der Player ins Querformat, auch wenn das automatische Drehen aus ist. Tablets bleiben, wie man sie hält.
    val isPhone = LocalConfiguration.current.smallestScreenWidthDp < 600 && !LocalIsTv.current
    DisposableEffect(isPhone) {
        if (isPhone) activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        onDispose { activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED }
    }
    DisposableEffect(Unit) {
        val bars = WindowCompat.getInsetsController(window, window.decorView)
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars.hide(WindowInsetsCompat.Type.systemBars())
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            bars.show(WindowInsetsCompat.Type.systemBars())
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            window.attributes = window.attributes.apply { preferredDisplayModeId = 0 }
        }
    }
    val rate = playback.videoFormat?.frameRate ?: 0f
    LaunchedEffect(rate) {
        if (!matchesFrameRate || rate < 20) return@LaunchedEffect
        @Suppress("DEPRECATION")
        val display = window.windowManager.defaultDisplay
        val current = display.mode
        // Gleiche Auflösung und eine Bildrate, in die der Film ohne Rest passt: 24 in 24 oder 48, 25 in 50.
        val best = display.supportedModes.filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .minByOrNull { mode -> abs(mode.refreshRate / rate - Math.round(mode.refreshRate / rate)) * 100 + mode.refreshRate / 1000 } ?: return@LaunchedEffect
        if (best.modeId != current.modeId) window.attributes = window.attributes.apply { preferredDisplayModeId = best.modeId }
    }
}
