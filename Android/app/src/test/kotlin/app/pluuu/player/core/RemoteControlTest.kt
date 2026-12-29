package app.pluuu.player.core

import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.RemoteDevice
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Punkte 02, 19 und 32 aus dem Fehlerbericht. */
class RemoteControlTest {
    private val server = FakeServer()
    private var client: JellyfinClient? = server.client()
    private fun sessions(vararg devices: String) {
        server.answers["GET /Sessions"] = FakeServer.Answer("[${devices.joinToString(",") { it.dropLast(1) + ",\"SupportsRemoteControl\":true}" }}]")
    }
    private val film = JellyfinItem(id = "f1", name = "Salzwind", type = "Movie")

    @Test
    fun neverJumpsToAnotherDevice() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        remote.choose(RemoteDevice(id = "a", deviceName = "Wohnzimmer"))
        sessions("""{"Id":"b","DeviceName":"Küche"}""")
        remote.look()
        assertEquals("a", remote.target?.id)
        sessions("""{"Id":"b","DeviceName":"Küche","DeviceId":""}""")
        remote.look()
        assertEquals("a", remote.target?.id)
    }

    @Test
    fun followsTheSameDeviceAfterARestart() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        remote.choose(RemoteDevice(id = "a", deviceId = "tv", deviceName = "Wohnzimmer"))
        sessions("""{"Id":"b","DeviceId":"handy"}""", """{"Id":"c","DeviceId":"tv"}""")
        remote.look()
        assertEquals("c", remote.target?.id)
    }

    @Test
    fun signingOutForgetsEverything() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        sessions("""{"Id":"a","DeviceId":"tv"}""")
        remote.look()
        assertEquals(1, remote.devices?.size)
        // Die nächste Antwort ist noch unterwegs, während sich der Benutzer abmeldet.
        val gate = server.hold("GET /Sessions")
        remote.choose(RemoteDevice(id = "a", deviceId = "tv"))
        until("Die Abfrage läuft") { server.count("GET /Sessions") == 2 }
        client = null
        remote.forget()
        gate.countDown()
        settle()
        assertNull(remote.target)
        assertNull("Die Liste des alten Kontos ist wieder da", remote.devices)
    }

    @Test
    fun aLateEpisodeDoesNotStartOnANewDevice() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        val found = CompletableDeferred<JellyfinItem?>()
        val answers = mutableListOf<Result<JellyfinItem?>>()
        remote.choose(RemoteDevice(id = "a", deviceId = "tv"))
        remote.pick({ found.await() }) { answers += it }
        settle()
        remote.choose(RemoteDevice(id = "b", deviceId = "handy"))
        found.complete(film)
        settle()
        assertEquals(0, server.asked.count { it.startsWith("POST /Sessions/") && "/Playing" in it })
        assertTrue(answers.isEmpty())
    }

    @Test
    fun theLatestPickWins() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        val slow = CompletableDeferred<JellyfinItem?>()
        remote.choose(RemoteDevice(id = "a", deviceId = "tv"))
        remote.pick({ slow.await() }) {}
        settle()
        remote.pick({ film }) {}
        until("Der Film ist bestellt") { server.count("POST /Sessions/a/Playing") == 1 }
        slow.complete(film.copy(id = "alt"))
        settle()
        assertEquals(1, server.count("POST /Sessions/a/Playing"))
    }

    @Test
    fun aNetworkErrorIsNotAnEmptySeries() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        val answers = mutableListOf<Result<JellyfinItem?>>()
        remote.choose(RemoteDevice(id = "a", deviceId = "tv"))
        remote.pick({ throw JellyfinException("Der Server antwortet nicht.") }) { answers += it }
        until("Antwort") { answers.isNotEmpty() }
        assertTrue(answers[0].isFailure)
        remote.pick({ null }) { answers += it }
        until("Zweite Antwort") { answers.size == 2 }
        assertTrue(answers[1].isSuccess)
    }

    @Test
    fun aFailureStaysReadableButNotForAnotherDevice() = onSurface { scope ->
        val remote = RemoteControl(scope) { client }
        sessions("""{"Id":"a","DeviceId":"tv"}""")
        server.answers["POST /Sessions/a/Command"] = FakeServer.Answer("", 500)
        remote.choose(RemoteDevice(id = "a", deviceId = "tv"))
        remote.press("SetVolume", "Volume" to "50")
        until("Fehler") { remote.failure != null }
        remote.look()
        assertNotNull("Die Meldung verschwand sofort", remote.failure)
        remote.choose(RemoteDevice(id = "b", deviceId = "handy"))
        assertNull(remote.failure)
    }
}
