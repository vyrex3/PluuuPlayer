package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Die beste Tonspur in derselben Sprache. Dieselben Prüfungen gibt es für iPhone und Windows. */
class AudioTrackTest {
    private fun track(id: Int, language: String?, codec: String, profile: String? = null, channels: Int = 6, isDefault: Boolean = false, atmos: Boolean = false, special: Boolean = false) =
        AudioTrack(id, language, codec, profile, channels, isDefault, atmos, "DTS:X" in profile.orEmpty(), special)

    private fun best(tracks: List<AudioTrack>, from: Int? = null, language: String = "") = AudioTrack.better(from, language, tracks)

    @Test
    fun bestOfTheSameLanguage() {
        val film = listOf(
            track(1, "ger", "ac3", isDefault = true), track(2, "deu", "truehd", "Dolby TrueHD + Dolby Atmos", 8, atmos = true), track(3, "eng", "truehd", null, 8),
            track(4, "ger", "dts", "DTS-HD MA"), track(5, "ger", "truehd", null, 8, special = true),
        )
        assertEquals(2, best(film))
        assertEquals(2, best(film, from = 1))
        assertNull("Die beste läuft schon.", best(film, from = 2))
        assertNull("Englisch hat nur eine Spur.", best(film, language = "en"))
        assertEquals("Vom Kommentar geht es zum Film.", 2, best(film, from = 5))
        assertEquals(3, best(listOf(track(1, "de", "eac3", isDefault = true), track(2, "de", "dca", "DTS-HD MA"), track(3, "de", "dca", "DTS-HD MA + DTS:X", 8))))
    }

    @Test
    fun staysWhenItIsNotSure() {
        // Ein verlustfreies Stereo ersetzt kein 5.1.
        assertNull(best(listOf(track(1, "jpn", "ac3", isDefault = true), track(2, "jpn", "flac", null, 2))))
        assertEquals(2, best(listOf(track(1, "jpn", "aac", null, 2, isDefault = true), track(2, "jpn", "flac", null, 2))))
        // Ohne Angabe der Sprache bleibt es, wie es ist.
        assertNull(best(listOf(track(1, null, "ac3", isDefault = true), track(2, null, "truehd"))))
        assertNull(best(listOf(track(1, "ger", "ac3", isDefault = true), track(2, null, "truehd"))))
        assertNull(best(emptyList()))
    }
}
