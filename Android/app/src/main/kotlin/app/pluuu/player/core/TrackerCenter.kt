package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.DiscoverItem
import app.pluuu.kit.Handover
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.SharedHttp
import app.pluuu.kit.TrackedEpisode
import app.pluuu.kit.TrackedItem
import app.pluuu.kit.TrackerCatalog
import app.pluuu.kit.TrackerClient
import app.pluuu.kit.TrackerException
import app.pluuu.kit.TrackerFailure
import app.pluuu.kit.TrackerService
import app.pluuu.kit.TrackerToken
import app.pluuu.kit.TrackingEvent
import app.pluuu.kit.asDiscoverItem
import app.pluuu.player.BuildConfig
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable

/** Verwaltet die verbundenen Dienste und meldet ihnen, was gerade läuft. */
class TrackerCenter(private val scope: CoroutineScope, private val server: () -> JellyfinClient?) {
    @Serializable
    data class Account(
        val token: TrackerToken? = null, val isEnabled: Boolean = true,
        /** Ob die App dort weitermacht, wo der Dienst aufgehört hat. */
        val resumes: Boolean = false,
    )

    private var accounts by mutableStateOf(Vault.load<Map<TrackerService, Account>>("tracker").orEmpty())
    private var current: Pair<String, Deferred<TrackedItem?>>? = null

    /** Meldungen laufen nacheinander, damit „Stopp" nie „Start" überholt. */
    private var queue: Job? = null

    /** Letztes Ergebnis je Dienst, zur Anzeige in den Einstellungen. */
    val messages = mutableStateMapOf<TrackerService, String>()

    /** Adressen, mit denen ein Dienst aus dem Browser zur App zurückkehrt. */
    val links = MutableSharedFlow<String>(extraBufferCapacity = 4)

    /** Für Dienste, die nach der Anmeldung im Browser selbst zur App zurückkehren. */
    suspend fun signInWithBrowser(service: TrackerService, open: (String) -> Unit): TrackerToken {
        val client = client(service)
        val (verifier, state) = TrackerClient.makeVerifier() to UUID.randomUUID().toString()
        open(client.authorizationUrl(verifier, state))
        val link = withTimeoutOrNull(600_000) { links.first { it.startsWith("${TrackerService.CALLBACK_SCHEME}://${service.name.lowercase()}", ignoreCase = true) } }
        return client.tokenFromCallback(link ?: throw TrackerException(TrackerFailure.Expired), verifier, state)
    }

    /** Der QR-Code, den der Fernseher gerade zeigt. */
    var handover: Handover? = null

    /** Das Handy hat eine Anmeldung geschickt. Gehört sie nicht zu dem Code, der gerade zu sehen ist, passiert nichts. */
    fun receive(message: String) {
        val screen = handover ?: return
        val token = screen.open(message) ?: return
        handover = null
        connect(screen.service, token)
    }

    /** Wird nach jedem An- und Abmelden gerufen. */
    var onSession: (TrackerService) -> Unit = {}

    /** Laufende Erneuerungen. Trakt nimmt ein Erneuerungstoken nur einmal an, zwei zugleich würden den Benutzer abmelden. */
    private val renewals = mutableMapOf<TrackerService, Deferred<TrackerToken>>()

    /**
     * Nur bei Prüfungen: Der Beispielserver spielt die Dienste selbst nach. Er läuft auf dem eigenen Gerät und nennt seinen Benutzer „demo“,
     * bei echten Servern steht dort eine lange Nummer.
     */
    val stage: String? get() = server()?.takeIf { it.credentials?.userId == "demo" && it.baseUrl.startsWith("http://127.0.0.1:") }?.let { "${it.baseUrl}/tracker/" }

    /** Leitet Anfragen an die Dienste zum Beispielserver um. Ein echtes Token bekommt er dabei nie zu sehen. */
    private val rerouted by lazy {
        SharedHttp.newBuilder().addInterceptor { chain ->
            val request = chain.request()
            val address = stage?.let { request.url.toString().replaceFirst("https://", it) } ?: return@addInterceptor chain.proceed(request)
            chain.proceed(request.newBuilder().url(address).apply { if (request.header("Authorization") != "Bearer demo-tracker") removeHeader("Authorization") }.build())
        }.build()
    }

    fun account(service: TrackerService) = accounts[service] ?: Account()
    fun isConnected(service: TrackerService) = account(service).token != null
    fun isAvailable(service: TrackerService) = clientId(service).isNotEmpty()
    fun client(service: TrackerService) = TrackerClient(service, clientId(service), BuildConfig.VERSION_NAME, http)

    /** Verbindung zu den Diensten, bei Prüfungen zum Beispielserver. */
    val http get() = if (stage == null) SharedHttp else rerouted

