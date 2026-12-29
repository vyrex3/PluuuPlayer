package app.pluuu.kit

import java.time.Duration
import java.time.Instant
import java.time.OffsetDateTime
import kotlin.math.abs
import kotlin.random.Random
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

/** Eine Watch Party. Auf dem Server ist das eine Gruppe von „SyncPlay", der Code steht in ihrem Namen. */
@Serializable
data class PartyGroup(val groupId: String = "", val groupName: String? = null, val state: String? = null, val participants: List<String>? = null)

/** Kurzer Code, mit dem Freunde beitreten. */
object PartyCode {
    // Ohne Zeichen, die sich leicht verwechseln lassen, wie 0 und O oder 1 und I.
    private const val LETTERS = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
    private const val PREFIX = "Pluuu "
    const val LENGTH = 5

    fun new(random: Random = Random): String = String(CharArray(LENGTH) { LETTERS[random.nextInt(LETTERS.length)] })

    /** Eingabe ohne Leerzeichen und Striche, in Großbuchstaben. */
    fun clean(input: String): String = input.uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }.replace('O', 'Q').replace('0', 'Q').replace('I', 'L').replace('1', 'L')

    fun groupName(code: String) = PREFIX + code
    fun of(group: PartyGroup): String? = group.groupName?.takeIf { it.startsWith(PREFIX) && it.length == PREFIX.length + LENGTH }?.drop(PREFIX.length)
    fun find(groups: List<PartyGroup>, code: String): PartyGroup? = groups.firstOrNull { group -> of(group)?.let { clean(it) == clean(code) } == true }
}

enum class PartyAction { Unpause, Pause, Seek, Stop }

/** Kennungen kommen mal mit, mal ohne Striche. */
fun plainId(id: String?): String = id.orEmpty().replace("-", "").lowercase()

/** Zeitangabe mit Bruchteilen von Sekunden. Beim gemeinsamen Schauen zählen sie. */
internal fun exactTime(text: String?): Instant? = text?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.recoverCatching { _ -> Instant.parse(it + "Z") }.getOrNull() }

private operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.get(name)
private fun JsonElement?.value(name: String): JsonPrimitive? = this[name] as? JsonPrimitive
private fun JsonElement?.text(name: String): String? = value(name)?.contentOrNull

/** Befehl an alle: zu diesem Zeitpunkt an dieser Stelle weiterspielen, anhalten oder springen. */
data class PartyCommand(val action: PartyAction, val playlistItemId: String, val at: Instant, val seconds: Double, val emittedAt: Instant) {
    companion object {
        fun read(data: JsonElement?): PartyCommand? {
            val action = PartyAction.entries.firstOrNull { it.name == data.text("Command") } ?: return null
            val at = exactTime(data.text("When")) ?: return null
            return PartyCommand(action, plainId(data.text("PlaylistItemId")), at, Ticks.seconds(data.value("PositionTicks")?.longOrNull ?: 0), exactTime(data.text("EmittedAt")) ?: at)
        }
    }
}

/** Was die Gruppe schaut. */
data class PartyQueue(val reason: String, val lastUpdate: Instant?, val playlist: List<Entry>, val index: Int, val startSeconds: Double, val isPlaying: Boolean) {
    data class Entry(val itemId: String, val playlistItemId: String)

    val current: Entry? get() = playlist.getOrNull(index)
}

/** Neuigkeiten aus der Gruppe. */
sealed interface PartyNews {
    data class Joined(val group: PartyGroup) : PartyNews
    data object Left : PartyNews
    data class Gone(val reason: String, val endsParty: Boolean = true) : PartyNews
    data class UserJoined(val name: String) : PartyNews
    data class UserLeft(val name: String) : PartyNews
    data class StateChanged(val state: String, val reason: String) : PartyNews
    data class QueueChanged(val queue: PartyQueue) : PartyNews

    companion object {
        fun read(message: JsonElement?): PartyNews? {
            val data = message["Data"]
            val name = (data as? JsonPrimitive)?.contentOrNull ?: "Jemand"
            return when (message.text("Type")) {
                "GroupJoined" -> Joined(
                    PartyGroup(
                        plainId(data.text("GroupId") ?: message.text("GroupId")), data.text("GroupName"), data.text("State"),
                        (data["Participants"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull },
                    ),
                )
                "GroupLeft", "NotInGroup" -> Left
                "GroupDoesNotExist" -> Gone("Diese Watch Party gibt es nicht mehr.")
                "LibraryAccessDenied" -> Gone("Dein Benutzer darf diesen Titel auf dem Server nicht sehen.", endsParty = false)
                "CreateGroupDenied", "JoinGroupDenied" -> Gone("Dein Benutzer darf auf diesem Server keine Watch Party machen. Der Verwalter kann es freischalten.")
                "UserJoined" -> UserJoined(name)
                "UserLeft" -> UserLeft(name)
                "StateUpdate" -> StateChanged(data.text("State").orEmpty(), data.text("Reason").orEmpty())
                "PlayQueue" -> QueueChanged(
                    PartyQueue(
                        data.text("Reason").orEmpty(), exactTime(data.text("LastUpdate")),
                        (data["Playlist"] as? JsonArray).orEmpty().map { PartyQueue.Entry(plainId(it.text("ItemId")), plainId(it.text("PlaylistItemId"))) },
                        data.value("PlayingItemIndex")?.intOrNull ?: -1, Ticks.seconds(data.value("StartPositionTicks")?.longOrNull ?: 0), data.value("IsPlaying")?.booleanOrNull == true,
                    ),
                )
                else -> null
            }
        }
    }
}

/**
 * Gleicht die eigene Uhr mit der des Servers ab, so wie es Uhren im Internet tun. Von den letzten Messungen gilt die mit dem kürzesten Weg, denn die ist am genauesten.
 */
class PartyClock {
    private data class Measure(val offset: Duration, val way: Duration)

