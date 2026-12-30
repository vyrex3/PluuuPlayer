package app.pluuu.kit

import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.pow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** Ein anderes Gerät, das gerade am selben Server angemeldet ist und sich steuern lässt. */
@Serializable
data class RemoteDevice(
    val id: String = "", val deviceId: String? = null, val deviceName: String? = null, val client: String? = null, val userName: String? = null, val supportsRemoteControl: Boolean? = null,
    val supportedCommands: List<String>? = null, val nowPlayingItem: JellyfinItem? = null, val playState: State? = null, val transcodingInfo: Transcoding? = null,
) {
    @Serializable
    data class State(
        val positionTicks: Long? = null, val isPaused: Boolean? = null, val isMuted: Boolean? = null, val canSeek: Boolean? = null, val volumeLevel: Int? = null,
        /** Welche Fassung des Titels dort läuft. */
        val mediaSourceId: String? = null,
        val audioStreamIndex: Int? = null, val subtitleStreamIndex: Int? = null, val playMethod: String? = null,
    )

    /** Was der Server für das Gerät gerade umwandelt. */
    @Serializable
    data class Transcoding(
        val audioCodec: String? = null, val videoCodec: String? = null, val isVideoDirect: Boolean? = null, val isAudioDirect: Boolean? = null, val bitrate: Int? = null, val width: Int? = null, val height: Int? = null,
        val audioChannels: Int? = null,
    )

    /** Pluuu Player versteht mehr als andere Apps, zum Beispiel eine andere Tonausgabe. */
    val isPluuu: Boolean get() = client?.startsWith("Pluuu") == true

    val name: String get() = deviceName?.takeIf { it.isNotEmpty() } ?: client ?: "Gerät"
    val isPaused: Boolean get() = playState?.isPaused == true
    val seconds: Double get() = Ticks.seconds(playState?.positionTicks ?: 0)
    fun can(command: String) = supportedCommands?.contains(command) == true

    /** Startet die App dort neu, ändert sich ihre Sitzung. An der Gerätekennung ist sie trotzdem zu erkennen. */
    fun isSame(other: RemoteDevice) = findIn(listOf(other)) != null

    /** Befehl zum Umschalten, falls das Gerät ihn versteht. 1: eins weiter runter in der Senderliste, -1: eins hoch. */
    fun zap(step: Int): String? = (if (step > 0) "ChannelUp" else "ChannelDown").takeIf(::can)

    /** Dieses Gerät in einer neuen Liste. Nach einem Neustart hat es eine andere Sitzung, dann zählt die Gerätekennung, aber nur, wenn sie eindeutig ist. */
    fun findIn(devices: List<RemoteDevice>): RemoteDevice? =
        devices.firstOrNull { id.isNotEmpty() && it.id == id } ?: deviceId?.takeIf { it.isNotBlank() }?.let { own -> devices.filter { it.deviceId == own }.singleOrNull() }
}

/** Was ein anderes Gerät von dieser App möchte. */
sealed interface RemoteOrder {
    data class Play(val itemIds: List<String>, val startSeconds: Double?, val mediaSourceId: String?, val startIndex: Int) : RemoteOrder
    data class Playstate(val command: String, val seconds: Double?) : RemoteOrder
    data class General(val name: String, val arguments: Map<String, String>) : RemoteOrder

