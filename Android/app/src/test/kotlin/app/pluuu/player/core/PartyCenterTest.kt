package app.pluuu.player.core

import app.pluuu.kit.JellyfinItem
import app.pluuu.player.player.PlayerWish
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Punkte 10, 11, 12 und 15 aus dem Fehlerbericht. */
class PartyCenterTest {
    private class FakePlayer : PartyPlayer {
        override var itemId: String? = null
        override var isOpen = false
        override var position = 0.0
        override var isPaused = true
        override var hasPicture = true
        override var isBuffering = false
        override var isFinished = false
        override var hasFailed = false
        override var startsPaused = false
        override var wishes: ((PlayerWish) -> Boolean)? = null
        val said = mutableListOf<String>()
        val pauses = mutableListOf<Boolean>()

        override fun refresh() = Unit
        override fun applyPause(isPaused: Boolean) {
            pauses += isPaused
            this.isPaused = isPaused
        }
        override fun applySeek(seconds: Double) { position = seconds }
        override fun applySpeed(speed: Float) = Unit
        override fun open(item: JellyfinItem, startSeconds: Double) {
            itemId = item.id
            isOpen = true
            position = startSeconds
        }
        override fun say(text: String) { said += text }
        fun close() {
            isOpen = false
            itemId = null
        }
    }

    private val server = FakeServer().apply {
        answers["GET /Items/*"] = FakeServer.Answer("""{"Id":"f1","Name":"Salzwind","Type":"Movie"}""")
        answers["GET /Users/*"] = FakeServer.Answer("""{"Id":"f1","Name":"Salzwind","Type":"Movie","Policy":{"SyncPlayAccess":"CreateAndJoinGroups"}}""")
    }
    private val player = FakePlayer()

    private fun news(type: String, data: String) = Json.parseToJsonElement("""{"Type":"$type","GroupId":"g1","Data":$data}""")
    private fun queue(item: String, entry: String, at: Instant = Instant.now()) =
        news("PlayQueue", """{"Reason":"NewPlaylist","LastUpdate":"$at","Playlist":[{"ItemId":"$item","PlaylistItemId":"$entry"}],"PlayingItemIndex":0,"StartPositionTicks":0,"IsPlaying":true}""")
    private fun command(name: String, entry: String) = Json.parseToJsonElement("""{"Command":"$name","PlaylistItemId":"$entry","When":"${Instant.now()}","PositionTicks":0,"EmittedAt":"${Instant.now()}"}""")

    private suspend fun joined(scope: CoroutineScope): PartyCenter {
        val party = PartyCenter(player, scope)
        party.join(server.client(), "ABCDE")
        until("Beigetreten") { party.isActive }
        return party
    }

    private suspend fun watching(scope: CoroutineScope): PartyCenter {
        val party = joined(scope)
        party.receive("SyncPlayGroupUpdate", queue("f1", "e1"))
        until("Der Film ist offen") { player.isOpen }
        return party
    }

    @Test
    fun returnSurvivesAFailure() = onSurface { scope ->
        val party = watching(scope)
        player.close()
        assertTrue(party.canReturn)
        server.answers["GET /SyncPlay/List"] = FakeServer.Answer("", 503)
        party.comeBack()
        until("Die Gruppen wurden abgefragt") { server.count("GET /SyncPlay/List") == 2 }
        settle()
        assertTrue("Der Knopf zum Wiedereinsteigen ist weg", party.canReturn)
        assertNotNull("Niemand erfährt, warum es nicht ging", party.failure)
        // Danach klappt es, und der alte Hinweis verschwindet.
        server.answers.remove("GET /SyncPlay/List")
        party.comeBack()
        until("Wieder dabei") { server.count("POST /SyncPlay/Join") == 2 }
        settle()
        assertNull(party.failure)
        party.leave()
        assertFalse(party.canReturn)
    }

    @Test
    fun failedReturnKeepsANewerQueue() = onSurface { scope ->
        val party = watching(scope)
        player.close()
        server.answers["GET /SyncPlay/List"] = FakeServer.Answer("", 503)
        val gate = server.hold("GET /SyncPlay/List")
        party.comeBack()
        until("Die Abfrage hängt") { server.count("GET /SyncPlay/List") == 2 }
        party.receive("SyncPlayGroupUpdate", queue("f9", "e9", Instant.now().plusSeconds(1)))
        until("Der neue Film ist offen") { player.isOpen }
        gate.countDown()
        settle()
        player.itemId = "f9"
        party.receive("SyncPlayCommand", command("Unpause", "e9"))
        until("Der neue Eintrag gilt") { false in player.pauses }
    }

    private val ignored get() = server.asked.filter { it.startsWith("POST /SyncPlay/SetIgnoreWait") }.map { "true" in it }

