package app.pluuu.player.core

import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Punkt 20 aus dem Fehlerbericht: umschalten, bevor die Senderliste je geladen wurde. */
class LiveModelTest {
    private val server = FakeServer().apply {
        answers["GET /LiveTv/Channels"] = FakeServer.Answer("""{"Items":[{"Id":"c0","Name":"Eins","ChannelNumber":"1"},{"Id":"c1","Name":"Zwei","ChannelNumber":"2"}],"TotalRecordCount":2}""")
        answers["GET /LiveTv/GuideInfo"] = FakeServer.Answer("{}")
    }

    @Before
    fun ownFolder() = Folders.use(Files.createTempDirectory("pluuu").toFile())

    @Test
    fun waitsForTheList() = onSurface { scope ->
        val model = LiveModel(server.client(), scope)
        val gate = server.hold("GET /LiveTv/Channels")
        assertEquals(null, model.neighbor("c0", 1))
        var found: String? = null
        val waiting = scope.launchTest { model.whenOpen(); found = model.neighbor("c0", 1)?.id }
        until("Die Liste lädt") { server.count("GET /LiveTv/Channels") == 1 }
        settle()
        assertEquals(null, found)
        gate.countDown()
        waiting.join()
        assertEquals("c1", found)
        assertEquals(1, server.count("GET /LiveTv/Channels"))
    }

    @Test
    fun givesUpOnAnEmptyOrBrokenList() = onSurface { scope ->
        server.answers["GET /LiveTv/Channels"] = FakeServer.Answer("""{"Items":[],"TotalRecordCount":0}""")
        assertTrue(LiveModel(server.client(), scope).whenOpen().isEmpty())
        server.answers["GET /LiveTv/Channels"] = FakeServer.Answer("", 503)
        assertTrue(LiveModel(server.client(), scope).whenOpen().isEmpty())
    }
}