    companion object {
        /** @return null für alles, was keine Bitte an den Player ist. */
        fun read(type: String, data: JsonElement?): RemoteOrder? {
            fun value(name: String) = (data as? JsonObject)?.get(name) as? JsonPrimitive
            fun seconds(name: String) = value(name)?.longOrNull?.let(Ticks::seconds)
            return when (type) {
                "Play" -> ((data as? JsonObject)?.get("ItemIds") as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }?.takeIf { it.isNotEmpty() }
                    ?.let { Play(it, seconds("StartPositionTicks"), value("MediaSourceId")?.contentOrNull, value("StartIndex")?.intOrNull ?: 0) }
                "Playstate" -> value("Command")?.contentOrNull?.let { Playstate(it, seconds("SeekPositionTicks")) }
                "GeneralCommand" -> value("Name")?.contentOrNull?.let { name ->
                    val arguments = ((data as? JsonObject)?.get("Arguments") as? JsonObject).orEmpty().mapNotNull { (key, entry) -> (entry as? JsonPrimitive)?.contentOrNull?.let { key.lowercase() to it } }
                    // „Volume“ und „volume“ zugleich: Niemand weiß, was gemeint ist.
                    if (arguments.distinctBy { it.first }.size < arguments.size) null else General(name, arguments.toMap())
                }
                else -> null
            }
        }
    }
}

/** Kopf einer Nachricht zwischen zwei Pluuu Playern. Eigene Befehle lässt der Server nicht durch, eine Nachricht schon. */
const val PLUUU_ORDER = "pluuu-befehl"

/** Bittet ein anderes Gerät um eine andere Tonausgabe. */
suspend fun JellyfinClient.setAudioLayout(device: RemoteDevice, layout: AudioLayout) = command(device, "DisplayMessage", "Header" to PLUUU_ORDER, "Text" to "ton=${layout.name}", "TimeoutMs" to "1000")

/** Die gewünschte Tonausgabe, falls eine Nachricht danach fragt. */
fun audioLayoutOf(text: String): AudioLayout? = AudioLayout.entries.firstOrNull { text == "ton=${it.name}" }

/** Befehle, die diese App versteht. */
val REMOTE_COMMANDS = listOf(
    "MoveUp", "MoveDown", "MoveLeft", "MoveRight", "Select", "Back", "GoHome", "GoToSearch", "GoToSettings", "VolumeUp", "VolumeDown", "Mute", "Unmute", "ToggleMute", "SetVolume", "SetAudioStreamIndex",
    "SetSubtitleStreamIndex", "DisplayMessage", "ChannelUp", "ChannelDown", "PlayState", "PlayNext", "Play",
)

/** Meldet dem Server, dass sich diese App steuern lässt. Gilt, solange die Leitung des [ServerSocket] steht. */
suspend fun JellyfinClient.reportCapabilities(commands: List<String> = REMOTE_COMMANDS) = sendWithoutResult(
    "POST", "/Sessions/Capabilities/Full",
    body = buildJsonObject {
        putJsonArray("PlayableMediaTypes") {
            add("Video")
            add("Audio")
        }
        putJsonArray("SupportedCommands") { commands.forEach { add(it) } }
        put("SupportsMediaControl", true)
        put("SupportsPersistentIdentifier", true)
    }.toString(),
)

/** Geräte, die dieser Benutzer steuern darf, ohne dieses hier. Was gerade spielt, steht vorn. */
suspend fun JellyfinClient.devices(): List<RemoteDevice> = send<List<RemoteDevice>>("GET", "/Sessions", listOf("controllableByUserId" to credentials?.userId, "activeWithinSeconds" to "960"))
    .filter { it.supportsRemoteControl == true && it.deviceId != info.deviceId }.sortedWith(compareBy({ it.nowPlayingItem == null }, { it.name.lowercase() }))

suspend fun JellyfinClient.playOn(device: RemoteDevice, itemId: String, startSeconds: Double = 0.0, mediaSourceId: String? = null) = sendWithoutResult(
    "POST", "/Sessions/${device.id}/Playing",
    listOf("playCommand" to "PlayNow", "itemIds" to itemId, "startPositionTicks" to if (startSeconds > 0) "${Ticks.from(startSeconds)}" else null, "mediaSourceId" to mediaSourceId),
)

/** @param command "PlayPause", "Pause", "Unpause", "Stop", "Seek", "NextTrack" … */
suspend fun JellyfinClient.steer(device: RemoteDevice, command: String, seconds: Double? = null) =
    sendWithoutResult("POST", "/Sessions/${device.id}/Playing/$command", listOf("seekPositionTicks" to seconds?.let { "${Ticks.from(it)}" }))

