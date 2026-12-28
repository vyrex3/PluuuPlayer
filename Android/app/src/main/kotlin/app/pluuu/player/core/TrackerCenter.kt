package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.TrackedEpisode
import app.pluuu.kit.TrackedItem
import app.pluuu.kit.TrackerClient
import app.pluuu.kit.TrackerException
import app.pluuu.kit.TrackerFailure
import app.pluuu.kit.TrackerService
import app.pluuu.kit.TrackerToken
import app.pluuu.kit.TrackingEvent
import app.pluuu.player.BuildConfig
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** Verwaltet die verbundenen Dienste und meldet ihnen, was gerade läuft. */
class TrackerCenter(private val scope: CoroutineScope) {
    @Serializable
    data class Account(val token: TrackerToken? = null, val isEnabled: Boolean = true)

    private var accounts by mutableStateOf(Vault.load<Map<TrackerService, Account>>("tracker").orEmpty())
    private var current: Pair<String, Deferred<TrackedItem?>>? = null

    /** Meldungen laufen nacheinander, damit „Stopp" nie „Start" überholt. */
    private var queue: Job? = null

    /** Letztes Ergebnis je Dienst, zur Anzeige in den Einstellungen. */
    val messages = mutableStateMapOf<TrackerService, String>()

    /** Adressen, mit denen ein Dienst aus dem Browser zur App zurückkehrt. */
    val links = MutableSharedFlow<String>(extraBufferCapacity = 4)

    fun account(service: TrackerService) = accounts[service] ?: Account()
    fun isConnected(service: TrackerService) = account(service).token != null
    fun isAvailable(service: TrackerService) = clientId(service).isNotEmpty()
    fun client(service: TrackerService) = TrackerClient(service, clientId(service), BuildConfig.VERSION_NAME)

    /** Öffentliche Kennung, unter der Pluuu Player beim Dienst registriert ist. Steht in app/build.gradle.kts. */
    private fun clientId(service: TrackerService) = when (service) {
        TrackerService.Trakt -> BuildConfig.TRAKT_CLIENT_ID
        TrackerService.Simkl -> BuildConfig.SIMKL_CLIENT_ID
        TrackerService.WeTrakr -> BuildConfig.WETRAKR_CLIENT_ID
        TrackerService.AniList -> BuildConfig.ANILIST_CLIENT_ID
        TrackerService.MyAnimeList -> BuildConfig.MAL_CLIENT_ID
    }

    fun setEnabled(service: TrackerService, isEnabled: Boolean) = update(service, account(service).copy(isEnabled = isEnabled))

    fun connect(service: TrackerService, token: TrackerToken) {
        messages.remove(service)
        update(service, Account(token))
    }

    fun disconnect(service: TrackerService) {
        messages.remove(service)
        update(service, account(service).copy(token = null))
    }

    private fun update(service: TrackerService, account: Account) {
        accounts = accounts + (service to account)
        Vault.save("tracker", accounts)
    }

    fun report(event: TrackingEvent, item: JellyfinItem, progress: Double, client: JellyfinClient) {
        val active = TrackerService.entries.filter { account(it).isEnabled && isConnected(it) }
        if (active.isEmpty()) return
        val details = current?.takeIf { it.first == item.id }?.second ?: scope.async { describe(item, client) }.also { current = item.id to it }
        val previous = queue
        queue = scope.launch {
            previous?.join()
            val tracked = details.await() ?: return@launch
            for (service in active) send(event, tracked, progress, service)
        }
    }

    private suspend fun send(event: TrackingEvent, item: TrackedItem, progress: Double, service: TrackerService) {
        var token = account(service).token ?: return
        val client = client(service)
        try {
            if (token.needsRefresh() && token.refreshToken != null) {
                token = client.refresh(token)
                update(service, account(service).copy(token = token))
            }
            val name = item.episode?.let { "${item.title} S${it.season} E${it.number}" } ?: item.title
            if (service.tracksOnlyAnime) {
                // Diese Dienste kennen keinen laufenden Film, nur gesehene Folgen.
                if (!item.isAnime || event != TrackingEvent.Stop || progress < 80) return
                messages[service] = if (client.markWatched(item, token)) "$name eingetragen" else "$name nicht geändert"
            } else {
                client.scrobble(event, item, progress, token)
                messages[service] = when (event) {
                    TrackingEvent.Start -> "Läuft gerade: $name"
                    TrackingEvent.Pause -> "Pausiert: $name"
                    TrackingEvent.Stop -> if (progress >= 80) "$name als gesehen eingetragen" else "$name gemerkt bei ${progress.toInt()} %"
                }
            }
        } catch (error: TrackerException) {
            if (error.failure == TrackerFailure.SignedOut) update(service, account(service).copy(token = null))
            messages[service] = error.message.orEmpty()
        } catch (_: IOException) {
            messages[service] = "Keine Verbindung zum Dienst."
        }
    }

    /** Holt die Kennungen des Titels. Bei Folgen zählen die der Serie. */
    private suspend fun describe(item: JellyfinItem, client: JellyfinClient): TrackedItem? = try {
        fun ids(item: JellyfinItem) = item.providerIds.orEmpty().mapNotNull { (name, id) -> id?.let { name.lowercase() to it } }.toMap()
        val details = client.item(item.id)
        val (seriesId, season, number) = Triple(details.seriesId, details.parentIndexNumber, details.indexNumber)
        if (details.kind != ItemKind.Episode) TrackedItem(details.title, details.productionYear, ids(details), null, details.isAnime)
        else if (seriesId == null || season == null || number == null) null
        else client.item(seriesId).let { TrackedItem(it.title, it.productionYear, ids(it), TrackedEpisode(season, number, ids(details)), it.isAnime) }
    } catch (_: JellyfinException) {
        null
    }
}
