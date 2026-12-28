package app.pluuu.player.core

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.IBinder
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import app.pluuu.kit.ExternalSubtitle
import app.pluuu.kit.ImageShape
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.JellyfinMediaSource
import app.pluuu.kit.PlaybackPlan
import app.pluuu.kit.SharedHttp
import app.pluuu.kit.StreamCandidate
import app.pluuu.kit.StreamMethod
import app.pluuu.kit.VersionInfo
import app.pluuu.kit.await
import app.pluuu.kit.closeLater
import app.pluuu.kit.playbackPlan
import app.pluuu.kit.reportOffline
import app.pluuu.player.MainActivity
import app.pluuu.player.PluuuApp
import app.pluuu.player.R
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.Request
import okhttp3.Response

@Serializable
enum class DownloadState { Waiting, Loading, Paused, Failed, Finished }

/** Ein geladener oder gerade ladender Titel. */
@Serializable
data class Download(
    val item: JellyfinItem,
    /** Name des Ordners in [Folders.downloads]. */
    val folder: String,
    val sourceId: String? = null,
    val sourceName: String? = null,
    val state: DownloadState = DownloadState.Waiting,
    val message: String? = null,
    val file: String? = null,
    val subtitles: List<Subtitle> = emptyList(),
    val received: Long = 0,
    val expected: Long = 0,
    /** Prüfsumme des Servers zur Datei. Hat sie sich geändert, beginnt der Download von vorn. */
    val tag: String? = null,
    /** Zuletzt geschaute Stelle, solange der Server sie noch nicht kennt. */
    val position: Double? = null,
    /** Ohne Verbindung bis zum Ende geschaut, der Server weiß es noch nicht. */
    val isWatched: Boolean = false,
) {
    @Serializable
    data class Subtitle(val file: String, val title: String? = null, val language: String? = null, val format: String? = null, val isForced: Boolean = false, val isHearingImpaired: Boolean = false)

    val id: String get() = item.id
    val place: File get() = File(Folders.downloads, folder)
    val progress: Float get() = if (expected > 0) (received.toFloat() / expected).coerceAtMost(1f) else 0f
    val isActive: Boolean get() = state == DownloadState.Waiting || state == DownloadState.Loading
}

/** Lädt Filme und Folgen auf das Gerät. Unterbrochene Downloads gehen an derselben Stelle weiter, auch nach einem Neustart. */
class DownloadCenter(private val context: Context, private val app: AppModel) {
    private class DownloadException(message: String) : Exception(message)

    var all by mutableStateOf(Preferences.load<List<Download>>("downloads").orEmpty().map { if (it.state == DownloadState.Loading) it.copy(state = DownloadState.Waiting) else it })
        private set

    private val http = SharedHttp.newBuilder().readTimeout(60, TimeUnit.SECONDS).build()
    private val running = mutableMapOf<String, Job>()
    private val preparing = Mutex()
    private var isAllowed: Boolean? = null

    // Abfragen

    operator fun get(id: String) = all.firstOrNull { it.id == id }
    fun isFinished(id: String) = get(id)?.state == DownloadState.Finished
    val activeCount: Int get() = all.count { it.isActive }
    val usedBytes: Long get() = all.filter { it.state == DownloadState.Finished }.sumOf { it.received }
    val freeBytes: Long get() = Folders.downloads.usableSpace

    fun image(id: String, isWide: Boolean): File? = get(id)?.let { download ->
        (if (isWide) listOf("breit.jpg", "plakat.jpg") else listOf("plakat.jpg", "breit.jpg")).map { File(download.place, it) }.firstOrNull(File::exists)
    }

    // Steuern

    fun add(item: JellyfinItem, version: JellyfinMediaSource? = null) {
        get(item.id)?.let {
            if (it.state != DownloadState.Failed && it.state != DownloadState.Paused) return
            // Dieselbe Fassung geht weiter, wo sie aufgehört hat.
            if (version == null || version.id == it.sourceId) return resume(item.id)
            remove(item.id)
        }
        // Jeder Download bekommt seinen eigenen Ordner. Sonst hinge die neue Fassung am angefangenen Teil der alten.
        val folder = item.id.filter(Char::isLetterOrDigit).take(40) + "-" + System.currentTimeMillis().toString(36)
        change(all + Download(item, folder, sourceId = version?.id, sourceName = version?.let { VersionInfo(it).title }))
        pump()
    }

    fun pause(id: String) {
        update(id) { it.copy(state = DownloadState.Paused) }
        running.remove(id)?.cancel()
        pump()
    }

