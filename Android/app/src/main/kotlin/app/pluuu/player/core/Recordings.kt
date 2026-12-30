package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.LiveProgram
import app.pluuu.kit.RecordingTimer
import app.pluuu.kit.cancel
import app.pluuu.kit.cancelSeries
import app.pluuu.kit.deleteRecording
import app.pluuu.kit.record
import app.pluuu.kit.recordings
import app.pluuu.kit.timers
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Geplante, laufende und fertige Aufnahmen auf dem Server. */
class RecordingCenter(private val client: JellyfinClient) {
    var timers by mutableStateOf<List<RecordingTimer>?>(null)
        private set
    var finished by mutableStateOf<List<JellyfinItem>?>(null)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    private var loadedAt = 0L
    private val loading = Mutex()

    /** Sender, für die gerade ein Auftrag unterwegs ist. */
    private val busy = mutableSetOf<String>()

    suspend fun open(isForced: Boolean = false) {
        if (!isForced && (loading.isLocked || System.currentTimeMillis() - loadedAt < 60_000)) return
        // Nach einer Änderung lädt die App auch hinter einer laufenden Abfrage noch einmal. Deren Antwort kann noch der alte Stand sein.
        loading.withLock {
            try {
                val (planned, done) = client.timers() to client.recordings()
                timers = planned
                finished = done
                failure = null
                loadedAt = System.currentTimeMillis()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
        }
    }

    fun of(program: LiveProgram): RecordingTimer? = timers?.firstOrNull { it.programId == program.id }

    /** Was auf einem Sender gerade aufgenommen wird. */
    fun running(channelId: String): RecordingTimer? {
        val now = Instant.now()
        return timers?.firstOrNull { it.channelId == channelId && (it.isRunning || it.start?.let { start -> start <= now } == true && it.end?.let { end -> end > now } == true) }
    }

    /** @return Warum es nicht ging. null: Es hat geklappt. */
    suspend fun record(program: LiveProgram, wholeSeries: Boolean = false) = work { client.record(program, wholeSeries) }

    /** Ohne Programmdaten nimmt der Server zwei Stunden auf. Man kann jederzeit vorher aufhören. */
    suspend fun record(channel: JellyfinItem): String? {
        val program = channel.currentProgram?.takeIf { it.end?.isAfter(Instant.now()) == true }
        return if (program != null) record(program) else work { client.record(channel, Instant.now(), Instant.now().plusSeconds(7200)) }
    }

    suspend fun cancel(timer: RecordingTimer) = work({ it.id == timer.id }) { client.cancel(timer) }
    suspend fun cancelSeries(id: String) = work({ it.seriesTimerId == id }) { client.cancelSeries(id) }

    /**
     * Beginnt oder beendet die Aufnahme eines Senders.
     * @return Was dabei herauskam, oder null, wenn für diesen Sender noch ein Auftrag läuft.
     */
    suspend fun toggle(channel: JellyfinItem): String? {
        if (!busy.add(channel.id)) return null
        try {
            // Eine unbekannte Liste heißt nicht, dass nichts läuft.
            if (timers == null) open(isForced = true)
            if (timers == null) return failure
            val running = running(channel.id)
            val failure = if (running != null) cancel(running) else record(channel)
            return failure ?: if (running != null) "Aufnahme beendet. Du findest sie unter Live-TV, „Aufnahmen“." else "Der Server nimmt auf."
        } finally {
            busy.remove(channel.id)
        }
    }

    suspend fun delete(recording: JellyfinItem) = work { client.deleteRecording(recording.id) }

    /** @param isGone Was danach nicht mehr in der Liste stehen darf, auch wenn sie sich gerade nicht neu laden lässt. */
    private suspend fun work(isGone: (RecordingTimer) -> Boolean = { false }, action: suspend () -> Unit): String? {
        try {
            action()
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            return if (error is JellyfinException && error.status == 403) "Dein Benutzer darf auf diesem Server nicht aufnehmen. Der Verwalter kann es in Jellyfin bei deinem Benutzer unter „Live-TV“ erlauben."
            else Formats.errorText(error)
        }
        loadedAt = 0
        timers = timers?.filterNot(isGone)
        // Der Server legt die Aufnahme einen Augenblick später an.
        delay(400)
        open(isForced = true)
        return null
    }
}
