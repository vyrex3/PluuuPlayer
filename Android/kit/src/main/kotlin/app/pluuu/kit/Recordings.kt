package app.pluuu.kit

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Eine geplante oder laufende Aufnahme auf dem Server. */
@Serializable
data class RecordingTimer(
    val id: String = "", val name: String? = null, val channelId: String? = null, val channelName: String? = null, val programId: String? = null, val seriesTimerId: String? = null,
    val startDate: String? = null, val endDate: String? = null, val status: String? = null,
) {
    val start: Instant? get() = serverTime(startDate)
    val end: Instant? get() = serverTime(endDate)
    val isRunning: Boolean get() = status == "InProgress"

    /** Läuft oder kommt noch. Abgebrochene und fertige bleiben beim Server eine Weile in der Liste. */
    val isOpen: Boolean get() = status == null || status in setOf("New", "InProgress", "ConflictedOk", "ConflictedNotOk")
}

/**
 * Was der Verwalter des Servers diesem Benutzer erlaubt.
 * @param records Aufnahmen planen und löschen.
 * @param parties Bei einer Watch Party mitmachen, [startsParties]: selbst eine eröffnen.
 */
data class Permissions(val records: Boolean, val parties: Boolean, val startsParties: Boolean)

@Serializable
private data class TimerPage(val items: List<RecordingTimer> = emptyList())

@Serializable
private data class GuideRange(val startDate: String? = null, val endDate: String? = null)

@Serializable
private data class Me(val policy: Policy? = null) {
    @Serializable
    data class Policy(val enableLiveTvManagement: Boolean? = null, val syncPlayAccess: String? = null)
}

suspend fun JellyfinClient.permissions(): Permissions {
    val policy = send<Me>("GET", "/Users/Me").policy
    val party = policy?.syncPlayAccess ?: "CreateAndJoinGroups"
    return Permissions(policy?.enableLiveTvManagement ?: true, party != "None", party == "CreateAndJoinGroups")
}

/** Bis wann der Server das Programm kennt. null, wenn er es nicht sagt. */
suspend fun JellyfinClient.guideEnd(): Instant? = serverTime(send<GuideRange>("GET", "/LiveTv/GuideInfo").endDate)

/** Laufende und geplante Aufnahmen, die nächste zuerst. */
suspend fun JellyfinClient.timers(): List<RecordingTimer> = send<TimerPage>("GET", "/LiveTv/Timers").items.filter { it.isOpen }.sortedBy { it.start }

/** Fertige Aufnahmen, die neueste zuerst. */
suspend fun JellyfinClient.recordings(limit: Int = 200): List<JellyfinItem> = send<ItemsPage>(
    "GET", "/LiveTv/Recordings",
    userQuery + listOf(
        "imageTypeLimit" to "1", "enableImageTypes" to "Primary", "enableImageTypes" to "Thumb", "enableImageTypes" to "Backdrop", "isInProgress" to "false", "fields" to "Overview",
        "enableTotalRecordCount" to "false", "limit" to "$limit",
    ),
).items

/** Nimmt eine Sendung auf, mit dem Vorlauf und Nachlauf, den der Server vorgibt. [wholeSeries]: auch alle weiteren Folgen. */
suspend fun JellyfinClient.record(program: LiveProgram, wholeSeries: Boolean = false) {
    val timer = perform("GET", "/LiveTv/Timers/Defaults", listOf("programId" to program.id), null, 30)
    sendWithoutResult("POST", if (wholeSeries) "/LiveTv/SeriesTimers" else "/LiveTv/Timers", body = timer)
}

/** Nimmt einen Sender für eine bestimmte Zeit auf. Für Sender, zu denen es kein Programm gibt. */
suspend fun JellyfinClient.record(channel: JellyfinItem, from: Instant, to: Instant) {
    val timer = send<JsonObject>("GET", "/LiveTv/Timers/Defaults")
    val time = DateTimeFormatter.ofPattern("dd.MM. HH.mm", Locale.GERMANY).withZone(ZoneId.systemDefault()).format(from)
    val own = mapOf("ChannelId" to channel.id, "ChannelName" to channel.title, "Name" to "${channel.title} $time", "StartDate" to from.toString(), "EndDate" to to.toString())
    val body = JsonObject(timer + own.mapValues { JsonPrimitive(it.value) } + mapOf("PrePaddingSeconds" to JsonPrimitive(0), "PostPaddingSeconds" to JsonPrimitive(0)))
    sendWithoutResult("POST", "/LiveTv/Timers", body = body.toString())
}

/** Beendet eine laufende Aufnahme oder streicht eine geplante. Was schon aufgenommen ist, bleibt. */
suspend fun JellyfinClient.cancel(timer: RecordingTimer) = sendWithoutResult("DELETE", "/LiveTv/Timers/${encoded(timer.id)}")
suspend fun JellyfinClient.cancelSeries(seriesTimerId: String) = sendWithoutResult("DELETE", "/LiveTv/SeriesTimers/${encoded(seriesTimerId)}")

/** Löscht eine fertige Aufnahme samt Datei auf dem Server. */
suspend fun JellyfinClient.deleteRecording(itemId: String) = sendWithoutResult("DELETE", "/LiveTv/Recordings/$itemId")

/** Bild einer Sendung aus der Programmliste, falls der Anbieter eins mitschickt. */
fun JellyfinClient.imageUrl(program: LiveProgram, width: Int): String? = listOf("Primary", "Thumb").firstNotNullOfOrNull { type ->
    program.imageTags?.get(type)?.let { url("/Items/${program.id}/Images/$type", listOf("tag" to it, "maxWidth" to "$width", "quality" to "80")) }
}
