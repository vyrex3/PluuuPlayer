package app.pluuu.player.core

import app.pluuu.kit.ClientInfo
import app.pluuu.kit.Credentials
import app.pluuu.kit.JellyfinClient
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

/** Nachgespielter Jellyfin. Antworten lassen sich zurückhalten, um zu sehen, was eine verspätete anrichtet. */
internal class FakeServer {
    class Answer(val text: String = "", val status: Int = 200)

    /** Jede Anfrage als „POST /SyncPlay/Join {…}“. */
    val asked = CopyOnWriteArrayList<String>()

    /** Dieselben Anfragen mit ihren Angaben: „GET /Items?limit=60“. */
    val queries = CopyOnWriteArrayList<String>()

    /** Antwort zu „GET /Sessions“. */
    val answers = ConcurrentHashMap<String, Answer>()
    private val gates = ConcurrentHashMap<String, CountDownLatch>()

    val http = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        val key = "${request.method} ${request.url.encodedPath}"
        val body = request.body?.let { Buffer().also(it::writeTo).readUtf8() }.orEmpty()
        asked += "$key $body".trim()
        queries += "$key?" + request.url.queryParameterNames.flatMap { name -> request.url.queryParameterValues(name).map { "$name=$it" } }.joinToString("&")
        // Der Server liest seinen Stand, bevor die Antwort unterwegs hängen bleibt.
        val answer = answers[key] ?: answers.entries.firstOrNull { it.key.endsWith("*") && key.startsWith(it.key.dropLast(1)) }?.value ?: standard(key)
        gates.remove(key)?.await(10, TimeUnit.SECONDS)
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(answer.status).message("-").body(answer.text.toResponseBody()).build()
    }.build()

    private fun standard(key: String): Answer = when (key) {
        "GET /GetUtcTime" -> Instant.now().let { Answer("""{"RequestReceptionTime":"$it","ResponseTransmissionTime":"$it"}""") }
        "GET /Users/Me" -> Answer("""{"Policy":{"SyncPlayAccess":"CreateAndJoinGroups"}}""")
        "GET /SyncPlay/List" -> Answer("""[{"GroupId":"g1","GroupName":"Pluuu ABCDE","Participants":["nela"]}]""")
        else -> Answer(if (key.startsWith("GET")) """{"Items":[]}""" else "", if (key.startsWith("GET")) 200 else 204)
    }

    fun client(user: String = "nela") = JellyfinClient("http://server", ClientInfo("Pruefung", "Test", "test", "1"), Credentials(user, user, "token-$user"), http)

    /** Die nächste Anfrage dieser Art bekommt ihre Antwort erst mit [CountDownLatch.countDown]. */
    fun hold(key: String) = CountDownLatch(1).also { gates[key] = it }
    fun count(start: String) = asked.count { it.startsWith(start) }
}

/** Führt eine Prüfung auf einem einzelnen Faden aus, so wie die App ihre Oberfläche. */
internal fun onSurface(test: suspend CoroutineScope.(CoroutineScope) -> Unit) {
    val surface = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    val scope = CoroutineScope(SupervisorJob() + surface)
    try {
        runBlocking(surface) { test(scope) }
    } finally {
        scope.cancel()
        surface.close()
    }
}

internal fun CoroutineScope.launchTest(action: suspend () -> Unit) = launch { action() }

internal suspend fun until(what: String, check: () -> Boolean) {
    repeat(500) {
        if (check()) return
        delay(10)
    }
    throw AssertionError("Nach fünf Sekunden immer noch nicht: $what")
}

/** Lange genug, damit auch eine Antwort ankommt, die nichts mehr bewirken darf. */
internal suspend fun settle() = delay(250)
