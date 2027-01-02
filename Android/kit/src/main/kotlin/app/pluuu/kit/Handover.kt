package app.pluuu.kit

import java.net.URLEncoder
import java.security.GeneralSecurityException
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.io.encoding.Base64
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/**
 * Anmeldung am Fernseher mit dem Handy, für Dienste, die dazu einen Browser brauchen. Der Fernseher zeigt einen QR-Code mit seiner Kennung und einem Schlüssel, den
 * es nur dieses eine Mal gibt. Pluuu Player auf dem Handy schickt die Anmeldung damit verschlüsselt über den Jellyfin-Server zurück. Lesen kann sie nur der
 * Fernseher, der den Code gezeigt hat.
 */
class Handover(val service: TrackerService, val deviceId: String, val deviceName: String, private val key: ByteArray = random(32)) {
    @Serializable
    private data class Message(
        @SerialName("service") val service: String = "", @SerialName("token") val token: String = "", @SerialName("until") val until: Long? = null,
        /** Damit erneuert der Fernseher die Anmeldung selbst. */
        @SerialName("refresh") val refresh: String? = null,
    )

    /** Inhalt des QR-Codes. Das Handy öffnet damit Pluuu Player. */
    val link: String
        get() = "$START?" + listOf("dienst" to service.name.lowercase(), "geraet" to deviceId, "name" to deviceName, "schluessel" to text(key))
            .joinToString("&") { (name, value) -> "$name=${URLEncoder.encode(value, "UTF-8").replace("+", "%20")}" }

    fun seal(token: TrackerToken): String {
        val nonce = random(12)
        val message = Json.encodeToString(Message.serializer(), Message(service.name.lowercase(), token.accessToken, token.expiresAt, token.refreshToken))
        return text(nonce + cipher(Cipher.ENCRYPT_MODE, nonce).doFinal(message.toByteArray()))
    }

    /** null, wenn die Nachricht nicht zu diesem Code gehört. */
    fun open(text: String): TrackerToken? = try {
        val data = coder.decode(text)
        val message = Json.decodeFromString(Message.serializer(), cipher(Cipher.DECRYPT_MODE, data.copyOf(12)).doFinal(data, 12, data.size - 12).decodeToString())
        if (message.service == service.name.lowercase() && message.token.isNotEmpty()) TrackerToken(message.token, message.refresh, message.until) else null
    } catch (_: GeneralSecurityException) {
        null
    } catch (_: SerializationException) {
        null
    } catch (_: IllegalArgumentException) {
        // Kein Base64 oder viel zu kurz.
        null
    }

    private fun cipher(mode: Int, nonce: ByteArray) = Cipher.getInstance("AES/GCM/NoPadding").apply { init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce)) }

    companion object {
        /** Kopf der Nachricht. Daran erkennt der Fernseher sie. */
        const val HEADER = "pluuu-anmeldung"
        private const val START = "${TrackerService.CALLBACK_SCHEME}://tv"
        private val coder = Base64.UrlSafe.withPadding(Base64.PaddingOption.ABSENT)

        private fun random(size: Int) = ByteArray(size).also(SecureRandom()::nextBytes)
        private fun text(data: ByteArray) = coder.encode(data)

        /** null für jede Adresse, die nicht von einem Fernseher kommt. */
        fun read(link: String): Handover? {
            if (!link.startsWith("$START?", ignoreCase = true)) return null
            val values = TrackerClient.callbackValues(link)
            val service = TrackerService.entries.firstOrNull { it.name.equals(values["dienst"], ignoreCase = true) } ?: return null
            val key = try {
                coder.decode(values["schluessel"].orEmpty())
            } catch (_: IllegalArgumentException) {
                return null
            }
            val deviceId = values["geraet"].orEmpty()
            return if (key.size == 32 && deviceId.isNotEmpty()) Handover(service, deviceId, values["name"].orEmpty().ifEmpty { "Fernseher" }, key) else null
        }
    }
}
