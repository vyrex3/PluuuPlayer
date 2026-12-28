package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.Song
import app.pluuu.kit.SongException
import app.pluuu.kit.SongFailure
import app.pluuu.kit.SongFinder
import app.pluuu.player.player.PlaybackController
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

sealed interface SongState {
    data object Listening : SongState
    data class Found(val song: Song) : SongState
    data class Failed(val message: String) : SongState
}

/** Findet heraus, welches Lied im Film gerade läuft. Fragt nur auf Knopfdruck. */
class SongCenter(private val scope: CoroutineScope, private val trackers: TrackerCenter) {
    @Serializable
    private data class Account(val key: String = "")

    var state by mutableStateOf<SongState?>(null)
        private set
    private var saved by mutableStateOf(Vault.load<Account>("lieder")?.key.orEmpty())
    private var search: Job? = null

    /** Eigener Schlüssel bei AudD. Leer: der öffentliche zum Ausprobieren. */
    var key: String
        get() = saved
        set(value) {
            if (value.trim() == saved) return
            saved = value.trim()
            background.launch { Vault.save("lieder", Account(value.trim())) }
        }

    fun listen(playback: PlaybackController) {
        if (state == SongState.Listening) return
        state = SongState.Listening
        search = scope.launch {
            state = try {
                val sound = playback.sound() ?: throw SongException(SongFailure.NoSound)
                SongState.Found(withContext(Dispatchers.Default) { SongFinder(key, trackers.http).find(sound) })
            } catch (error: SongException) {
                SongState.Failed(error.message.orEmpty())
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                SongState.Failed(SongFailure.Failed.text)
            }
        }
    }

    fun close() {
        search?.cancel()
        state = null
    }
}
