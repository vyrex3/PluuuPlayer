package app.pluuu.kit

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Vorschaubilder, Mischung, Rückfrage und Einschlaf-Timer. Dieselben Prüfungen gibt es in C# und Swift. */
class ExtrasTest {
    private val info = TrickplayInfo(320, 180, 10, 10, 250, 10_000)

    @Test
    fun findsThePreviewInTheSheets() {
        fun place(sheet: Int, column: Int, row: Int) = TrickplayInfo.Place(sheet, column, row)
        assertEquals(place(0, 0, 0), info.at(9.9))
        assertEquals(place(0, 1, 0), info.at(10.0))
        assertEquals(place(0, 9, 9), info.at(999.0))
        assertEquals(place(1, 0, 0), info.at(1000.0))
        assertEquals(place(2, 9, 4), info.at(99_999.0))
        assertNull(info.at(-1.0))
        assertNull(info.at(Double.NaN))
        assertNull(info.copy(interval = 0).at(5.0))
    }

    @Test
    fun takesTheRightSize() {
        val sizes = mapOf("160" to info.copy(width = 160), "320" to info, "1280" to info.copy(width = 1280))
        val all = mapOf("ab-cd" to sizes, "ef" to mapOf("240" to info.copy(width = 240)))
        assertEquals(320, TrickplayInfo.best(all, "ABCD")?.width)
        assertEquals(240, TrickplayInfo.best(all, "ef")?.width)
        assertNull(TrickplayInfo.best(all, "andere"))
        assertEquals(320, TrickplayInfo.best(mapOf("ab" to sizes), "andere")?.width)
        assertNull(TrickplayInfo.best(null, "ab"))
    }

    @Test
    fun mixesUntilTheEnd() {
        val mix = Mix(listOf("a", "b", "c").map { JellyfinItem(it) })
        assertEquals("b", mix.after("a")?.id)
        assertNull(mix.after("c"))
        assertNull(mix.after("fremd"))
        assertTrue("c" in mix)
        assertFalse(null in mix)
    }

    @Test
    fun asksOnlyWhenNobodyMoves() {
        val there = StillThere(3)
        assertEquals(listOf(false, false, true, true), List(4) { there.asksBeforeNext() })
        there.seen()
        assertFalse(there.asksBeforeNext())
        val never = StillThere(0)
        assertTrue(List(20) { never.asksBeforeNext() }.none { it })
    }

    @Test
    fun sleepsInTime() {
        val now = Instant.EPOCH
        val timer = SleepTimer.after(30, now)
        assertEquals("Noch 30 Min.", timer.title(now))
        assertEquals("Noch 1 Min.", timer.title(now.plusSeconds(1788)))
        assertFalse(timer.isOver(now.plusSeconds(1799)))
        assertTrue(timer.isOver(now.plusSeconds(1800)))
        assertFalse(SleepTimer(null).isOver(Instant.MAX))
        assertEquals("Am Ende des Titels", SleepTimer(null).title(now))
    }
}
