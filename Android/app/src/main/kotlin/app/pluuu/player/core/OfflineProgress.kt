package app.pluuu.player.core

import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.reportOffline

/** Merkt sich, wie weit geladene Titel ohne Verbindung geschaut wurden, und meldet es dem Server nach. */
class OfflineProgress(private val all: () -> List<Download>, private val update: (String, (Download) -> Download) -> Unit, private val client: () -> JellyfinClient?) {
    fun position(id: String): Double? = all().firstOrNull { it.id == id }?.position

    /**
     * Kurz vor dem Ende gilt der Titel als gesehen und beginnt beim nächsten Mal von vorn.
     * @return Kennung dieses Standes für [markSynced].
     */
    fun remember(position: Double, duration: Double, item: JellyfinItem, client: JellyfinClient?): String? {
        val isWatched = duration > 0 && position / duration > 0.92
        update(item.id) { it.copy(position = if (isWatched) 0.0 else position, isWatched = isWatched) }
        return client?.baseUrl
    }

    /** Der Server hat diesen Stand übernommen. */
    @Suppress("UNUSED_PARAMETER")
    fun markSynced(id: String, client: JellyfinClient, revision: String?) = update(id) { it.copy(position = null, isWatched = false) }

    /** Meldet dem Server nach, was ohne Verbindung geschaut wurde. */
    suspend fun sync() {
        val client = client() ?: return
        for (download in all().filter { (it.position ?: 0.0) > 0 || it.isWatched }) {
            try {
                if (download.isWatched) client.setPlayed(true, download.id) else client.reportOffline(download.id, download.sourceId, download.position ?: 0.0)
            } catch (_: JellyfinException) {
                return
            }
            markSynced(download.id, client, null)
        }
    }
}