    /** Fehler 3 vom 31.12.2026: Sonst warten alle anderen endlos. */
    @Test
    fun groupDoesNotWaitForAMissingTitle() = onSurface { scope ->
        val party = joined(scope)
        // Der vorige Film läuft hier noch und wäre bereit.
        player.itemId = "alt"
        player.isOpen = true
        player.isPaused = false
        server.answers["GET /Items/f7"] = FakeServer.Answer("", 404)
        party.receive("SyncPlayGroupUpdate", queue("f7", "e7"))
        until("Die Gruppe wartet nicht mehr") { ignored == listOf(true) }
        delay(900)
        assertEquals("Der vorige Film meldete „bereit“ für den neuen", 0, server.count("POST /SyncPlay/Ready"))
        assertTrue(player.isPaused)
        assertEquals(1, player.said.size)
        party.receive("SyncPlayGroupUpdate", queue("f1", "e1", Instant.now().plusSeconds(1)))
        until("Beim nächsten Titel wieder dabei") { ignored == listOf(true, false) && server.count("POST /SyncPlay/Ready") == 1 }
        party.leave()
    }

    @Test
    fun groupDoesNotWaitForAFailedPlayer() = onSurface { scope ->
        player.hasPicture = false
        player.hasFailed = true
        val party = watching(scope)
        until("Die Gruppe wartet nicht mehr") { ignored == listOf(true) }
        delay(600)
        assertEquals(listOf(true), ignored)
        assertEquals(0, server.count("POST /SyncPlay/Ready"))
        player.hasPicture = true
        player.hasFailed = false
        until("Nach einem neuen Versuch wieder dabei") { ignored == listOf(true, false) && server.count("POST /SyncPlay/Ready") == 1 }
        party.leave()
    }

    private val episode = JellyfinItem(id = "a1", name = "Folge", type = "Episode", seriesId = "s1")

    @Test
    fun lateEpisodesAreNotSentAfterLeaving() = onSurface { scope ->
        val party = joined(scope)
        val gate = server.hold("GET /Shows/s1/Episodes")
        party.play(episode, 0.0)
        until("Die Folgen werden geladen") { server.count("GET /Shows/s1/Episodes") == 1 }
        party.leave()
        gate.countDown()
        settle()
        assertEquals("Nach dem Verlassen ging noch ein Auftrag ab", 0, server.count("POST /SyncPlay/SetNewQueue"))
        assertEquals(emptyList<String>(), player.said)
    }

    @Test
    fun theLatestWishWins() = onSurface { scope ->
        val party = joined(scope)
        val gate = server.hold("GET /Shows/s1/Episodes")
        party.play(episode, 0.0)
        until("Die Folgen werden geladen") { server.count("GET /Shows/s1/Episodes") == 1 }
        party.play(JellyfinItem(id = "b1", name = "Film", type = "Movie"), 0.0)
        until("Der Film ist bestellt") { server.count("POST /SyncPlay/SetNewQueue") == 1 }
        gate.countDown()
        settle()
        val orders = server.asked.filter { it.startsWith("POST /SyncPlay/SetNewQueue") }
        assertEquals(1, orders.size)
        assertTrue("b1" in orders[0])
    }

    @Test
    fun leavingStopsAPendingJoin() = onSurface { scope ->
        val party = PartyCenter(player, scope)
        val gate = server.hold("GET /Users/Me")
        party.join(server.client(), "ABCDE")
        until("Die Rechte werden abgefragt") { server.count("GET /Users/Me") == 1 }
        party.leave()
        gate.countDown()
        settle()
        assertEquals(PartyPhase.None, party.phase)
        assertEquals("Nach dem Abbrechen trat die App noch bei", 0, server.count("POST /SyncPlay/Join"))
        assertNull(party.failure)
    }

    @Test
    fun aNewPartyIsNotTouchedByAnOldAnswer() = onSurface { scope ->
        val party = PartyCenter(player, scope)
        val gate = server.hold("GET /Users/Me")
        party.join(server.client(), "ZZZZZ")
        until("Die Rechte werden abgefragt") { server.count("GET /Users/Me") == 1 }
        party.leave()
        party.join(server.client(), "ABCDE")
        until("In der neuen Party") { party.isActive }
        gate.countDown()
        settle()
        assertTrue("Die alte Antwort hat die neue Party beendet", party.isActive)
        assertEquals("ABCDE", party.code)
        assertNull(party.failure)
    }

    /** Ohne Bild-in-Bild soll im Hintergrund nichts anlaufen, auch wenn die anderen weiterschauen. */
    @Test
    fun staysSilentInTheBackground() = onSurface { scope ->
        val party = watching(scope)
        player.pauses.clear()
        player.applyPause(true)
        party.goAway()
        party.receive("SyncPlayCommand", command("Unpause", "e1"))
        settle()
        assertFalse("Der Film lief im Hintergrund wieder an", false in player.pauses)
        assertEquals(1, server.asked.count { it.startsWith("POST /SyncPlay/SetIgnoreWait") && "true" in it })
        // Zurück in der App steigt sie genau einmal wieder ein.
        party.comeBack()
        until("Wieder dabei") { server.count("POST /SyncPlay/Join") == 2 }
        party.receive("SyncPlayGroupUpdate", queue("f1", "e2", Instant.now().plusSeconds(1)))
        settle()
        player.itemId = "f1"
        party.receive("SyncPlayCommand", command("Unpause", "e2"))
        until("Der Film läuft wieder") { false in player.pauses }
        party.leave()
    }
}
