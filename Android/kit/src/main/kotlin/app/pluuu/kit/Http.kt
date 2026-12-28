package app.pluuu.kit

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Response

/** Eine gemeinsame Verbindung für alles. Bilder, Listen und Filme teilen sich so offene Leitungen. */
val SharedHttp: OkHttpClient = OkHttpClient.Builder()
    .connectTimeout(15, TimeUnit.SECONDS)
    .readTimeout(30, TimeUnit.SECONDS)
    .build()

/** Wartet auf die Kopfzeilen. Der Aufrufer schließt die Antwort. */
suspend fun Call.await(): Response = suspendCancellableCoroutine { waiting ->
    waiting.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (!waiting.isCancelled) waiting.resumeWithException(e)
        }

        override fun onResponse(call: Call, response: Response) = waiting.resume(response) { _, _, _ -> response.closeLater() }
    })
}

/**
 * Schließt eine Antwort, die niemand zu Ende gelesen hat. Dabei liest OkHttp noch Reste aus der Leitung, und auf der Oberfläche
 * stürzt die App damit ab. Deshalb übernimmt das ein Thread von OkHttp.
 */
fun Response.closeLater() = SharedHttp.dispatcher.executorService.execute { close() }

/** Liest den Text einer Antwort abseits der Oberfläche. */
internal suspend fun Response.text(): String = try {
    withContext(Dispatchers.IO) { use { it.body.string() } }
} catch (error: CancellationException) {
    // Kam der Abbruch schon vor dem Lesen, ist die Antwort noch offen.
    closeLater()
    throw error
}

internal fun encoded(text: String): String = java.net.URLEncoder.encode(text, "UTF-8").replace("+", "%20").replace("*", "%2A").replace("%7E", "~")
