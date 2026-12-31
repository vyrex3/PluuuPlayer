package app.pluuu.player.core

import android.view.KeyEvent
import app.pluuu.kit.Handover
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.PLUUU_ANSWER
import app.pluuu.kit.PLUUU_ORDER
import app.pluuu.kit.PluuuOrder
import app.pluuu.kit.RemoteOrder
import app.pluuu.kit.ServerSocket
import app.pluuu.kit.answer
import app.pluuu.kit.devices
import app.pluuu.kit.reportCapabilities
import app.pluuu.player.player.PlaybackController
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableSharedFlow

/** Verbindung zu den anderen Geräten am selben Server: Diese App steuert sie, und sie steuern diese App. */
class ConnectCenter(private val app: AppModel, private val scope: CoroutineScope) : RemoteControl(scope, { app.client }) {
    private var socket: ServerSocket? = null

    /** Tasten, die ein anderes Gerät drückt. Die Activity reicht sie weiter wie die einer Fernbedienung. */
    val keys = MutableSharedFlow<Int>(extraBufferCapacity = 16)

    /** Bereich, den ein anderes Gerät öffnen möchte. */
    val places = MutableSharedFlow<String>(extraBufferCapacity = 4)

    /** Solange die App zu sehen ist, steht die Leitung zum Server. */
    fun open() {
        val client = app.client ?: return close()
        if (socket != null) return
        var isFirst = true
        socket = ServerSocket(
            client, scope,
            connected = {
                if (!isFirst || app.party.isActive) app.party.reconnected()
                isFirst = false
                if (app.settings.allowsControl) attempt { client.reportCapabilities() }
            },
        ) { type, data ->
            if (type.startsWith("SyncPlay")) app.party.receive(type, data) else if (app.settings.allowsControl) RemoteOrder.read(type, data)?.let { obey(it, client) }
        }
    }

    fun close() {
        socket?.close()
        socket = null
    }

    fun reopen() {
        close()
        open()
    }

    // Befehle von anderen Geräten

    private suspend fun obey(order: PluuuOrder, client: JellyfinClient, isWatching: Boolean) {
        val playback = app.playback
        when (order) {
            is PluuuOrder.Layout -> {
                val shape = app.settings.shape.copy(layout = order.layout)
                if (shape == app.settings.shape) return
                app.settings = app.settings.copy(shape = shape)
                if (isWatching) playback.reopen()
                app.say("Lautsprecher: ${order.layout.title}")
            }
            is PluuuOrder.Quality -> {
                if (order.quality == app.settings.quality) return
                if (isWatching) playback.changeQuality(order.quality) else app.settings = app.settings.copy(quality = order.quality)
                app.say("Qualität: ${order.quality.title}")
            }
            is PluuuOrder.Upscaling -> {
                val sharpens = order.id == PlaybackController.SHARPER
                if (!sharpens && order.id != PlaybackController.PLAIN || sharpens == app.settings.sharpens) return
                app.settings = app.settings.copy(sharpens = sharpens)
                if (isWatching) playback.reopen()
                app.say("Hochskalieren: ${PlaybackController.scaling(sharpens)}")
            }
            is PluuuOrder.Audio -> if (isWatching) playback.selectReported(order.id, isAudio = true)
            is PluuuOrder.Subtitles -> if (isWatching) playback.selectReported(order.id, isAudio = false)
            is PluuuOrder.Report -> {
                val report = playback.takeIf { isWatching }?.report(client.info.deviceId) ?: return
                attempt { client.devices().firstOrNull { it.deviceId == order.device }?.let { client.answer(it, report) } }
            }
        }
    }

    private suspend fun obey(order: RemoteOrder, client: JellyfinClient) {
        val playback = app.playback
        val isWatching = app.playRequest != null
        when (order) {
            is RemoteOrder.Play -> attempt { client.item(order.itemIds[order.startIndex.coerceIn(0, order.itemIds.lastIndex)]) }?.let { app.playHere(it, order.startSeconds, order.mediaSourceId) }
            is RemoteOrder.Playstate -> if (isWatching) when (order.command) {
                "PlayPause" -> playback.togglePause()
                "Pause" -> playback.switchPause(true)
                "Unpause" -> playback.switchPause(false)
                "Stop" -> app.playRequest = null
                "Seek" -> order.seconds?.let(playback::seekTo)
                "NextTrack" -> app.playNext()
                "PreviousTrack" -> playback.seekTo(0.0)
                "Rewind" -> playback.skip(-app.playerLook.skipSeconds.toDouble())
                "FastForward" -> playback.skip(app.playerLook.skipSeconds.toDouble())
            }
            is RemoteOrder.General -> when (order.name) {
                "SetVolume" -> order.arguments["volume"]?.toFloatOrNull()?.let { app.volume = it.toInt() }
                "VolumeUp" -> app.volume += 7
                "VolumeDown" -> app.volume -= 7
                "ToggleMute" -> app.isMuted = !app.isMuted
                "Mute" -> app.isMuted = true
                "Unmute" -> app.isMuted = false
                "SetAudioStreamIndex" -> order.arguments["index"]?.toIntOrNull()?.let { playback.selectStream(it, isAudio = true) }
                "SetSubtitleStreamIndex" -> order.arguments["index"]?.toIntOrNull()?.let { playback.selectStream(it, isAudio = false) }
                // Wie CH+ auf einer Fernbedienung: ein Programmplatz höher, also in der Liste eins weiter runter.
                "ChannelUp" -> app.zap(1)
                "ChannelDown" -> app.zap(-1)
                "DisplayMessage" -> order.arguments["text"]?.let {
                    when (order.arguments["header"]) {
                        Handover.HEADER -> app.trackers.receive(it)
                        PLUUU_ORDER -> PluuuOrder.read(it)?.let { wish -> obey(wish, client, isWatching) }
                        PLUUU_ANSWER -> receive(it)
                        else -> app.say(it)
                    }
                }
                "MoveUp" -> keys.tryEmit(KeyEvent.KEYCODE_DPAD_UP)
                "MoveDown" -> keys.tryEmit(KeyEvent.KEYCODE_DPAD_DOWN)
                "MoveLeft" -> keys.tryEmit(KeyEvent.KEYCODE_DPAD_LEFT)
                "MoveRight" -> keys.tryEmit(KeyEvent.KEYCODE_DPAD_RIGHT)
                "Select" -> keys.tryEmit(KeyEvent.KEYCODE_DPAD_CENTER)
                "Back" -> keys.tryEmit(KeyEvent.KEYCODE_BACK)
                "GoHome", "GoToSearch", "GoToSettings" -> {
                    app.playRequest = null
                    places.tryEmit(order.name)
                }
            }
        }
    }
}
