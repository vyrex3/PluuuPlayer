package app.pluuu.player.core

import app.pluuu.kit.JellyfinItem
import java.time.Instant
import kotlinx.coroutines.async
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** Punkte 17 und 18 aus dem Fehlerbericht. */
class RecordingCenterTest {
    private val server = FakeServer()
    private val center = RecordingCenter(server.client())
    private val channel = JellyfinItem(id = "c0", name = "Nordfunk 1", type = "TvChannel")
    private fun timers(vararg ids: String) {
        val now = Instant.now()
        server.answers["GET /LiveTv/Timers"] =
            FakeServer.Answer(ids.joinToString(",", """{"Items":[""", "]}") { """{"Id":"$it","ChannelId":"c0","Status":"InProgress","StartDate":"${now.minusSeconds(60)}","EndDate":"${now.plusSeconds(3600)}"}""" })
    }

    @Test
    fun aLateListDoesNotBringBackACancelledTimer() = onSurface {
        timers("t1")
        center.open()
        val timer = center.running("c0")!!
        // Die alte Liste ist noch unterwegs, während die Aufnahme gestrichen wird.
        val gate = server.hold("GET /LiveTv/Timers")
        val old = async { center.open(isForced = true) }
        until("Die alte Abfrage läuft") { server.count("GET /LiveTv/Timers") == 2 }
        val cancelling = async { center.cancel(timer) }
        until("Gestrichen") { server.count("DELETE /LiveTv/Timers/t1") == 1 }
        timers()
        settle()
        settle()
        gate.countDown()
        old.await()
        cancelling.await()
        settle()
        assertNull("Die gestrichene Aufnahme steht wieder da", center.running("c0"))
    }

    @Test
    fun aFailedReloadDoesNotBringBackACancelledTimer() = onSurface {
        timers("t1")
        center.open()
        server.answers["GET /LiveTv/Timers"] = FakeServer.Answer("", 503)
        center.cancel(center.running("c0")!!)
        assertNull(center.running("c0"))
        // Und beim nächsten Öffnen fragt die App gleich wieder nach, statt eine Minute zu warten.
        timers()
        center.open()
        assertEquals(0, center.timers?.size)
        assertNull(center.failure)
    }

    @Test
    fun twoQuickPressesRecordOnce() = onSurface {
        timers()
        center.open()
        val gate = server.hold("GET /LiveTv/Timers/Defaults")
        server.answers["GET /LiveTv/Timers/Defaults"] = FakeServer.Answer("{}")
        val first = async { center.toggle(channel) }
        until("Die erste Anfrage läuft") { server.count("GET /LiveTv/Timers/Defaults") == 1 }
        assertNull("Der zweite Druck darf nichts auslösen", center.toggle(channel))
        gate.countDown()
        assertNotNull(first.await())
        assertEquals(1, server.asked.count { it.startsWith("POST /LiveTv/Timers") })
        // Danach geht es wieder.
        assertNotNull(center.toggle(channel))
    }

    /** Ist die Liste noch unbekannt, könnte schon eine Aufnahme laufen. */
    @Test
    fun anUnknownListIsAskedFirst() = onSurface {
        timers("t1")
        center.toggle(channel)
        assertEquals(1, server.count("DELETE /LiveTv/Timers/t1"))
        assertEquals(0, server.asked.count { it.startsWith("POST /LiveTv/Timers") })
    }

    @Test
    fun withoutAListNothingIsRecordedTwice() = onSurface {
        server.answers["GET /LiveTv/Timers"] = FakeServer.Answer("", 503)
        assertNotNull(center.toggle(channel))
        assertEquals(0, server.asked.count { it.startsWith("POST /LiveTv/Timers") })
    }
}
