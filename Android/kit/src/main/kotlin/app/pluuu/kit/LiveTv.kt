package app.pluuu.kit

import java.text.Normalizer
import java.time.Duration
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Ein Feld in der Programmübersicht. Anfang und Breite sind Anteile des gezeigten Zeitraums, von 0 bis 1. Ohne [program] gibt es keine Angaben. */
data class GuideCell(val program: LiveProgram?, val start: Double, val width: Double)

/** Rechnet aus Sendungen die Felder der Programmübersicht aus. */
object Guide {
    /** Felder eines Senders, lückenlos vom Anfang bis zum Ende des Zeitraums. */
    fun cells(programs: List<LiveProgram>, from: Instant, span: Duration): List<GuideCell> = buildList {
        fun at(time: Instant) = ((time.toEpochMilli() - from.toEpochMilli()).toDouble() / span.toMillis()).coerceIn(0.0, 1.0)
        var end = 0.0
        for (program in sorted(programs)) {
            // Manche Programmlisten überschneiden sich. Dann gilt die frühere Sendung bis zu ihrem Ende.
            var start = maxOf(at(program.start!!), end)
            val stop = at(program.end!!)
            if (stop - start < 0.002) continue
            // Eine Lücke von wenigen Sekunden ist keine.
            if (start - end > 0.01) add(GuideCell(null, end, start - end)) else start = end
            add(GuideCell(program, start, stop - start))
            end = stop
        }
        if (1 - end > 0.01) add(GuideCell(null, end, 1 - end))
    }

    /** Was zu einem Zeitpunkt läuft. */
    fun current(programs: List<LiveProgram>, now: Instant): LiveProgram? = sorted(programs).firstOrNull { it.start!! <= now && it.end!! > now }

    /** Was danach kommt, das Nächste zuerst. */
    fun upcoming(programs: List<LiveProgram>, now: Instant, count: Int): List<LiveProgram> = sorted(programs).filter { it.start!! > now }.take(count)

    /** Alte und neue Sendungen zusammen. Nennt der Server eine Sendung noch einmal, gilt die neue Angabe. */
    fun merged(known: List<LiveProgram>, fresh: List<LiveProgram>): List<LiveProgram> = sorted((known + fresh).associateBy { it.id }.values)

    private fun sorted(programs: Collection<LiveProgram>): List<LiveProgram> = programs.mapNotNull { program ->
        val (start, end) = (program.start ?: return@mapNotNull null) to (program.end ?: return@mapNotNull null)
        if (end > start) start to program else null
    }.sortedBy { it.first }.map { it.second }

    /** Volle oder halbe Stunde davor. Dort beginnt die Übersicht. */
    fun halfHour(time: Instant): Instant = Instant.ofEpochSecond(Math.floorDiv(time.epochSecond, 1800L) * 1800)

    /** 20:15 Uhr heute. Spät in der Nacht, wenn der Hauptfilm vorbei ist, der von morgen. */
    fun evening(now: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant {
        val today = now.atZone(zone).toLocalDate().atTime(LocalTime.of(20, 15)).atZone(zone)
        return if (Duration.between(today.toInstant(), now) > Duration.ofHours(2)) today.plusDays(1).toInstant() else today.toInstant()
    }

    /** Sender, deren Name, Nummer oder laufende Sendung zur Suche passt. */
    fun matches(channel: JellyfinItem, current: LiveProgram?, term: String): Boolean {
        val wanted = plain(term.trim())
        return wanted.isEmpty() || wanted in plain(channel.title) || channel.channelNumber == wanted || current != null && wanted in plain(current.title)
    }

    private val accents = Regex("\\p{Mn}+")
    private fun plain(text: String) = Normalizer.normalize(text, Normalizer.Form.NFD).replace(accents, "").lowercase()
}

/** So viele Sender holt eine Anfrage. */
const val CHANNEL_PAGE = 200

@kotlinx.serialization.Serializable
internal data class ProgramPage(val items: List<LiveProgram> = emptyList())

/**
 * Sender seitenweise und ohne laufende Sendung. Die sucht der Server für jeden Sender einzeln heraus, und bei tausenden Sendern dauert das
 * länger, als irgendjemand wartet. Das Programm kommt deshalb getrennt, nur für die Sender, die zu sehen sind.
 */
suspend fun JellyfinClient.channels(startIndex: Int, limit: Int = CHANNEL_PAGE): ItemsPage = send(
    "GET", "/LiveTv/Channels",
    userQuery + listOf("addCurrentProgram" to "false", "enableImageTypes" to "Primary", "imageTypeLimit" to "1", "startIndex" to "$startIndex", "limit" to "$limit"), timeout = 60,
)

/** So viele Sendungen holt eine Anfrage. Zwei Wochen mit lauter halben Stunden sind 672. */
const val PROGRAM_PAGE = 600

/** Was auf einem Sender läuft und danach kommt, mit Beschreibung. Ohne [limit] alles, was der Server kennt, notfalls in mehreren Teilen. */
suspend fun JellyfinClient.programs(channelId: String, from: Instant = Instant.now(), limit: Int? = null): List<LiveProgram> {
    val all = LinkedHashMap<String, LiveProgram>()
    while (all.size < 10 * PROGRAM_PAGE) {
        val before = all.size
        val page = send<ProgramPage>(
            "GET", "/LiveTv/Programs",
            userQuery + listOf(
                "channelIds" to channelId, "minEndDate" to moment(from), "sortBy" to "StartDate", "enableTotalRecordCount" to "false", "fields" to "Overview", "limit" to "${limit ?: PROGRAM_PAGE}",
                "startIndex" to before.takeIf { it > 0 }?.toString(),
            ),
        ).items
        page.forEach { all.putIfAbsent(it.id, it) }
        // Mancher Server kennt keine Seiten und schickt immer dasselbe.
        if (limit != null || page.size < PROGRAM_PAGE || all.size == before) break
    }
    return all.values.toList()
}

/** Programm mehrerer Sender in einem Zeitraum. Höchstens vierzig Sender je Anfrage, denn die Kennungen stehen in der Adresse. */
suspend fun JellyfinClient.programs(channelIds: List<String>, from: Instant, to: Instant): List<LiveProgram> = send<ProgramPage>(
    "GET", "/LiveTv/Programs",
    userQuery + listOf(
        "channelIds" to channelIds.joinToString(","), "minEndDate" to moment(from), "maxStartDate" to moment(to), "sortBy" to "StartDate", "enableTotalRecordCount" to "false",
        "enableImageTypes" to "Primary", "enableImageTypes" to "Thumb", "imageTypeLimit" to "1", "enableUserData" to "false",
    ),
    timeout = 60,
).items

/** Gibt einen geöffneten Sender wieder frei. Ohne das bleibt er auf dem Server belegt, und viele Anbieter erlauben nur einen zur selben Zeit. */
suspend fun JellyfinClient.closeLiveStream(id: String) = sendWithoutResult("POST", "/LiveStreams/Close", listOf("liveStreamId" to id))

private fun moment(time: Instant) = time.truncatedTo(ChronoUnit.SECONDS).toString()
