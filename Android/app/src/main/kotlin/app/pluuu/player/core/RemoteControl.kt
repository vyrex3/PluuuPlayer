package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.RemoteDevice
import app.pluuu.kit.command
import app.pluuu.kit.devices
import app.pluuu.kit.playOn
import app.pluuu.kit.steer
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Steuert andere Geräte am selben Server. Läuft auf dem Thread der Oberfläche. */
open class RemoteControl(private val scope: CoroutineScope, private val client: () -> JellyfinClient?) {
    private var watching: Job? = null
    private var missing = 0
    private var knownSeconds = 0.0
    private var knownAt = 0L
    private var failedAt = 0L

    var devices by mutableStateOf<List<RemoteDevice>?>(null)
        private set

    /** Das Gerät, auf dem gerade abgespielt und gesteuert wird. null: hier. */
    var target by mutableStateOf<RemoteDevice?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set

    suspend fun look() {
        val client = client() ?: return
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

    fun forget() = release()

    fun pick(find: suspend () -> JellyfinItem?, done: (Result<JellyfinItem?>) -> Unit) {
        scope.launch {
            val title = attempt { find() }
            if (title != null) play(title, title.resumeSeconds)
            done(Result.success(title))
        }
    }

    fun act(action: suspend (JellyfinClient, RemoteDevice) -> Unit) {
        val (client, target) = (client() ?: return) to (target ?: return)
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

    fun play(item: JellyfinItem, startSeconds: Double) = act { client, device -> client.playOn(device, item.id, startSeconds) }
    fun steer(command: String) = act { client, device -> client.steer(device, command) }
    fun press(command: String, vararg arguments: Pair<String, String>) = act { client, device -> client.command(device, command, *arguments) }

    fun seek(seconds: Double) {
        knownSeconds = seconds
        knownAt = System.currentTimeMillis()
        act { client, device -> client.steer(device, "Seek", seconds) }
    }
}
