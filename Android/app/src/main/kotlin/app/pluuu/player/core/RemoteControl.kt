package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.PluuuOrder
import app.pluuu.kit.RemoteDevice
import app.pluuu.kit.RemoteReport
import app.pluuu.kit.command
import app.pluuu.kit.devices
import app.pluuu.kit.order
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

    /** Steigt mit jeder Anmeldung und jedem gewählten Gerät. Antworten von davor gelten nicht mehr. */
    private var session = 0
    private var selection = 0
    private var picks = 0

    var devices by mutableStateOf<List<RemoteDevice>?>(null)
        private set

    /** Das Gerät, auf dem gerade abgespielt und gesteuert wird. null: hier. */
    var target by mutableStateOf<RemoteDevice?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set

    /** Was das Gerät selbst über den laufenden Titel erzählt. */
    var report by mutableStateOf<RemoteReport?>(null)
        private set

    /** Solange die Fernbedienung offen ist, fragt die App immer wieder nach. */
    var wantsReport = false
        set(value) {
            field = value
            askedAt = 0
            if (value) scope.launch { look() }
        }
    private var askedAt = 0L

    /** Kurz nach einem Befehl fragt die App öfter, bis der neue Stand da ist. */
    private var hurriesUntil = 0L

    private suspend fun ask(client: JellyfinClient, device: RemoteDevice) {
        val now = System.currentTimeMillis()
        if (!wantsReport || !device.reports || device.nowPlayingItem == null || now - askedAt < if (report == null || now < hurriesUntil) 1200 else 8000) return
        askedAt = now
        attempt { client.order(device, PluuuOrder.Report(client.info.deviceId)) }
    }

    /** Die Antwort des anderen Geräts. */
    protected fun receive(answer: String) {
        val found = RemoteReport.read(answer) ?: return
        if (found.device == target?.deviceId && found.item == target?.nowPlayingItem?.id) report = found
    }

    suspend fun look() {
        val client = client() ?: return
        val (session, selection) = session to selection
        try {
            val found = client.devices()
            if (session != this.session) return
            devices = found
            // Warum ein Befehl nicht ankam, soll man auch lesen können.
            if (System.currentTimeMillis() - failedAt > 6000) failure = null
            val target = target?.takeIf { selection == this.selection } ?: return
            val fresh = target.findIn(found)
            missing = if (fresh == null) missing + 1 else 0
            if (fresh != null) {
                take(fresh)
                ask(client, fresh)
            } else if (missing >= 4) release()
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            if (session == this.session) failure = Formats.errorText(error)
        }
    }

    private fun take(device: RemoteDevice) {
        val before = target
        // Der Server kennt nur die zuletzt gemeldete Stelle. Bis zur nächsten Meldung zählt die App selbst weiter.
        if (before == null || device.nowPlayingItem?.id != before.nowPlayingItem?.id || abs(device.seconds - before.seconds) > 0.01 || device.isPaused != before.isPaused) {
            knownSeconds = device.seconds
            knownAt = System.currentTimeMillis()
        }
        if (before?.isSame(device) != true || before.nowPlayingItem?.id != device.nowPlayingItem?.id) report = null
        target = device
    }

    /** Stelle auf dem anderen Gerät, zwischen den Meldungen weitergezählt. */
    fun position(now: Long = System.currentTimeMillis()): Double {
        val target = target ?: return 0.0
        return if (target.isPaused) knownSeconds else (knownSeconds + (now - knownAt) / 1000.0).coerceIn(0.0, target.nowPlayingItem?.runtimeSeconds ?: Double.MAX_VALUE)
    }

    fun choose(device: RemoteDevice) {
        selection++
        failure = null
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
        selection++
        failure = null
        target = null
        report = null
        watching?.cancel()
    }

    /** Beim Abmelden: Die Geräte gehören zum alten Konto. */
    fun forget() {
        session++
        release()
        devices = null
    }

    /**
     * Sucht mit [find] einen Titel und spielt ihn auf dem Gerät ab. Das Suchen dauert einen Moment. Wer inzwischen ein anderes Gerät oder einen anderen Titel wählt,
     * meint diesen nicht mehr, dann bleibt auch [done] aus. [play] startet den Titel auf eigene Weise, zum Beispiel mit der Frage nach der Quelle.
     */
    fun pick(find: suspend () -> JellyfinItem?, play: ((JellyfinItem) -> Unit)? = null, done: (Result<JellyfinItem?>) -> Unit) {
        val (selection, pick) = selection to ++picks
        if (target == null) return
        scope.launch {
            val found = try {
                Result.success(find())
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                Result.failure(error)
            }
            if (selection != this@RemoteControl.selection || pick != picks) return@launch
            found.getOrNull()?.let { if (play != null) play(it) else this@RemoteControl.play(it, it.resumeSeconds) }
            done(found)
        }
    }

    fun act(action: suspend (JellyfinClient, RemoteDevice) -> Unit) {
        val (client, target) = (client() ?: return) to (target ?: return)
        val selection = selection
        scope.launch {
            try {
                action(client, target)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (selection == this@RemoteControl.selection) {
                    failure = Formats.errorText(error)
                    failedAt = System.currentTimeMillis()
                }
            }
            // Das Gerät braucht einen Moment, bis es seinen neuen Stand gemeldet hat.
            delay(500)
            askedAt = 0
            hurriesUntil = System.currentTimeMillis() + 9000
            look()
        }
    }

    fun play(item: JellyfinItem, startSeconds: Double, version: String? = null) = act { client, device -> client.playOn(device, item.id, startSeconds, version) }
    fun steer(command: String) = act { client, device -> client.steer(device, command) }
    fun order(order: PluuuOrder) = act { client, device -> client.order(device, order) }
    fun press(command: String, vararg arguments: Pair<String, String>) = act { client, device -> client.command(device, command, *arguments) }

    fun seek(seconds: Double) {
        knownSeconds = seconds
        knownAt = System.currentTimeMillis()
        act { client, device -> client.steer(device, "Seek", seconds) }
    }
}
