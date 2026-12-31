package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Filter und die Suche nach Folgen (0.17.0). Dieselben Prüfungen gibt es in C# und Swift. */
class FinderTest {
    private fun episode(id: String, season: Int, number: Int) = JellyfinItem(id = id, type = "Episode", parentIndexNumber = season, indexNumber = number)

    @Test
    fun erasStayShort() {
        assertEquals(listOf("2026", "2024", "2010er", "1990er"), Era.choices(listOf(1998, 2026, 2024, 2019, 2012, 1994, 0)).map { it.title })
        assertEquals(listOf("2010", "2000er"), Era.choices(listOf(2010, 2009)).map { it.title })
        assertTrue(Era.choices(emptyList()).isEmpty())
    }

    @Test
    fun filtersOnTheDevice() {
        val seen = JellyfinItem("1", "A", "Movie", productionYear = 1994, officialRating = "FSK-12", userData = UserData(played = true, isFavorite = true))
        val open = JellyfinItem("2", "B", "Movie", userData = UserData(playbackPositionTicks = 6000000000))
        val series = JellyfinItem("s", "C", "Series")
        fun found(filter: TitleFilter) = listOf(seen, open, series).filter { filter.includes(it, setOf("s")) }.joinToString("") { it.id }
        assertEquals("12s", found(TitleFilter()))
        assertEquals("2s", found(TitleFilter(WatchState.Unplayed)))
        assertEquals("2s", found(TitleFilter(WatchState.Started)))
        assertEquals("1", found(TitleFilter(WatchState.Played)))
        assertEquals("1", found(TitleFilter(onlyFavorites = true, era = Era(1990, 1999), rating = "FSK-12")))
        assertEquals("", found(TitleFilter(era = Era(2020))))
    }

    @Test
    fun readsEpisodes() {
        assertEquals(EpisodeTerm("naruto", 1, 2), EpisodeTerm.read("Naruto S01E02"))
        assertEquals(EpisodeTerm("naruto shippuden", 2, 13), EpisodeTerm.read("Naruto: Shippūden s2e13"))
        assertEquals(EpisodeTerm("naruto", 1, 2), EpisodeTerm.read("Naruto 1x02"))
        assertEquals(EpisodeTerm("naruto", 1, 20), EpisodeTerm.read("Naruto Staffel 1 Folge 20"))
        assertEquals(EpisodeTerm("naruto", null, 27), EpisodeTerm.read("Naruto Folge 27"))
        assertEquals(EpisodeTerm("naruto", null, 27), EpisodeTerm.read("Naruto 027"))
        for (text in listOf("Naruto", "1917", "Blade Runner 2049", "Naruto Folge", "")) assertNull(text, EpisodeTerm.read(text))
    }

    @Test
    fun countsThroughSeasons() {
        assertEquals(mapOf("a" to 1, "b" to 2, "c" to 3), EpisodeCount.numbers(listOf(episode("a", 1, 1), episode("b", 1, 2), episode("c", 2, 1), episode("x", 0, 1))))
        assertEquals(mapOf("a" to 1, "b" to 2, "c" to 3), EpisodeCount.numbers(listOf(episode("a", 1, 1), episode("b", 1, 2), episode("c", 2, 3))))
        // Fehlt etwas, wird nicht geraten.
        assertEquals(mapOf("a" to 1), EpisodeCount.numbers(listOf(episode("a", 1, 1), episode("b", 1, 3), episode("c", 2, 1))))
        assertTrue(EpisodeCount.numbers(listOf(episode("c", 2, 1))).isEmpty())
    }

    @Test
    fun sameTitleNeedsProof() {
        val film = JellyfinItem("1", "Nordlicht", "Movie", productionYear = 2025)
        assertTrue(film.isSameTitle(film.copy(id = "2", name = "NORDLICHT!")))
        assertFalse(film.isSameTitle(film.copy(id = "2", productionYear = 1998)))
        assertFalse(film.isSameTitle(film.copy(id = "2", productionYear = null)))
        val known = JellyfinItem("3", "Aurora", "Movie", providerIds = mapOf("Tmdb" to "7"))
        assertTrue(known.isSameTitle(JellyfinItem("4", "Nordlicht", "Movie", providerIds = mapOf("Tmdb" to "7", "Imdb" to "tt1"))))
        assertFalse(known.isSameTitle(known.copy(id = "4", providerIds = mapOf("Tmdb" to "8"))))
    }

    @Test
    fun findsWordsInAnyOrder() {
        val titles = listOf(JellyfinItem("1", "Naruto: Shippūden", "Series"), JellyfinItem("2", "Boruto", "Series", originalTitle = "Naruto Next Generations"), JellyfinItem("3", "Neonregen", "Movie"))
        fun found(term: String) = SearchRanking.matches(titles, term, 9).map { it.id }
        assertEquals(listOf("1"), found("naruto shippuden"))
        assertEquals(listOf("1"), found("shippuden naruto"))
        assertEquals(listOf("1", "2"), found("naruto"))
    }
}
