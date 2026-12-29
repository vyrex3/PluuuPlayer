package app.pluuu.player.core

import android.view.KeyEvent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.RemoteDevice
import app.pluuu.kit.RemoteOrder
import app.pluuu.kit.ServerSocket
import app.pluuu.kit.command
import app.pluuu.kit.devices
import app.pluuu.kit.playOn
import app.pluuu.kit.reportCapabilities
import app.pluuu.kit.steer
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch

/** Verbindung zu den anderen Geräten am selben Server: Diese App steuert sie, und sie steuern diese App. */
class ConnectCenter(private val app: AppModel, private val scope: CoroutineScope) {
    private var socket: ServerSocket? = null
    private var watching: Job? = null
    private var missing = 0
    private var knownSeconds = 0.0
    private var knownAt = 0L
    private var failedAt = 0L

    /** Tasten, die ein anderes Gerät drückt. Die Activity reicht sie weiter wie die einer Fernbedienung. */
    val keys = MutableSharedFlow<Int>(extraBufferCapacity = 16)

    /** Bereich, den ein anderes Gerät öffnen möchte. */
    val places = MutableSharedFlow<String>(extraBufferCapacity = 4)

    var devices by mutableStateOf<List<RemoteDevice>?>(null)
        private set

    /** Das Gerät, auf dem gerade abgespielt und gesteuert wird. null: hier. */
    var target by mutableStateOf<RemoteDevice?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set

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
                "DisplayMessage" -> order.arguments["text"]?.let(app::say)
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

    // Andere Geräte steuern

    suspend fun look() {
        val client = app.client ?: return
        try {
            val found = client.devices()
            devices = found
            // Warum ein Befehl nicht ankam, soll man auch lesen können.
            if (System.currentTimeMillis() - failedAt > 6000) failure = null
            val target = target ?: return
            // Startet die App dort neu, bekommt sie eine andere Sitzung, bleibt aber dasselbe Gerät.
            val fresh = found.firstOrNull { it.id == target.id } ?: found.firstOrNull { it.deviceId == target.deviceId }
            missing = if (fresh == null) missing + 1 else 0
            if (fresh != null) take(fresh) else if (missing >= 4) release()
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = Formats.errorText(error)
        }
    }

    private fun take(device: RemoteDevice) {
        val before = target
        // Der Server kennt nur die zuletzt gemeldete Stelle. Bis zur nächsten Meldung zählt die App selbst weiter.
        if (before == null || device.nowPlayingItem?.id != before.nowPlayingItem?.id || abs(device.seconds - before.seconds) > 0.01 || device.isPaused != before.isPaused) {
            knownSeconds = device.seconds
            knownAt = System.currentTimeMillis()
        }
        target = device
    }

    /** Stelle auf dem anderen Gerät, zwischen den Meldungen weitergezählt. */
    fun position(now: Long = System.currentTimeMillis()): Double {
        val target = target ?: return 0.0
        return if (target.isPaused) knownSeconds else (knownSeconds + (now - knownAt) / 1000.0).coerceIn(0.0, target.nowPlayingItem?.runtimeSeconds ?: Double.MAX_VALUE)
    }

    fun choose(device: RemoteDevice) {
        target = null
        missing = 0
        take(device)
        watching?.cancel()
        watching = scope.launch {
            while (target != null) {
                delay(1500)
                look()
            }
        }
    }

    fun release() {
        target = null
        watching?.cancel()
    }

    fun act(action: suspend (JellyfinClient, RemoteDevice) -> Unit) {
        val (client, target) = (app.client ?: return) to (target ?: return)
        scope.launch {
            try {
                action(client, target)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
                failedAt = System.currentTimeMillis()
            }
            // Das Gerät braucht einen Moment, bis es seinen neuen Stand gemeldet hat.
            delay(500)
            look()
        }
    }

    fun play(item: JellyfinItem, startSeconds: Double, version: String? = null) = act { client, device -> client.playOn(device, item.id, startSeconds, version) }
    fun steer(command: String) = act { client, device -> client.steer(device, command) }
    fun press(command: String, vararg arguments: Pair<String, String>) = act { client, device -> client.command(device, command, *arguments) }

    fun seek(seconds: Double) {
        knownSeconds = seconds
        knownAt = System.currentTimeMillis()
        act { client, device -> client.steer(device, "Seek", seconds) }
    }
}
