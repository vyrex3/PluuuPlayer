package app.pluuu.kit

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdatesTest {
    private fun release(tag: String) = AppRelease(tag)

    @Test
    fun onlyNewerVersionsCount() {
        assertTrue(release("v0.19.0").isNewerThan("0.18.0"))
        assertTrue(release("v0.10.0").isNewerThan("0.9.9"))
        assertTrue(release("v1.0").isNewerThan("0.99.3"))
        assertFalse(release("v0.19.0").isNewerThan("0.19.0"))
        assertFalse(release("v0.19").isNewerThan("0.19.0"))
        assertFalse(release("v0.18.0").isNewerThan("0.19.0"))
        assertFalse("Der alte feste Name für Android ist keine Version", release("apk").isNewerThan("0.9.0"))
    }

    @Test
    fun onlyFilesFromTheOwnPageCount() {
        val found = AppRelease.parse("""{"tag_name":"v0.19.0","draft":false,"assets":[{"name":"a.apk","browser_download_url":"https://github.com/vyrex3/PluuuPlayer/releases/download/v0.19.0/a.apk","size":5,"digest":"sha256:ab"},{"name":"b.apk","browser_download_url":"https://boese.example/b.apk"}]}""")
        assertEquals("sha256:ab", found.asset("a.apk")?.digest)
        assertNull(found.asset("b.apk"))
        assertEquals("0.19.0", found.version)
    }

    /** Ob sich die echte Antwort von GitHub lesen lässt. Nur mit „[live]“ im Titel. */
    @Test
    fun readsTheRealAnswer() = kotlinx.coroutines.runBlocking {
        org.junit.Assume.assumeTrue(System.getenv("PLUUU_LIVE") == "1")
        val found = AppRelease.latest()
        println("GitHub nennt ${found.version} mit ${found.assets.size} Dateien")
        assertTrue(found.asset("PluuuPlayer-Android.apk") != null)
    }
}
