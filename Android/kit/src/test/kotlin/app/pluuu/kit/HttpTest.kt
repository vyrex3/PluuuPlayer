package app.pluuu.kit

import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import okhttp3.MediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer
import org.junit.Assert.assertNotEquals
import org.junit.Test

class HttpTest {
    /** Beim schnellen Tippen bricht die Suche Abfragen ab, deren Antwort gerade eintrifft. Schließt die Oberfläche sie selbst, stürzt Android ab. */
    @Test
    fun cancelledResponseIsClosedElsewhere() {
        val closedOn = CompletableFuture<String>()
        val answered = CompletableFuture<Unit>()
        val source = object : ForwardingSource(Buffer()) {
            override fun close() {
                closedOn.complete(Thread.currentThread().name)
            }
        }.buffer()
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            answered.complete(Unit)
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK").body(object : ResponseBody() {
                override fun contentType(): MediaType? = null
                override fun contentLength(): Long = -1
                override fun source(): BufferedSource = source
            }).build()
        }.build()
        val surface = Executors.newSingleThreadExecutor { Thread(it, "Oberfläche") }
        try {
            val job = CoroutineScope(surface.asCoroutineDispatcher()).launch { http.newCall(Request.Builder().url("http://localhost/").build()).await() }
            // Die Antwort trifft ein, während die Oberfläche beschäftigt ist. Danach bricht sie ab.
            surface.execute {
                answered.get(5, TimeUnit.SECONDS)
                Thread.sleep(200)
                job.cancel()
            }
            assertNotEquals("Oberfläche", closedOn.get(5, TimeUnit.SECONDS))
        } finally {
            surface.shutdownNow()
        }
    }
}
