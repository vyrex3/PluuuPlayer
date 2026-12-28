package app.pluuu.kit

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Fragt die echten öffentlichen Listen ab. Läuft nur mit PLUUU_LIVE=1, also bei einem Push mit „[live]“ im Titel. */
class LiveTest {
    private fun check(service: TrackerService, term: String) = runBlocking {
        assumeTrue(System.getenv("PLUUU_LIVE") == "1")
        val catalog = TrackerCatalog(TrackerClient(service, System.getenv("${service.name.uppercase()}_CLIENT_ID").orEmpty(), "0.8.0"))
        var first: DiscoverItem? = null
        val problems = mutableListOf<String>()
        catalog.loadAll(TrackerCatalog.rows(service), null) { row, page, error ->
            val items = page?.items.orEmpty()
            println("$service ${row.title}: ${items.size} Titel, ${items.count { it.poster != null }} Bilder, gesamt ${page?.total}, mehr ${page?.hasMore}, ${items.firstOrNull()?.title} ${items.firstOrNull()?.note.orEmpty()}")
            if (error != null || items.isEmpty() || items.count { it.poster != null } < items.size / 2) problems += "${row.title}: ${error?.message ?: "${items.size} Titel"}"
            if (first == null) first = items.firstOrNull()
        }
        assertTrue(problems.toString(), problems.isEmpty())
        val details = catalog.details(first!!)
        println("$service ${details.item.title}: ${details.item.overview?.take(90)} | ähnlich ${details.related.size}, ${details.item.genres}")
        assertTrue("Keine Beschreibung", !details.item.overview.isNullOrEmpty())
        if (!TrackerCatalog.searchNeedsLogin(service)) assertTrue("Suche leer", catalog.search(term).items.any { it.title.contains(term, ignoreCase = true) })
        assertTrue("Seite 2 leer", catalog.load(TrackerCatalog.rows(service).first { !it.needsLogin && it.hasMore }, 2).items.isNotEmpty())
    }

    @Test fun trakt() = check(TrackerService.Trakt, "Matrix")
    @Test fun simkl() = check(TrackerService.Simkl, "Matrix")
    @Test fun weTrakr() = check(TrackerService.WeTrakr, "Matrix")
    @Test fun aniList() = check(TrackerService.AniList, "Naruto")
}
