package app.pluuu.kit

import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Ein erkanntes Lied. [link] führt zu einer Seite mit dem Lied bei allen Musikdiensten. */
data class Song(val title: String, val artist: String, val album: String? = null, val year: Int? = null, val artwork: String? = null, val link: String? = null)

enum class SongFailure(val text: String) {
    Unknown("Kein Lied erkannt. Am besten klappt es, wenn die Musik laut ist und niemand spricht."),
    NoSound("Gerade ist kein Ton zu hören, der sich prüfen lässt."),
    LimitReached("Für heute sind die kostenlosen Erkennungen aufgebraucht. Mit einem eigenen Schlüssel von AudD geht es weiter."),
    InvalidKey("AudD nimmt den Schlüssel nicht an. Prüfe ihn in den Einstellungen unter „Liederkennung“."),
    Offline("Keine Verbindung zur Liederkennung."),
    Failed("Die Liederkennung hat unerwartet geantwortet."),
}

class SongException(val failure: SongFailure) : Exception(failure.text)

/** Ein Stück Ton zum Prüfen. Der Dienst versteht WAV und auch unverändertes Dolby und DTS. */
class SoundClip(val data: ByteArray, val fileName: String)

/**
 * Erkennt Lieder über AudD. Shazam selbst gibt es für andere Apps nur mit bezahltem Entwicklerkonto bei Apple.
 * Verschickt wird nur ein kurzes Stück Ton, und nur, wenn jemand danach fragt.
 */
class SongFinder(private val key: String, http: OkHttpClient = SharedHttp) {
    private val http = http.newBuilder().callTimeout(30, TimeUnit.SECONDS).build()

    suspend fun find(sound: SoundClip): Song {
        if (sound.data.size < 8000 || sound.fileName.endsWith(".wav") && !hasSound(sound.data)) throw SongException(SongFailure.NoSound)
        val body = MultipartBody.Builder().setType(MultipartBody.FORM).addFormDataPart("api_token", key.trim().ifEmpty { TRIAL }).addFormDataPart("return", "apple_music,spotify")
            .addFormDataPart("file", sound.fileName, sound.data.toRequestBody("application/octet-stream".toMediaType())).build()
        val text = try {
            http.newCall(Request.Builder().url("https://api.audd.io/").post(body).build()).await().text()
        } catch (_: IOException) {
            throw SongException(SongFailure.Offline)
        }
        return read(text)
    }

    companion object {
        /** So viele Sekunden Ton gehen an den Dienst. */
        const val SECONDS = 10

        /** Öffentlicher Schlüssel zum Ausprobieren, zehn Erkennungen am Tag. Steht so in der Anleitung von AudD. */
        private const val TRIAL = "test"

        internal fun read(json: String): Song {
            val answer = try {
                Json.parseToJsonElement(json)
            } catch (_: SerializationException) {
                throw SongException(SongFailure.Failed)
            }
            if (answer.text("status") != "success") throw SongException(
                when ((answer["error"]["error_code"] as? JsonPrimitive)?.intOrNull) {
                    900 -> SongFailure.InvalidKey
                    901, 902 -> SongFailure.LimitReached
                    // Der Ton war zu kurz oder leer.
                    300, 700 -> SongFailure.NoSound
                    else -> SongFailure.Failed
                },
            )
            val result = answer["result"]
            val title = result.text("title") ?: throw SongException(SongFailure.Unknown)
            val artwork = result["apple_music"]["artwork"].text("url")?.replace("{w}", "300")?.replace("{h}", "300")
                ?: (result["spotify"]["album"]["images"] as? JsonArray)?.firstNotNullOfOrNull { it.text("url") }
            val year = result.text("release_date")?.take(4)?.toIntOrNull()?.takeIf { it > 1000 }
            return Song(title, result.text("artist") ?: "Unbekannt", result.text("album"), year, secure(artwork), secure(result.text("song_link")) ?: secure(result["apple_music"].text("url")))
        }

        private operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.get(name)
        private fun JsonElement?.text(name: String): String? = (this[name] as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }
        private fun secure(url: String?): String? = url?.takeIf { it.toHttpUrlOrNull()?.isHttps == true }

        /** Macht aus Tonwerten eine WAV-Datei mit einem Kanal und 16 Bit. */
        fun wav(samples: ShortArray, rate: Int): ByteArray {
            val data = ByteBuffer.allocate(44 + samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
            data.put("RIFF".toByteArray()).putInt(36 + samples.size * 2).put("WAVEfmt ".toByteArray()).putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
                .put("data".toByteArray()).putInt(samples.size * 2)
            for (sample in samples) data.putShort(sample)
            return data.array()
        }

        /** Stille oder ein leerer Ausschnitt muss niemand verschicken. */
        internal fun hasSound(wav: ByteArray): Boolean {
            val samples = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
            return (44 until wav.size - 1 step 2).any { abs(samples.getShort(it).toInt()) > 200 }
        }
    }
}
