package app.pluuu.player.core

import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Punkt 27 aus dem Fehlerbericht: Eine Pause kam einmal nicht rechtzeitig beim Server an. */
class ReportLineTest {
    @Test
    fun anOldReportNeverOvertakesANewOne() = onSurface { scope ->
        val line = ReportLine(scope)
        val arrived = mutableListOf<String>()
        var state = "läuft"
        val slow = CompletableDeferred<Unit>()
        line.send { arrived += "Start" }
        // Diese Meldung hängt unterwegs. Der Server bekommt sie erst, wenn sie durch ist.
        line.update { state.let { sent -> slow.await(); arrived += sent } }
        settle()
        state = "pausiert"
        repeat(5) { line.update { arrived += state } }
        settle()
        assertEquals(listOf("Start"), arrived)
        slow.complete(Unit)
        until("Beide sind da") { arrived.size == 3 }
        settle()
        assertEquals(listOf("Start", "läuft", "pausiert"), arrived)
    }

    @Test
    fun theEndComesLastAndAFailureBlocksNothing() = onSurface { scope ->
        val line = ReportLine(scope)
        val arrived = mutableListOf<String>()
        val slow = CompletableDeferred<Unit>()
        line.update { slow.await(); arrived += "Stand" }
        val end = line.send { arrived += "Ende" }
        line.send { arrived += "Neuer Film" }
        line.update { arrived += "Neuer Stand" }
        settle()
        assertTrue(arrived.isEmpty())
        slow.complete(Unit)
        assertTrue(end.await())
        until("Alles ist da") { arrived.size == 4 }
        assertEquals(listOf("Stand", "Ende", "Neuer Film", "Neuer Stand"), arrived)
        assertFalse(line.send { error("Server weg") }.await())
        assertTrue(line.send { }.await())
    }
}
