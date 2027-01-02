package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Anmeldung am Fernseher mit dem QR-Code. Das feste Beispiel prüfen auch iPhone und Apple TV, damit beide dieselbe Sprache sprechen. */
class HandoverTest {
    private val key = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
    private val sealed = "AQIDBAUGBwgJCgsMfsgpsJ7imeUpgFllcX2DRCswldy7TySqyjqXBqSUF6fnyt-aKJjdrYOOlsewtYw08tR10eypBkEGTTz9X3xB30hHtuO1HwsLj4KG5Zf0"

    @Test
    fun readsTheSharedExample() {
        val handover = Handover.read("pluuuplayer://tv?dienst=anilist&geraet=tv-1&name=Wohnzimmer%20TV&schluessel=$key")!!
        assertEquals(listOf(TrackerService.AniList, "tv-1", "Wohnzimmer TV"), listOf(handover.service, handover.deviceId, handover.deviceName))
        assertEquals("pluuuplayer://tv?dienst=anilist&geraet=tv-1&name=Wohnzimmer%20TV&schluessel=$key", handover.link)
        assertEquals(TrackerToken("abc.DEF-123", expiresAt = 1_800_000_000), handover.open(sealed))
    }

    @Test
    fun onlyTheRightScreenCanReadIt() {
        val screen = Handover(TrackerService.AniList, "tv-1", "Küche & Flur")
        val phone = Handover.read(screen.link)!!
        assertEquals("Küche & Flur", phone.deviceName)
        val message = phone.seal(TrackerToken("geheim", expiresAt = 5))
        assertFalse("geheim" in message)
        assertEquals("geheim", screen.open(message)?.accessToken)
        assertNull(Handover(TrackerService.AniList, "tv-1", "Küche").open(message))
        for (broken in listOf("", "abc", "kein Base64!", message.dropLast(4), message.reversed())) assertNull(broken, screen.open(broken))
        // Zweimal dasselbe sieht nie gleich aus.
        assertTrue(message != phone.seal(TrackerToken("geheim", expiresAt = 5)))
    }

    @Test
    fun myAnimeListCanRenewItself() {
        val screen = Handover(TrackerService.MyAnimeList, "tv-1", "Küche")
        val token = TrackerToken("kurz", "lang", 1_800_000_000)
        assertEquals(token, screen.open(Handover.read(screen.link)!!.seal(token)))
        assertFalse(TrackerService.MyAnimeList.sharesSignIn)
        assertTrue(TrackerService.AniList.sharesSignIn)
    }

    @Test
    fun ignoresOtherLinks() {
        for (link in listOf("pluuuplayer://anilist#access_token=x", "https://tv?dienst=anilist", "pluuuplayer://tv?dienst=anilist&geraet=tv&schluessel=kurz", "pluuuplayer://tv?dienst=netflix&geraet=tv&schluessel=$key")) {
            assertNull(link, Handover.read(link))
        }
    }

    @Test
    fun codesCarryTheNumberWhereTheServiceAllowsIt() {
        fun code(address: String) = DeviceCode("d", "5055CC52", address, 600, 5)
        assertEquals("https://trakt.tv/activate/5055CC52" to "trakt.tv/activate", code("https://trakt.tv/activate").let { it.scanUrl to it.shortAddress })
        assertEquals("https://simkl.com/pin/5055CC52" to "simkl.com/pin", code("https://simkl.com/pin/5055CC52").let { it.scanUrl to it.shortAddress })
        assertEquals("https://wetrakr.com/link?code=5055CC52" to "wetrakr.com/link", code("https://wetrakr.com/link?code=5055CC52").let { it.scanUrl to it.shortAddress })
    }
}