suspend fun JellyfinClient.command(device: RemoteDevice, name: String, vararg arguments: Pair<String, String>) = sendWithoutResult(
    "POST", "/Sessions/${device.id}/Command",
    body = buildJsonObject {
        put("Name", name)
        put("Arguments", buildJsonObject { arguments.forEach { (key, value) -> put(key, value) } })
    }.toString(),
)

/**
 * Dauerhafte Leitung zum Server. Über sie kommen Befehle anderer Geräte und die Absprachen der Watch Party. Reißt sie ab, baut sie sich von selbst neu auf.
 * [connected] und [received] laufen im [scope].
 */
class ServerSocket(private val client: JellyfinClient, scope: CoroutineScope, private val connected: suspend () -> Unit, private val received: suspend (String, JsonElement?) -> Unit) {
    private sealed interface Event {
        data object Open : Event
        data class Text(val text: String) : Event
        data object Closed : Event
    }

    private val http = SharedHttp.newBuilder().readTimeout(0, TimeUnit.SECONDS).pingInterval(0, TimeUnit.SECONDS).build()
    private val job: Job = scope.launch {
        var failures = 0
        while (isActive) {
            if (listen()) failures = 0
            // Erst schnell, dann immer seltener, höchstens jede Minute.
            delay(pause(failures++))
        }
    }

    fun close() = job.cancel()

    /** @return true, wenn die Leitung stand. */
    private suspend fun listen(): Boolean {
        val events = Channel<Event>(Channel.UNLIMITED)
        val request = try {
            // Aus http wird bei OkHttp von selbst ws.
            Request.Builder().url(client.url("/socket", listOf("deviceId" to client.info.deviceId))).header("Authorization", client.authorizationHeader).build()
        } catch (_: IllegalArgumentException) {
            return false
        }
        val socket = http.newWebSocket(
            request,
            object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) { events.trySend(Event.Open) }
                override fun onMessage(webSocket: WebSocket, text: String) { events.trySend(Event.Text(text)) }
                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { events.trySend(Event.Closed) }
                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { events.trySend(Event.Closed) }
            },
        )
        var isOpen = false
        var wait = Long.MAX_VALUE
        var said = System.nanoTime()
        try {
            while (true) {
                // Der Server trennt, wer sich eine Weile nicht meldet.
                val event = if (wait == Long.MAX_VALUE) events.receive() else kotlinx.coroutines.withTimeoutOrNull((wait - (System.nanoTime() - said) / 1_000_000).coerceAtLeast(1)) { events.receive() }
                when (event) {
                    null -> {
                        socket.send(KEEP_ALIVE)
                        said = System.nanoTime()
                    }
                    Event.Open -> {
                        isOpen = true
                        connected()
                    }
                    Event.Closed -> return isOpen
                    is Event.Text -> {
                        val (type, data) = read(event.text) ?: continue
                        if (type == "ForceKeepAlive") {
                            wait = ((data as? JsonPrimitive)?.intOrNull ?: 60).coerceAtLeast(10) * 500L
                            socket.send(KEEP_ALIVE)
                            said = System.nanoTime()
                        } else if (type != "KeepAlive") received(type, data)
                    }
                }
            }
        } finally {
            socket.cancel()
        }
    }

    companion object {
        private const val KEEP_ALIVE = """{"MessageType":"KeepAlive"}"""

        internal fun pause(failures: Int): Long = min(2000 * 2.0.pow(min(failures, 6)), 60_000.0).toLong()

        internal fun read(text: String): Pair<String, JsonElement?>? = try {
            (Json.parseToJsonElement(text) as? JsonObject)?.let { message -> (message["MessageType"] as? JsonPrimitive)?.contentOrNull?.let { it to message["Data"] } }
        } catch (_: SerializationException) {
            null
        }
    }
}