    /** Öffentliche Kennung, unter der Pluuu Player beim Dienst registriert ist. Steht in app/build.gradle.kts. */
    private fun clientId(service: TrackerService) = when (service) {
        TrackerService.Trakt -> BuildConfig.TRAKT_CLIENT_ID
        TrackerService.Simkl -> BuildConfig.SIMKL_CLIENT_ID
        TrackerService.WeTrakr -> BuildConfig.WETRAKR_CLIENT_ID
        TrackerService.AniList -> BuildConfig.ANILIST_CLIENT_ID
        TrackerService.MyAnimeList -> BuildConfig.MAL_CLIENT_ID
    }

    fun setEnabled(service: TrackerService, isEnabled: Boolean) = update(service, account(service).copy(isEnabled = isEnabled))

    fun setResumes(service: TrackerService, resumes: Boolean) = update(service, account(service).copy(resumes = resumes))

    /** Wartet, bis die letzte Meldung bei den Diensten ist, aber nicht ewig. */
    suspend fun settle() {
        withTimeoutOrNull(5000) { queue?.join() }
    }

    fun connect(service: TrackerService, token: TrackerToken) {
        messages.remove(service)
        update(service, Account(token, resumes = account(service).resumes))
        onSession(service)
    }

    fun disconnect(service: TrackerService) {
        messages.remove(service)
        update(service, account(service).copy(token = null))
        onSession(service)
    }

    /** Der Dienst nimmt das Token nicht mehr an. */
    fun expire(service: TrackerService) {
        if (!isConnected(service)) return
        disconnect(service)
        messages[service] = TrackerException(TrackerFailure.SignedOut).message.orEmpty()
    }

    /** Gültiges Token, falls nötig erneuert. null ohne Anmeldung. */
    suspend fun token(service: TrackerService): TrackerToken? {
        val token = account(service).token ?: return null
        if (!token.needsRefresh() || token.refreshToken == null) return token
        val renewal = renewals.getOrPut(service) {
            scope.async(start = CoroutineStart.LAZY) {
                try {
                    val fresh = client(service).refresh(token)
                    // Wer sich inzwischen abgemeldet hat, bleibt abgemeldet.
                    if (account(service).token == token) update(service, account(service).copy(token = fresh))
                    fresh
                } finally {
                    renewals.remove(service)
                }
            }
        }
        return try {
            renewal.await()
        } catch (error: TrackerException) {
            if (error.failure == TrackerFailure.SignedOut) expire(service)
            throw error
        }
    }

    private fun update(service: TrackerService, account: Account) {
        accounts = accounts + (service to account)
        Vault.save("tracker", accounts)
    }

    /**
     * Führt etwas mit einem Titel bei allen Diensten aus, bei denen man angemeldet ist, zum Beispiel bewerten.
     * @return Wo es geklappt hat, sonst der Grund.
     */
    suspend fun everywhere(item: JellyfinItem, only: Set<TrackerService> = TrackerCatalog.services.toSet(), action: suspend (TrackerCatalog, DiscoverItem, TrackerToken) -> Unit): Pair<List<TrackerService>, String?> {
        val done = mutableListOf<TrackerService>()
        var problem: String? = null
        for (service in TrackerCatalog.services) if (service in only && isConnected(service)) try {
            val entry = item.asDiscoverItem(service)
            val token = token(service)
            if (entry != null && token != null) {
                action(TrackerCatalog(client(service)), entry, token)
                done += service
            } else problem = "$service erkennt diesen Titel nicht."
        } catch (error: TrackerException) {
            problem = error.message
        } catch (_: IOException) {
            problem = "Keine Verbindung zu $service."
        }
        return done to problem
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
        val client = client(service)
        try {
            val token = token(service) ?: return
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
            if (error.failure == TrackerFailure.SignedOut) expire(service)
            messages[service] = error.message.orEmpty()
        } catch (_: IOException) {
            messages[service] = "Keine Verbindung zum Dienst."
        }
    }

    /** Holt die Kennungen des Titels. Bei Folgen zählen die der Serie. */
    private suspend fun describe(item: JellyfinItem, client: JellyfinClient): TrackedItem? = try {
        fun ids(item: JellyfinItem) = item.providerIds.orEmpty().mapNotNull { (name, id) -> id?.let { name.lowercase() to it } }.toMap()
        val details = client.recognized(client.item(item.id))
        val (seriesId, season, number) = Triple(details.seriesId, details.parentIndexNumber, details.indexNumber)
        if (details.kind != ItemKind.Episode) TrackedItem(details.title, details.productionYear, ids(details), null, details.isAnime)
        else if (seriesId == null || season == null || number == null) null
        else client.recognized(client.item(seriesId)).let { TrackedItem(it.title, it.productionYear, ids(it), TrackedEpisode(season, number, ids(details)), it.isAnime) }
    } catch (_: JellyfinException) {
        null
    }
}
