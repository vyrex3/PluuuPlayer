package app.pluuu.player.core

import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.player.views.SeriesModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Fehler 4, 6 und 9 vom 31.12.2026. Dieselben Prüfungen gibt es in C# und Swift. */
class AccountTest {
    private val server = FakeServer()

    private suspend fun fails(request: suspend () -> Unit) = try {
        request()
        false
    } catch (_: JellyfinException) {
        true
    }

    @Test
    fun onlyATokenRefusedEverywhereEndsTheSession() = onSurface {
        var refusals = 0
        val client = server.client().apply { refused = { refusals++ } }
        server.answers["GET /Items/f1"] = FakeServer.Answer("", 401)
        assertTrue(fails { client.item("f1") })
        assertEquals(1, refusals)
        assertFalse("Nur eine Adresse lehnt ab", client.isSignedOut())
        server.answers["GET /Users/Me"] = FakeServer.Answer("", 503)
        assertFalse("Ein kranker Server meldet niemanden ab", client.isSignedOut())
        server.answers["GET /Users/Me"] = FakeServer.Answer("", 401)
        assertTrue(client.isSignedOut())
        assertEquals("Die Nachfrage löste selbst eine neue aus", 1, refusals)
        // Ein falsches Passwort ist keine abgelaufene Anmeldung.
        val guest = JellyfinClient(client.baseUrl, client.info, null, server.http).apply { refused = { refusals++ } }
        server.answers["POST /Users/AuthenticateByName"] = FakeServer.Answer("", 401)
        assertTrue(fails { guest.signIn("nela", "falsch") })
        assertEquals(1, refusals)
    }

    @Test
    fun downloadsBelongToTheirAccount() {
        val (nela, theo) = accountOf(server.client("nela")) to accountOf(server.client("theo"))
        assertNotNull(nela)
        assertNull(accountOf(null))
        fun load(id: String, owner: String?, state: DownloadState) = Download(JellyfinItem(id = id), "$id-$owner", owner, state = state)
        val before = listOf(load("alt", null, DownloadState.Finished), load("f1", nela, DownloadState.Loading), load("f2", nela, DownloadState.Finished), load("f1", theo, DownloadState.Paused))
        val after = before.handedTo(theo)
        assertEquals("Alte Downloads bekommt, wer sich anmeldet", listOf("alt", "f1"), after.filter { it.belongsTo(theo) }.map { it.id })
        assertEquals("Der Download von Nela wartet auf Nela", DownloadState.Waiting, after.first { it.owner == nela }.state)
        assertEquals("Fertiges bleibt fertig", DownloadState.Finished, after.first { it.id == "f2" }.state)
        val away = after.handedTo(null)
        assertTrue("Abgemeldet sieht niemand etwas", away.none { it.belongsTo(null) })
        assertEquals(listOf("f1", "f2"), away.handedTo(nela).filter { it.belongsTo(nela) }.map { it.id })
    }

    @Test
    fun episodesComeBackAfterAFailure() = onSurface {
        server.answers["GET /Shows/s1/Seasons"] = FakeServer.Answer("""{"Items":[{"Id":"st1","Name":"Staffel 1","IndexNumber":1}]}""")
        server.answers["GET /Shows/s1/Episodes"] = FakeServer.Answer("", 503)
        val series = SeriesModel(server.client(), JellyfinItem(id = "s1", name = "Serie", type = "Series"))
        series.load()
        assertNull(series.episodes)
        assertNotNull("Niemand erfährt, warum nichts kommt", series.problem)
        server.answers["GET /Shows/s1/Episodes"] = FakeServer.Answer("""{"Items":[{"Id":"a1","Name":"Folge","Type":"Episode"}]}""")
        series.select(series.selected!!)
        assertEquals(listOf("a1"), series.episodes?.map { it.id })
        assertNull(series.problem)
    }
}
