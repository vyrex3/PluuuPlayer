package app.pluuu.player.core

import app.pluuu.kit.CatalogClient
import app.pluuu.kit.CatalogItem
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** „Erweiterte Suche & Entdecken“. Dieselben Prüfungen gibt es in C# und Swift. */
class CatalogTest {
    private val server = FakeServer()
    private val base = "/api/v1/"
    private val thrones = CatalogItem("tv", 1399, 121361, "Game of Thrones")
    private var user = "nela"

    @Before
    fun ownFolder() = Folders.use(Files.createTempDirectory("pluuu").toFile())

    private fun answer(key: String, text: String) = server.answers.set(key, FakeServer.Answer(text))
    private fun center(scope: CoroutineScope) = CatalogCenter(scope, { server.client(user) }) { client, address -> CatalogClient(client, address, server.http) }

    @Test
    fun switchedOffNobodyAsks() = onSurface { scope ->
        answer("GET ${base}capabilities", """{"name":"pluuu-entdecken"}""")
        answer("GET ${base}discover", """{"rows":[{"id":"beliebt","title":"Aktuell beliebt"},{"id":"leer","title":"Leer"}]}""")
        answer("GET ${base}discover/beliebt", """{"items":[{"type":"tv","tmdbId":1399,"title":"Game of Thrones"}],"hasMore":true}""")
        answer("GET ${base}discover/leer", """{"items":[],"hasMore":false}""")
        val catalog = center(scope)
        catalog.load()
        catalog.play(thrones, 1, 1)
        settle()
        assertFalse(catalog.isOn)
        assertNull(catalog.current)
        assertEquals("Aus und trotzdem gefragt", 0, server.asked.count { base in it })
        catalog.set(true)
        until("Reihen") { catalog.shelves.isNotEmpty() }
        assertEquals("Leere Reihen fehlen", listOf("beliebt"), catalog.shelves.map { it.id })
        assertEquals(true, catalog.isReachable)
        assertTrue("Die Einstellung übersteht einen Neustart", center(scope).isOn)
        user = "theo"
        catalog.restart()
        assertFalse("Ein anderer Benutzer übernimmt sie nicht", catalog.isOn)
        assertTrue(catalog.shelves.isEmpty())
    }

    @Test
    fun oneEpisodeStartsByItself() = onSurface { scope ->
        answer("POST ${base}resolve", """{"requestId":"r1","status":"searching","retryAfter":1}""")
        answer("GET ${base}resolve/r1", """{"requestId":"r1","status":"ready","itemId":"f25","isChecked":true}""")
        answer("GET /Items/f25", """{"Id":"f25","Name":"Folge 5","Type":"Episode"}""")
        answer("GET ${base}tv/1399/season/2", """{"episodes":[{"season":2,"episode":5},{"season":2,"episode":6}]}""")
        val found = mutableListOf<String>()
        val catalog = center(scope).also { it.found = { item, isChecked -> found += "${item.id} $isChecked" } }
        catalog.set(true)
        catalog.play(thrones, 2, 5)
        val first = catalog.current
        catalog.play(thrones, 2, 5)
        assertSame("Ein Doppelklick ist ein Auftrag", first, catalog.current)
        first!!.finished()
        assertEquals(listOf("f25 true"), found)
        assertEquals(1, server.count("POST ${base}resolve"))
        val body = server.asked.first { it.startsWith("POST ${base}resolve") }
        for (part in listOf("\"season\":2", "\"episode\":5", "\"tvdbId\":121361")) assertTrue("$part fehlt in $body", part in body)
        assertEquals("Danach kommt die nächste Folge", 6, catalog.episodeAfter("f25")?.second?.episode)

        answer("POST ${base}resolve", """{"status":"failed","code":"noSource","retryAfter":3500}""")
        catalog.play(thrones, 1, 1)
        catalog.current!!.finished()
        assertTrue("Ohne Quelle steht der Grund da", "keine passende deutsche Quelle" in catalog.current?.failure.orEmpty())
        assertEquals(1, found.size)
    }

    @Test
    fun switchingOffEndsTheSearchOnTheServerToo() = onSurface { scope ->
        answer("POST ${base}resolve", """{"requestId":"r9","status":"searching","retryAfter":60}""")
        val catalog = center(scope)
        catalog.set(true)
        catalog.play(thrones, 1, 2)
        val search = catalog.current!!
        until("Suche") { search.text.startsWith("Suche") }
        catalog.set(false)
        search.finished()
        until("Abbruch auf dem Server") { server.count("DELETE ${base}resolve/r9") == 1 }
        assertTrue(search.isOver)
        assertNull(search.failure)
        assertNull(catalog.current)
    }
}
