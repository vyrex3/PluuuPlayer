package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dieselben Prüfungen gibt es in C# und Swift. */
class ChaptersTest {
    @Test
    fun tidiesChapters() {
        val found = Chapters.tidy(
            listOf(Triple(600.0, "Chapter 2", null), Triple(0.0, "Der Anfang", "a"), Triple(600.4, "Doppelt", null), Triple(1200.0, "00:20:00.000", null), Triple(1800.0, " Finale ", null), Triple(3599.5, "Zu spät", null), Triple(-1.0, "Zu früh", null)), 3600.0,
        )
        assertEquals(listOf(Chapter(0.0, "Der Anfang", "a"), Chapter(600.0, "Kapitel 2"), Chapter(1200.0, "Kapitel 3"), Chapter(1800.0, "Finale")), found)
        assertTrue(Chapters.tidy(listOf(Triple(0.0, "Film", null)), 3600.0).isEmpty())
        assertEquals("Kapitel 1", Chapters.tidy(listOf(Triple(0.0, null, null), Triple(10.0, "", null)), 0.0)[0].title)
        assertEquals("7 Tage", Chapters.tidy(listOf(Triple(0.0, "7 Tage", null), Triple(10.0, "2", null)), 0.0)[0].title)
    }

    @Test
    fun splitsWithoutChapters() {
        assertTrue(Chapters.sections(500.0).isEmpty())
        assertEquals(listOf(0.0, 300.0, 600.0, 900.0, 1200.0), Chapters.sections(1440.0).map { it.start })
        assertEquals(12 to Chapter(6600.0, "Abschnitt 12"), Chapters.sections(7200.0).size to Chapters.sections(7200.0).last())
    }

    @Test
    fun stepsLikeADisc() {
        val chapters = listOf(Chapter(10.0, "A"), Chapter(100.0, "B"), Chapter(200.0, "C"))
        assertEquals(listOf(-1, 0, 0, 1, 2), listOf(0.0, 10.0, 99.0, 100.0, 900.0).map { Chapters.current(chapters, it) })
        assertEquals(listOf(10.0, 100.0, 200.0, null), listOf(0.0, 50.0, 150.0, 250.0).map { Chapters.step(chapters, it, 1) })
        // Kurz nach dem Anfang geht es ins vorige, später erst an den Anfang des laufenden.
        assertEquals(listOf(0.0, 0.0, 10.0, 100.0, 100.0), listOf(5.0, 12.0, 102.0, 150.0, 203.0).map { Chapters.step(chapters, it, -1) })
        assertNull(Chapters.step(emptyList(), 5.0, 1))
    }

    @Test
    fun readsServerChapters() {
        val item = JellyfinJson.decodeFromString<JellyfinItem>("""{"Id":"m1","Chapters":[{"StartPositionTicks":0,"Name":"Intro","ImageTag":"x"},{"StartPositionTicks":3000000000,"Name":"Kapitel 02"}]}""")
        val chapters = JellyfinClient("http://server", ClientInfo("a", "b", "c", "1")).chapters(item, 3600.0)
        assertEquals(listOf(0.0 to "Intro", 300.0 to "Kapitel 2"), chapters.map { it.start to it.title })
        assertTrue(chapters[0].image, chapters[0].image!!.startsWith("http://server/Items/m1/Images/Chapter/0?tag=x"))
        assertNull(chapters[1].image)
    }
}
