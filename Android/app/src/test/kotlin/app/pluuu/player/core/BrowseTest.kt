package app.pluuu.player.core

import app.pluuu.kit.DeviceProfile
import app.pluuu.kit.Era
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.TitleFilter
import app.pluuu.kit.WatchState
import app.pluuu.kit.files
import app.pluuu.kit.filterChoices
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Filter, Listen und Dateien eines Doppelgängers (0.17.0). Dieselben Prüfungen gibt es in C# und Swift. */
class BrowseTest {
    private val server = FakeServer()
    private fun asked(vararg parts: String) = server.queries.count { line -> parts.all { it in line } }

    @Test
    fun categoryAsksTheServer() = onSurface { scope ->
        server.answers["GET /Shows/NextUp"] = FakeServer.Answer("""{"Items":[{"Id":"e1","Type":"Episode","SeriesId":"s1"},{"Id":"e2","Type":"Episode","SeriesId":"s2"}]}""")
        server.answers["GET /UserItems/Resume"] = FakeServer.Answer("""{"Items":[{"Id":"e9","Type":"Episode","SeriesId":"s2"}]}""")
        server.answers["GET /Items"] = FakeServer.Answer("""{"Items":[{"Id":"s2","Name":"Zwei","Type":"Series"}]}""")
        val model = CategoryModel(Category.Series, server.client(), scope)
        model.show(ListChoice(filter = TitleFilter(WatchState.Started)))
        until("Angefangene Serien") { model.isFinished }
        assertEquals("Welche Serien angefangen sind, fragt die App über ihre Folgen", 1, asked("/Items?", "ids=s2,s1", "includeItemTypes=Series"))
        assertEquals(0, asked("IsResumable"))
        model.show(ListChoice(isReversed = true, filter = TitleFilter(WatchState.Unplayed, era = Era(1990, 1999), rating = "FSK-12")))
        until("Filter") { model.isFinished }
        assertEquals(1, asked("filters=IsUnplayed", "years=1990", "years=1999", "officialRatings=FSK-12", "sortOrder=Descending"))
    }

    @Test
    fun foldersWithoutKindAreFilteredHere() = onSurface { scope ->
        server.answers["GET /Items"] = FakeServer.Answer("""{"Items":[{"Id":"a","Type":"Movie","UserData":{"Played":true}},{"Id":"b","Type":"Movie","UserData":{"Played":false,"IsFavorite":true}},{"Id":"c","Type":"Movie"}]}""")
        val folder = FolderModel(JellyfinItem(id = "f1", type = "CollectionFolder"), server.client(), scope)
        folder.open(0)
        until("Ordner") { folder.isFinished }
        assertEquals(listOf("a", "b", "c"), folder.items.map { it.id })
        folder.show(ListChoice(filter = TitleFilter(WatchState.Unplayed)))
        until("Ungesehen") { folder.isFinished }
        assertEquals(listOf("b", "c"), folder.items.map { it.id })
        assertEquals(0, asked("filters="))
    }

    @Test
    fun readsWhatThereIsToFilter() = onSurface {
        server.answers["GET /Items/Filters"] = FakeServer.Answer("""{"Genres":["Krimi","Drama"],"OfficialRatings":["FSK-12","FSK-6",""],"Years":[2026,2019]}""")
        val choices = server.client().filterChoices("l1", listOf("Movie"))
        assertEquals(listOf("Drama", "Krimi"), choices.genres)
        assertEquals(listOf("FSK-6", "FSK-12"), choices.ratings)
        assertEquals(listOf("2026", "2010er"), choices.eras.map { it.title })
    }

    @Test
    fun playlistsKeepTheirOrder() = onSurface { scope ->
        server.answers["GET /Playlists/p1/Items"] = FakeServer.Answer("""{"Items":[{"Id":"z","Type":"Movie"},{"Id":"x","Type":"Audio"},{"Id":"a","Type":"Episode"}]}""")
        val list = FolderModel(JellyfinItem(id = "p1", type = "Playlist"), server.client(), scope)
        list.open(0)
        until("Playlist") { list.isFinished }
        assertEquals(listOf("z", "a"), list.items.map { it.id })
    }

    @Test
    fun episodeWithoutFileUsesItsTwin() = onSurface {
        server.answers["GET /Items/e3"] = FakeServer.Answer("""{"Id":"e3","Type":"Episode","SeriesId":"n1"}""")
        server.answers["POST /Items/e3/PlaybackInfo"] = FakeServer.Answer("""{"MediaSources":[]}""")
        server.answers["GET /Items/n1"] = FakeServer.Answer("""{"Id":"n1","Name":"Naruto","Type":"Series","Genres":["Anime"]}""")
        server.answers["GET /Items"] = FakeServer.Answer("""{"Items":[{"Id":"e3","Type":"Episode","ParentIndexNumber":2,"IndexNumber":1},{"Id":"z3","Type":"Episode","ParentIndexNumber":2,"IndexNumber":1}]}""")
        server.answers["GET /Items/z3"] = FakeServer.Answer("""{"Id":"z3","Type":"Episode","MediaSources":[{"Id":"q1","Protocol":"File"},{"Id":"q2","Protocol":"File"}]}""")
        val wanted = JellyfinItem(id = "e3", type = "Episode", seriesId = "n1", parentIndexNumber = 2, indexNumber = 1)
        val profile = DeviceProfile(listOf("h264"), DeviceProfile.ALL_AUDIO)
        val files = server.client().files(wanted, profile)
        assertEquals(listOf("q1", "q2"), files.map { it.id })
        assertTrue(files.all { it.owner?.id == "z3" })
        server.answers["GET /Items/z3"] = FakeServer.Answer("""{"Id":"z3"}""")
        server.answers["POST /Items/z3/PlaybackInfo"] = FakeServer.Answer("""{"MediaSources":[]}""")
        val found = try {
            server.client().files(wanted, profile)
            true
        } catch (_: JellyfinException) {
            false
        }
        assertFalse("Gibt es nirgends eine Datei, sagt die App das", found)
    }

    @Test
    fun scopesKnowAnime() {
        val episode = JellyfinItem(id = "e", type = "Episode", seriesId = "n1")
        assertTrue(Category.Anime.includes(episode, setOf("n1")))
        assertFalse(Category.Series.includes(episode, setOf("n1")))
        assertTrue(Category.Series.includes(episode, emptySet()))
    }
}
