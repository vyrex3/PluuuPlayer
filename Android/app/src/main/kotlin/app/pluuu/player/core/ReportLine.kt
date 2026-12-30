package app.pluuu.player.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async

/**
 * Meldungen über die Wiedergabe gehen der Reihe nach an den Server. Sonst kann ein altes „läuft“ nach einem neuen „pausiert“ ankommen, und andere Geräte
 * sehen bis zu zehn Sekunden das Falsche. Läuft auf dem Thread der Oberfläche.
 */
class ReportLine(private val scope: CoroutineScope) {
    private var last: Job? = null
    private var isWaiting = false

    /** Anfang und Ende. Das Ergebnis sagt, ob der Server es weiß. */
    fun send(report: suspend () -> Unit): Deferred<Boolean> {
        isWaiting = false
        return add(report)
    }

    /** Zwischenstand. [report] liest ihn erst, wenn es an der Reihe ist. Wartet schon einer, reicht dieser. */
    fun update(report: suspend () -> Unit) {
        if (isWaiting) return
        isWaiting = true
        add {
            isWaiting = false
            report()
        }
    }

    private fun add(report: suspend () -> Unit): Deferred<Boolean> {
        val before = last
        return scope.async {
            before?.join()
            attempt { report() } != null
        }.also { last = it }
    }
}
