package app.pluuu.player.core

import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinItem
import kotlinx.coroutines.async
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Punkte 01 und 33 aus dem Fehlerbericht. Dieselben Prüfungen gibt es in C# und Swift. */
class OfflineProgressTest {
    private val server = FakeServer()
    private var downloads = listOf("f1", "f2").map { Download(JellyfinItem(id = it, name = it), it, state = DownloadState.Finished) }
    private var client: JellyfinClient? = null
    private val progress = OfflineProgress({ downloads }, { id, change -> downloads = downloads.map { if (it.id == id) change(it) else it } }) { client }
    private fun item(id: String) = downloads.first { it.id == id }.item
    private val sent get() = server.asked.filter { it.startsWith("POST /Sessions/Playing/Stopped") || it.startsWith("POST /UserPlayedItems") }

    @Test
    fun progressStaysWithItsAccount() = onSurface {
        val (nela, theo) = server.client("nela") to server.client("theo")
        client = nela
        progress.remember(45.0, 600.0, item("f1"), nela)
        progress.remember(590.0, 600.0, item("f2"), nela)
        client = null
        progress.sync()
        client = theo
        progress.sync()
        assertEquals("Theo bekam Nelas Fortschritt", emptyList<String>(), sent)
        assertNull(progress.position("f1"))
        // Zurück bei Nela kommt alles genau einmal an.
        client = nela
        progress.sync()
        assertEquals(1, sent.count { "Stopped" in it && "450000000" in it })
        assertEquals(1, sent.count { "UserPlayedItems/f2" in it })
        progress.sync()
        assertEquals(2, sent.size)
    }

    @Test
    fun lateAnswerKeepsNewerProgress() = onSurface {
        val nela = server.client()
        client = nela
        progress.remember(45.0, 600.0, item("f1"), nela)
        val gate = server.hold("POST /Sessions/Playing/Stopped")
        val sending = async { progress.sync() }
        until("Die Meldung ist unterwegs") { sent.size == 1 }
        progress.remember(90.0, 600.0, item("f1"), nela)
        gate.countDown()
        sending.await()
        assertEquals(90.0, progress.position("f1") ?: 0.0, 0.01)
        progress.sync()
        assertTrue("900000000" in sent.last())
        assertNull(progress.position("f1"))
    }

    /** Vor 0.11 stand nicht dabei, wessen Fortschritt es ist. Dann geht er an niemanden, weiterschauen kann man trotzdem. */
    @Test
    fun oldProgressIsNotSent() = onSurface {
        downloads = downloads.map { it.copy(position = 77.0) }
        client = server.client("theo")
        progress.sync()
        assertEquals(emptyList<String>(), sent)
        assertEquals(77.0, progress.position("f1") ?: 0.0, 0.01)
    }

    @Test
    fun failureKeepsProgress() = onSurface {
        val nela = server.client()
        client = nela
        progress.remember(45.0, 600.0, item("f1"), nela)
        server.answers["POST /Sessions/Playing/Stopped"] = FakeServer.Answer("", 503)
        progress.sync()
        assertEquals(45.0, progress.position("f1") ?: 0.0, 0.01)
        server.answers.clear()
        progress.sync()
        assertNull(progress.position("f1"))
    }
}