    private val measured = ArrayDeque<Measure>()

    /** @param sent Eigene Uhr beim Fragen, [received]: beim Eintreffen der Antwort. */
    fun add(sent: Instant, serverReceived: Instant, serverSent: Instant, received: Instant) {
        val offset = Duration.between(sent, serverReceived).plus(Duration.between(received, serverSent)).dividedBy(2)
        measured.addLast(Measure(offset, Duration.between(sent, received).minus(Duration.between(serverReceived, serverSent))))
        while (measured.size > 8) measured.removeFirst()
    }

    val isSet: Boolean get() = measured.isNotEmpty()

    /** So weit geht die Uhr des Servers vor. */
    val offset: Duration get() = measured.minByOrNull { it.way }?.offset ?: Duration.ZERO

    /** Einfacher Weg zum Server. */
    val ping: Duration get() = measured.minOfOrNull { it.way }?.dividedBy(2) ?: Duration.ZERO

    fun toServer(local: Instant): Instant = local.plus(offset)
    fun toLocal(server: Instant): Instant = server.minus(offset)
}

/** Was zu tun ist, damit alle dieselbe Stelle sehen. */
sealed interface PartyStep {
    data object Stay : PartyStep

    /** Unmerklich schneller oder langsamer laufen, bis es wieder passt. */
    data class Pace(val speed: Double) : PartyStep
    data class Jump(val seconds: Double) : PartyStep

    companion object {
        /** Kleinste Abweichung, die beim gemeinsamen Schauen auffällt. */
        private const val CLOSE = 0.12
        private const val FAR = 2.5

        /**
         * @param position Wo der eigene Player steht, [wanted]: wo er stehen müsste.
         * @param isPaced Er läuft gerade schon schneller oder langsamer. Dann darf er es ganz ausgleichen.
         */
        fun next(position: Double, wanted: Double, isPaced: Boolean): PartyStep {
            val late = wanted - position
            return when {
                abs(late) >= FAR -> Jump(wanted)
                abs(late) < (if (isPaced) CLOSE / 3 else CLOSE) -> Stay
                // In etwa fünf Sekunden ausgeglichen, nie mehr als acht Prozent. Das hört niemand.
                else -> Pace(1 + (late / 5).coerceIn(-0.08, 0.08))
            }
        }
    }
}

// Gemeinsam schauen. Der Server sorgt dafür, dass alle zugleich starten, anhalten und springen.

suspend fun JellyfinClient.parties(): List<PartyGroup> = send<List<PartyGroup>>("GET", "/SyncPlay/List").map { it.copy(groupId = plainId(it.groupId)) }

/** Eröffnet eine Party. Ob es geklappt hat, meldet der Server über die Leitung des [ServerSocket], ältere sagen es nur dort. */
suspend fun JellyfinClient.startParty(code: String) = party("New") { put("GroupName", PartyCode.groupName(code)) }
suspend fun JellyfinClient.joinParty(groupId: String) = party("Join") { put("GroupId", groupId) }
suspend fun JellyfinClient.leaveParty() = sendWithoutResult("POST", "/SyncPlay/Leave")

/** Alle schauen ab jetzt diese Titel, beginnend mit dem ersten. */
suspend fun JellyfinClient.setPartyQueue(itemIds: List<String>, startSeconds: Double) = party("SetNewQueue") {
    putJsonArray("PlayingQueue") { itemIds.forEach { add(it) } }
    put("PlayingItemPosition", 0)
    put("StartPositionTicks", Ticks.from(startSeconds))
}

suspend fun JellyfinClient.partyNext(playlistItemId: String) = party("NextItem") { put("PlaylistItemId", playlistItemId) }

/** Die Gruppe wartet nicht mehr auf dieses Gerät. */
suspend fun JellyfinClient.partyIgnoresMe(isIgnored: Boolean) = party("SetIgnoreWait") { put("IgnoreWait", isIgnored) }
suspend fun JellyfinClient.partyPause() = sendWithoutResult("POST", "/SyncPlay/Pause")
suspend fun JellyfinClient.partyUnpause() = sendWithoutResult("POST", "/SyncPlay/Unpause")
suspend fun JellyfinClient.partySeek(seconds: Double) = party("Seek") { put("PositionTicks", Ticks.from(seconds)) }

/** „Bei mir hängt es" oder „Ich bin so weit". Der Server hält die anderen so lange an. */
suspend fun JellyfinClient.reportParty(isReady: Boolean, serverTime: Instant, seconds: Double, isPlaying: Boolean, playlistItemId: String) = party(if (isReady) "Ready" else "Buffering") {
    put("When", serverTime.toString())
    put("PositionTicks", Ticks.from(seconds))
    put("IsPlaying", isPlaying)
    put("PlaylistItemId", playlistItemId)
}

@Serializable
private data class ServerTime(val requestReceptionTime: String? = null, val responseTransmissionTime: String? = null)

/** Misst einmal die Uhr des Servers und sagt ihm, wie lange der Weg dauert. */
suspend fun JellyfinClient.measure(clock: PartyClock) {
    val sent = Instant.now()
    val time = send<ServerTime>("GET", "/GetUtcTime")
    val received = Instant.now()
    clock.add(sent, exactTime(time.requestReceptionTime) ?: return, exactTime(time.responseTransmissionTime) ?: return, received)
    party("Ping") { put("Ping", clock.ping.toMillis()) }
}

private suspend fun JellyfinClient.party(path: String, body: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit) = sendWithoutResult("POST", "/SyncPlay/$path", body = buildJsonObject(body).toString())
