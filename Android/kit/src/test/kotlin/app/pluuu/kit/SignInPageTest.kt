package app.pluuu.kit

import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SignInPageTest {
    private fun ask(port: Int, query: String = "", body: String? = null): String {
        val connection = URL("http://127.0.0.1:$port/$query").openConnection() as HttpURLConnection
        if (body != null) {
            connection.doOutput = true
            connection.outputStream.use { it.write(body.toByteArray()) }
        }
        return (if (connection.responseCode < 400) connection.inputStream else connection.errorStream).bufferedReader().readText()
    }

    private val authorize = "https://myanimelist.net/v1/oauth2/authorize?client_id=x&state=s"

    private fun page(signIn: String? = "https://dienst.example/anmelden?a=1&b=2", accept: suspend (String) -> String?): Pair<SignInPage, CoroutineScope> {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        return SignInPage("AniList", "Wohn<zimmer", authorize, signIn, "pluuuplayer://tv?dienst=anilist&geraet=1", scope, accept, "192.168.1.20").also { it.start() } to scope
    }

    @Test
    fun findsTheTokenInPastedText() {
        assertEquals("eyJ0.ab-c_1234", SignInPage.tokenIn(" eyJ0.ab-c_\n1234 "))
        assertEquals("eyJ0.abc123", SignInPage.tokenIn("https://anilist.co/api/v2/oauth/pin#access_token=eyJ0.abc123&token_type=Bearer"))
        for (wrong in listOf("", "kurz", "Das ist kein Token!")) assertEquals(null, SignInPage.tokenIn(wrong))
    }

    @Test
    fun takesTheTextFromThePhone() {
        val received = mutableListOf<String>()
        val (page, scope) = page { text -> if (text == "falscher-text") "AniList nimmt diesen Text nicht an." else null.also { received += text } }
        try {
            assertTrue("steht auf dem Fernseher" !in ask(page.port, "?code=${page.code}"))
            assertTrue("Gib den Code ein" in ask(page.port))
            val wrong = "%04d".format((page.code.toInt() + 1) % 10_000)
            assertTrue("steht nicht auf dem Fernseher" in ask(page.port, "?code=$wrong"))
            val steps = ask(page.port, "?code=${page.code}")
            assertTrue(steps, "https://dienst.example/anmelden?a=1&amp;b=2" in steps && "Wohn&lt;zimmer" in steps && "geraet=1" in steps)
            assertTrue("nimmt diesen Text nicht an" in ask(page.port, body = "code=${page.code}&text=falscher-text"))
            assertTrue("nicht der ganze Text" in ask(page.port, body = "code=${page.code}&text=" + URLEncoder.encode("<script>", "UTF-8")))
            // Ohne den richtigen Code nimmt die Seite nichts an.
            assertTrue("steht nicht auf dem Fernseher" in ask(page.port, body = "code=$wrong&text=ein.guter.text"))
            assertTrue(received.isEmpty())
            assertTrue("Fertig" in ask(page.port, body = "code=${page.code}&text=" + URLEncoder.encode(" ein.guter\n.text-1 ", "UTF-8")))
            assertTrue("Fertig" in ask(page.port, body = "code=${page.code}&text=" + URLEncoder.encode("https://x.example/#access_token=aus.der.adresse&token_type=Bearer", "UTF-8")))
            assertEquals(listOf("ein.guter.text-1", "aus.der.adresse"), received)
        } finally {
            page.close()
            scope.cancel()
        }
    }

    @Test
    fun sendsThePhoneToTheServiceAndTakesTheAnswer() {
        val received = mutableListOf<String>()
        val (page, scope) = page(signIn = null) { null.also { _ -> received += it } }
        try {
            fun next(query: String) = (URL("http://127.0.0.1:${page.port}/$query").openConnection() as HttpURLConnection).run {
                instanceFollowRedirects = false
                getHeaderField("Location")
            }
            val way = "${TrackerService.PAGE}#an=192.168.1.20:${page.port}&code=${page.code}&weiter=" + URLEncoder.encode(authorize, "UTF-8")
            assertEquals(way, next("?code=${page.code}&los=1"))
            // Ohne den Code vom Fernseher geht es nirgends hin.
            assertEquals(null, next("?los=1"))
            assertTrue(way.replace("&", "&amp;") in ask(page.port, "?code=${page.code}"))
            assertTrue("Fertig" in ask(page.port, "?code=${page.code}&text=" + URLEncoder.encode("code=ab%2Bc&state=s", "UTF-8")))
            assertEquals(listOf("code=ab%2Bc&state=s"), received)
        } finally {
            page.close()
            scope.cancel()
        }
    }

    @Test
    fun stopsAfterTooManyGuesses() {
        val (page, scope) = page { null }
        try {
            val wrong = "%04d".format((page.code.toInt() + 1) % 10_000)
            repeat(8) { ask(page.port, "?code=$wrong") }
            assertTrue("Zu viele Versuche" in ask(page.port, "?code=${page.code}"))
        } finally {
            page.close()
            scope.cancel()
        }
    }

    @Test
    fun explainsWhatIsMissing() {
        val (page, scope) = page(signIn = null) { null }
        try {
            val steps = ask(page.port, "?code=${page.code}")
            assertTrue("Oder mit Pluuu Player" in steps)
            assertFalse("textarea" in steps.substringAfter("</style>"))
        } finally {
            page.close()
            scope.cancel()
        }
    }
}
