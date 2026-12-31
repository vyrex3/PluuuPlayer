package app.pluuu.player.core

import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.reportOffline
import java.security.MessageDigest
import java.util.UUID
import kotlinx.serialization.Serializable

/** Stand eines Titels, den der Server noch nicht kennt. [revision] ändert sich bei jedem neuen Stand. */
@Serializable
data class OfflineMark(val position: Double = 0.0, val isWatched: Boolean = false, val revision: String = "")

/** Server und Benutzer als Prüfsumme. Mehr braucht es zum Wiedererkennen nicht. */
internal fun accountOf(client: JellyfinClient?): String? {
    val user = client?.credentials?.userId?.takeIf { it.isNotEmpty() } ?: return null
    return MessageDigest.getInstance("SHA-256").digest("${client.baseUrl}\n$user".toByteArray()).joinToString("") { "%02x".format(it) }
}

/** Merkt sich, wie weit geladene Titel ohne Verbindung geschaut wurden, und meldet es dem richtigen Konto nach. Läuft auf dem Thread der Oberfläche. */
class OfflineProgress(private val all: () -> List<Download>, private val update: (String, (Download) -> Download) -> Unit, private val client: () -> JellyfinClient?) {
    private var isSending = false

    private fun owner(client: JellyfinClient?): String? = accountOf(client)

    private fun mark(id: String, owner: String?): OfflineMark? = owner?.let { all().filter { download -> download.id == id }.firstNotNullOfOrNull { download -> download.marks[it] } }

    /** Stelle des angemeldeten Kontos. Bei Ständen aus Fassungen vor 0.11 steht nicht dabei, wem sie gehören. Sie helfen nur noch hier beim Weiterschauen. */
    fun position(id: String): Double? = mark(id, owner(client()))?.position ?: all().firstOrNull { it.id == id && it.belongsTo(owner(client())) }?.position

    /**
     * Kurz vor dem Ende gilt der Titel als gesehen und beginnt beim nächsten Mal von vorn.
     * @return Kennung dieses Standes für [markSynced].
     */
    fun remember(position: Double, duration: Double, item: JellyfinItem, client: JellyfinClient?): String? {
        val owner = owner(client) ?: return null
        val isWatched = duration > 0 && position / duration > 0.92
        val mark = OfflineMark(if (isWatched) 0.0 else position, isWatched, UUID.randomUUID().toString())
        update(item.id) { it.copy(marks = it.marks + (owner to mark), position = null, isWatched = false) }
        return mark.revision
    }

    /** Der Server hat genau diesen Stand übernommen. Ein neuerer bleibt stehen. */
    fun markSynced(id: String, client: JellyfinClient, revision: String?) {
        val owner = owner(client)
        if (revision == null || owner == null || mark(id, owner)?.revision != revision) return
        update(id) { it.copy(marks = it.marks - owner) }
    }

    /** Meldet dem Server nach, was dieses Konto ohne Verbindung geschaut hat. */
    suspend fun sync() {
        val client = client() ?: return
        val owner = owner(client) ?: return
        if (isSending) return
        isSending = true
        try {
            for (download in all()) {
                if (client() !== client) return
                val mark = mark(download.id, owner)?.takeIf { it.position > 0 || it.isWatched } ?: continue
                if (mark.isWatched) client.setPlayed(true, download.id) else client.reportOffline(download.id, download.sourceId, mark.position)
                markSynced(download.id, client, mark.revision)
            }
        } catch (_: JellyfinException) {
            // Beim nächsten Start noch einmal.
        } finally {
            isSending = false
        }
    }
}