    fun resume(id: String) {
        if (get(id)?.state != DownloadState.Paused && get(id)?.state != DownloadState.Failed) return
        update(id) { it.copy(state = DownloadState.Waiting, message = null) }
        pump()
    }

    fun remove(id: String) {
        val download = get(id) ?: return
        val job = running.remove(id)
        job?.cancel()
        change(all - download)
        app.scope.launch {
            job?.join()
            withContext(Dispatchers.IO) { download.place.deleteRecursively() }
        }
        pump()
    }

    // Übertragen

    private val network = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    init {
        // Kommt das WLAN zurück, laden wartende Titel von selbst weiter.
        network.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                app.scope.launch { if (all.any { it.state == DownloadState.Waiting }) pump() }
            }
        })
    }

    private val canLoad: Boolean
        get() {
            val found = network.getNetworkCapabilities(network.activeNetwork) ?: return false
            return !app.settings.downloadsOnlyOnWifi || found.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        }

    /** Ob gerade wirklich etwas lädt. Wer nur auf WLAN wartet, braucht keinen Hinweis von Android. */
    val isRunning: Boolean get() = running.isNotEmpty()

    /** Startet wartende Downloads, höchstens zwei gleichzeitig. */
    fun pump() {
        val client = app.client
        val waiting = if (client == null) emptyList() else all.filter { it.state == DownloadState.Waiting && it.id !in running }
        val canLoad = waiting.isEmpty() || this.canLoad
        if (client != null) for (download in waiting) {
            if (running.size >= 2) break
            if (!canLoad) {
                if (download.message == null) update(download.id) { it.copy(message = "Wartet auf WLAN. In den Einstellungen kannst du mobile Daten erlauben.") }
                continue
            }
            running[download.id] = app.scope.launch { run(download.id, client) }
        }
        // Solange etwas lädt, hält ein Dienst mit Hinweis die App am Leben.
        if (isRunning) DownloadService.start(context)
    }

    private suspend fun run(id: String, client: JellyfinClient) {
        try {
            var rejection: DownloadException? = null
            for (way in prepare(id, client)) {
                try {
                    transfer(id, way)
                    rejection = null
                    break
                } catch (error: DownloadException) {
                    rejection = error
                }
            }
            rejection?.let { throw it }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            // Ist das WLAN weg, geht es an derselben Stelle weiter, sobald es zurück ist.
            if (error is IOException && !canLoad) {
                running.remove(id)
                update(id) { it.copy(state = DownloadState.Waiting, message = null) }
                return pump()
            }
            val text = when (error) {
                is DownloadException -> error.message
                is IOException -> "Die Verbindung ist abgebrochen. Tippe auf „Noch mal versuchen“, es geht an derselben Stelle weiter."
                else -> Formats.errorText(error)
            }
            update(id) { it.copy(state = DownloadState.Failed, message = text) }
        }
        running.remove(id)
        pump()
    }

    /** Nacheinander, denn Plugins suchen ihre Quellen erst auf Anfrage und wären sonst überfordert. */
    private suspend fun prepare(id: String, client: JellyfinClient): List<StreamCandidate> = preparing.withLock {
        val download = get(id) ?: throw CancellationException()
        val allowed = isAllowed ?: client.allowsDownloads().also { isAllowed = it }
        if (!allowed) throw DownloadException("Dein Server erlaubt diesem Benutzer keine Downloads.")
        var plan = client.playbackPlan(id, app.codecs.profile, download.sourceId)
        if (download.sourceId == null) app.settings.downloadQuality.pick(plan.versions)?.let { if (it.id != plan.source.id) plan = client.playbackPlan(id, app.codecs.profile, it.id) }
        val ways = plan.candidates.filter { it.method != StreamMethod.Transcode && !it.isPlaylist }.ifEmpty { throw DownloadException("Diese Quelle gibt es nur als Stream. Wähle eine andere.") }
        download.place.mkdirs()
        val size = plan.source.size
        // Ein halbes Gigabyte bleibt frei, sonst wird das Gerät träge.
        if (size != null && size - File(download.place, PART).length() > freeBytes - 500_000_000) throw DownloadException("Zu wenig Speicher. Gebraucht werden ${Formats.fileSize(size)}.")
        val details = try {
            client.item(id)
        } catch (_: JellyfinException) {
            download.item
        }
        update(id) {
            it.copy(item = details, sourceId = plan.source.id, sourceName = VersionInfo(plan.source).title, expected = size ?: it.expected, state = DownloadState.Loading, message = null)
        }
        app.scope.launch { saveExtras(id, plan, details, client) }
        ways
    }

    /** Überträgt die Datei. Ist ein Teil schon da, geht es dort weiter, solange der Server das erlaubt. */
    private suspend fun transfer(id: String, way: StreamCandidate) {
        val download = get(id) ?: throw CancellationException()
        val part = File(download.place, PART)
        var known = part.length()
        val request = Request.Builder().url(way.url).apply { way.headers.forEach { (name, value) -> header(name, value) } }.apply { if (known > 0) header("Range", "bytes=$known-") }.build()
        val response = http.newCall(request).await()
        val isWhole = response.code == 416 && response.header("Content-Range")?.substringAfter('/')?.toLongOrNull() == known
        if (isWhole) response.closeLater() else {
            val tag = response.header("ETag") ?: response.header("Last-Modified")
            if (known > 0 && (response.code == 416 || response.code == 206 && download.tag != null && tag != null && tag != download.tag)) {
                // Die Datei auf dem Server ist eine andere als beim letzten Mal.
                response.closeLater()
                part.delete()
                update(id) { it.copy(tag = null) }
                return transfer(id, way)
            }
            // Manche Quellen antworten mit einer Fehlerseite statt mit dem Film.
            val type = response.header("Content-Type").orEmpty()
            if (!response.isSuccessful || type.startsWith("text/") || "json" in type || "mpegurl" in type) {
                response.closeLater()
                throw DownloadException("Die Quelle hat keine Datei geliefert. Versuch es mit einer anderen.")
            }
            val continues = response.code == 206
            if (!continues) known = 0
            val length = response.body.contentLength()
            val expected = if (length > 0) known + length else download.expected
            update(id) { it.copy(tag = tag, expected = expected, received = known) }
            known = copy(id, response, part, continues, known)
            if (length > 0 && known < expected) throw IOException("Unvollständig")
        }
        if (known < 50_000) throw DownloadException("Die Quelle hat keine Datei geliefert. Versuch es mit einer anderen.")
        val container = get(id)?.item?.mediaSources?.firstOrNull { it.id == download.sourceId }?.container?.substringBefore(',')?.takeIf { it in setOf("mkv", "mp4", "m4v", "mov", "avi", "ts", "webm") }
        val name = "video.${container ?: "mkv"}"
        part.renameTo(File(download.place, name))
        update(id) { it.copy(state = DownloadState.Finished, file = name, received = known, expected = known, message = null) }
    }

    private suspend fun copy(id: String, response: Response, part: File, continues: Boolean, start: Long): Long = withContext(Dispatchers.IO) {
        var received = start
        response.use {
            FileOutputStream(part, continues).use { target ->
                val source = response.body.byteStream()
                val buffer = ByteArray(1 shl 17)
                var reported = System.currentTimeMillis()
                while (true) {
                    ensureActive()
                    val count = source.read(buffer)
                    if (count < 0) break
                    target.write(buffer, 0, count)
                    received += count
                    if (System.currentTimeMillis() - reported < 600) continue
                    reported = System.currentTimeMillis()
                    val now = received
                    withContext(Dispatchers.Main) { all = all.map { if (it.id == id && it.state == DownloadState.Loading) it.copy(received = now) else it } }
                }
            }
        }
        received
    }

    /** Bilder und Untertitel, damit auch ohne Verbindung alles da ist. */
    private suspend fun saveExtras(id: String, plan: PlaybackPlan, item: JellyfinItem, client: JellyfinClient) {
        val place = get(id)?.place ?: return
        suspend fun fetch(url: String?, name: String): Boolean = url != null && attempt {
            // Das Token bekommt nur der eigene Server.
            val request = Request.Builder().url(url).apply { if (client.owns(url)) header("Authorization", client.authorizationHeader) }.build()
            val response = http.newCall(request).await()
            withContext(Dispatchers.IO) {
                response.use {
                    if (it.isSuccessful) File(place, name).writeBytes(it.body.bytes())
                    it.isSuccessful
                }
            }
        } == true
        fetch(client.imageUrl(item, ImageShape.Poster, 500), "plakat.jpg")
        fetch(client.imageUrl(item, ImageShape.Landscape, 900), "breit.jpg")
        val saved = plan.externalSubtitles.mapIndexedNotNull { index, subtitle ->
            val name = "untertitel-$index.${subtitle.format?.filter(Char::isLetter)?.take(8)?.ifEmpty { null } ?: "srt"}"
            if (fetch(subtitle.url, name)) Download.Subtitle(name, subtitle.title, subtitle.language, subtitle.format, subtitle.isForced, subtitle.isHearingImpaired) else null
        }
        update(id) { it.copy(subtitles = saved) }
    }

    private fun update(id: String, change: (Download) -> Download) = change(all.map { if (it.id == id) change(it) else it })

    private fun change(downloads: List<Download>) {
        all = downloads
        background.launch { Preferences.save("downloads", downloads) }
    }

    /** Nach dem Abmelden gelten Erlaubnis und Anmeldung nicht mehr. */
    fun sessionChanged() {
        isAllowed = null
        pump()
    }

    // Abspielen ohne Verbindung

    fun plan(item: JellyfinItem): PlaybackPlan? {
        val download = get(item.id)?.takeIf { it.state == DownloadState.Finished } ?: return null
        val video = download.file?.let { File(download.place, it) }?.takeIf(File::exists) ?: return null
        val source = download.item.mediaSources?.firstOrNull { it.id == download.sourceId } ?: JellyfinMediaSource(id = download.sourceId, name = download.sourceName)
        return PlaybackPlan(
            item.id, source, listOf(source), null, listOf(StreamCandidate(StreamMethod.Local, video.toURI().toString())),
            download.subtitles.map { ExternalSubtitle(File(download.place, it.file).toURI().toString(), it.title, it.language, it.format, it.isForced, it.isHearingImpaired) },
        )
    }

    /** Kurz vor dem Ende gilt der Titel als gesehen und beginnt beim nächsten Mal von vorn. */
    fun remember(position: Double, duration: Double, item: JellyfinItem) {
        val isWatched = duration > 0 && position / duration > 0.92
        update(item.id) { it.copy(position = if (isWatched) 0.0 else position, isWatched = isWatched) }
    }

    fun markSynced(itemId: String) = update(itemId) { it.copy(position = null, isWatched = false) }

    fun episodeAfter(item: JellyfinItem): JellyfinItem? {
        fun order(item: JellyfinItem) = (item.parentIndexNumber ?: 0) * 10_000 + (item.indexNumber ?: 0)
        return if (item.seriesId == null || item.kind != ItemKind.Episode) null
        else all.filter { it.state == DownloadState.Finished && it.item.seriesId == item.seriesId }.map { it.item }.filter { order(it) > order(item) }.minByOrNull(::order)
    }

    /** Meldet dem Server nach, was ohne Verbindung geschaut wurde. */
    suspend fun syncPositions() {
        val client = app.client ?: return
        for (download in all.filter { (it.position ?: 0.0) > 0 || it.isWatched }) {
            try {
                if (download.isWatched) client.setPlayed(true, download.id) else client.reportOffline(download.id, download.sourceId, download.position ?: 0.0)
            } catch (_: JellyfinException) {
                return
            }
            markSynced(download.id)
        }
    }

    private companion object {
        const val PART = "video.teil"
    }
}

