package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dieselben Prüfungen gibt es in C# und Swift. */
class CatalogTest {
    private fun found(server: String, address: String?) = CatalogClient.locate(server, address)?.toString()?.trimEnd('/')

    /** Die Erweiterung bekommt das Jellyfin-Token. Deshalb darf sie nur auf demselben Rechner liegen. */
    @Test
    fun extensionIsOnTheSameMachine() {
        assertEquals("https://film.example:8790", found("https://film.example:8096", ""))
        assertEquals("http://192.168.1.5:8790", found("http://192.168.1.5:8096", null))
        assertEquals("https://film.example:9000", found("https://film.example", "film.example:9000"))
        assertNull(found("https://film.example:8096", "https://boese.example:8790"))
        assertNull(found("https://film.example:8096", "https://film.example.boese.example"))
        assertNull(found("https://film.example:8096", "https://film.example@boese.example"))
        assertNull(found("https://film.example:8096", "http://film.example:8790"))
    }

    @Test
    fun germanInAnySpelling() {
        for (language in listOf("de", "deu", "ger", "German", "Deutsch", "de-DE", "de-AT", "de-CH")) assertEquals(language, "DE", VersionInfo.languageCode(language))
    }

    @Test
    fun futureEpisodesWait() {
        assertTrue(CatalogEpisode(1, 2, date = "2027-01-08").isUpcoming("2026-12-31"))
        assertFalse(CatalogEpisode(1, 1, date = "2026-12-31").isUpcoming("2026-12-31"))
        assertFalse("Ohne Angabe ist nichts ausgeschlossen", CatalogEpisode(1, 1).isUpcoming("2026-12-31"))
    }

    @Test
    fun errorsAreReadable() {
        assertEquals("Zugriffslimit erreicht. Versuch es in 30 Sekunden noch einmal.", CatalogException("limit", 30).message)
        assertTrue("Stunden" in CatalogException.describe("noSource", 7200))
        assertEquals("Suche passende Quelle …", CatalogAnswer("searching").text)
    }
}
