package app.pluuu.player.core

import android.content.Context
import android.os.Build
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.ClientInfo
import app.pluuu.kit.Credentials
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.JellyfinMediaSource
import app.pluuu.kit.LiveProgram
import app.pluuu.kit.playbackPlan
import app.pluuu.player.BuildConfig
import app.pluuu.player.design.AppTheme
import app.pluuu.player.design.MascotLook
import app.pluuu.player.player.PlaybackController
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable

data class PlayRequest(val item: JellyfinItem, val fromBeginning: Boolean, val versionId: String? = null)

/** Öffnet die Auswahl „Quelle wählen". Die Fassungen laden dabei schon. */
class SourceRequest(val item: JellyfinItem, val fromBeginning: Boolean, val isDownload: Boolean, val versions: Deferred<List<JellyfinMediaSource>>)

/** Zustand der ganzen App: Anmeldung, Einstellungen und der eine Player. */
class AppModel(context: Context) {
    @Serializable
    private data class SavedSession(val baseUrl: String, val serverName: String, val credentials: Credentials)

    @Serializable
    private data class DeviceIdentity(val id: String = "")

    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val info: ClientInfo

    var client by mutableStateOf<JellyfinClient?>(null)
        private set
    var serverName by mutableStateOf("")
        private set

    /** Steigt, sobald sich der Fortschritt auf dem Server geändert hat. Ansichten laden dann neu. */
    var libraryVersion by mutableIntStateOf(0)
        private set
    var playRequest by mutableStateOf<PlayRequest?>(null)
    var sourceRequest by mutableStateOf<SourceRequest?>(null)

    var settings: PlayerSettings by saved("wiedergabe", PlayerSettings())
    var theme: AppTheme by saved("aussehen", AppTheme())
    var playerLook: PlayerLook by saved("player", PlayerLook())
    var mascot: MascotLook by saved("figur", MascotLook())

    val titles = TitleIndex()
    val searches = SearchHistory()
    val trackers = TrackerCenter(scope) { client }
    val discover = DiscoverCenter(trackers, titles, scope)
    val resume = ResumeCenter(trackers, discover)
    val songs = SongCenter(scope, trackers)
    val codecs = DeviceCodecs(context)
    val downloads = DownloadCenter(context, this)
    val playback = PlaybackController(context, this)

    private val categories = mutableMapOf<Category, CategoryModel>()
    private var liveModel: LiveModel? = null
    private var isPreparing = false

    init {
        val device = Preferences.load<DeviceIdentity>("geraet")?.takeIf { it.id.isNotEmpty() } ?: DeviceIdentity(UUID.randomUUID().toString()).also { Preferences.save("geraet", it) }
        val name = Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: "${Build.MANUFACTURER} ${Build.MODEL}"
        info = ClientInfo("Pluuu Player", name, device.id, BuildConfig.VERSION_NAME)
        Vault.load<SavedSession>("anmeldung")?.let {
            client = JellyfinClient(it.baseUrl, info, it.credentials)
            serverName = it.serverName
        }
    }

    // Kategorien

    fun model(category: Category, client: JellyfinClient) = categories.getOrPut(category) { CategoryModel(category, client, scope) }
    fun live(client: JellyfinClient) = liveModel ?: LiveModel(client, scope).also { liveModel = it }

    /** Was auf einem Sender gerade läuft. Während des Schauens wechselt die Sendung. */
    fun programOn(channel: JellyfinItem): LiveProgram? = liveModel?.current(channel.id) ?: channel.currentProgram?.takeIf { it.end?.isAfter(Instant.now()) == true }

    private fun forgetLibrary() {
        resume.forget()
        categories.clear()
        liveModel = null
        titles.close()
    }

    // Anmeldung

    /** Das Passwort wird nie gespeichert, nur das Token des Servers. */
    fun signedIn(client: JellyfinClient, serverName: String) {
        val credentials = client.credentials ?: return
        forgetLibrary()
        Vault.save("anmeldung", SavedSession(client.baseUrl, serverName, credentials))
        this.serverName = serverName
        this.client = client
        downloads.sessionChanged()
    }

    fun signOut() {
        val old = client
        Vault.delete("anmeldung")
        DiskCache.clear()
        forgetLibrary()
        client = null
        serverName = ""
        scope.launch {
            try {
                old?.signOut()
            } catch (_: JellyfinException) {
            }
        }
    }

    // Abspielen und laden

    fun play(title: JellyfinItem, fromBeginning: Boolean = false) {
        val item = resume.apply(title)
        // Sender haben nur eine Quelle, und Geladenes braucht keine.
        val asks = settings.sourceChoice != SourceChoice.Never && item.kind != ItemKind.Channel && !downloads.isFinished(item.id)
        if (asks) findVersions(item, fromBeginning, isDownload = false, isAlways = settings.sourceChoice == SourceChoice.Always)
        else playRequest = PlayRequest(item, fromBeginning)
    }

    fun download(item: JellyfinItem) {
        if (settings.downloadQuality == DownloadQuality.Ask) findVersions(item, false, isDownload = true, isAlways = false) else downloads.add(item)
    }

    /** Holt die Fassungen und fragt nur nach, wenn es etwas zu wählen gibt. */
    private fun findVersions(item: JellyfinItem, fromBeginning: Boolean, isDownload: Boolean, isAlways: Boolean) {
        val client = client ?: return
        if (isPreparing) return
        isPreparing = true
        val request = SourceRequest(item, fromBeginning, isDownload, scope.async { client.playbackPlan(item.id, codecs.profile).versions })
        scope.launch {
            // Antwortet der Server sofort und gibt es nur eine Fassung, startet der Film ohne Umweg.
            val versions = withTimeoutOrNull(700) { runCatching { request.versions.await() }.getOrNull() }
            isPreparing = false
            if (versions != null && versions.size < 2 && !isAlways) choose(versions.firstOrNull(), request) else sourceRequest = request
        }
    }

    fun choose(version: JellyfinMediaSource?, request: SourceRequest) {
        sourceRequest = null
        if (request.isDownload) downloads.add(request.item, version) else playRequest = PlayRequest(request.item, request.fromBeginning, version?.id)
    }

    fun libraryChanged() {
        libraryVersion++
    }
}

/** Wert, der sich beim Ändern von selbst speichert. */
private inline fun <reified T> saved(key: String, default: T) = object : kotlin.properties.ReadWriteProperty<Any?, T> {
    private var value by mutableStateOf(Preferences.load<T>(key) ?: default)
    override fun getValue(thisRef: Any?, property: kotlin.reflect.KProperty<*>): T = value
    override fun setValue(thisRef: Any?, property: kotlin.reflect.KProperty<*>, value: T) {
        if (this.value == value) return
        this.value = value
        background.launch { Preferences.save(key, value) }
    }
}