/** Zeigt den Fortschritt als Hinweis. Ohne ihn hielte Android die Downloads an, sobald die App im Hintergrund ist. */
class DownloadService : Service() {
    private var job: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val app = (application as PluuuApp).model
        val type = if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        try {
            ServiceCompat.startForeground(this, 1, notification(app.downloads), type)
        } catch (_: RuntimeException) {
            // Aus dem Hintergrund erlaubt Android den Dienst nicht immer. Dann laden die Dateien, solange die App offen ist.
            stopSelf()
            return START_NOT_STICKY
        }
        if (job == null) job = app.scope.launch {
            while (app.downloads.isRunning) {
                getSystemService(NotificationManager::class.java).notify(1, notification(app.downloads))
                delay(1500)
            }
            ServiceCompat.stopForeground(this@DownloadService, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        job?.cancel()
        super.onDestroy()
    }

    private fun notification(downloads: DownloadCenter): Notification {
        val current = downloads.all.firstOrNull { it.state == DownloadState.Loading }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.hinweis).setContentTitle(current?.item?.title ?: "Downloads")
            .setContentText(if (downloads.activeCount > 1) "Noch ${downloads.activeCount} Titel" else "Wird geladen").setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .setProgress(100, ((current?.progress ?: 0f) * 100).toInt(), current == null || current.expected <= 0).build()
    }

    companion object {
        private const val CHANNEL = "downloads"

        fun start(context: Context) {
            if (Build.VERSION.SDK_INT >= 26) context.getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW))
            try {
                ContextCompat.startForegroundService(context, Intent(context, DownloadService::class.java))
            } catch (_: RuntimeException) {
            }
        }
    }
}
