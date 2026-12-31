package app.pluuu.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Kopf der Antwort auf [PluuuOrder.Report]. */
const val PLUUU_ANSWER = "pluuu-antwort"

/** Ab dieser Fassung erzählt ein Pluuu Player der Fernbedienung selbst, was bei ihm läuft. */
const val REPORTS_SINCE = "0.15.2"
const val UPSCALES_SINCE = "0.20.0"

/** Eine Tonspur oder ein Untertitel. Was [id] bedeutet, weiß nur das Gerät, das sie gemeldet hat. */
@Serializable
data class RemoteChoice(val id: String, val name: String, val isOn: Boolean = false)

/**
 * Was ein anderer Pluuu Player gerade abspielt, von ihm selbst gemeldet. Der Server weiß vieles davon nicht, vor allem bei Online-Quellen.
 * Dieselben Namen stehen in C# und Swift.
 */
@Serializable
data class RemoteReport(
    /** Kennung des Geräts und des Titels. Passt eine nicht mehr, gilt die Meldung nicht. */
    val device: String, val item: String,
    /** Kurz: ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"]. */
    val labels: List<String> = emptyList(),
    val picture: String? = null, val sound: String? = null, val file: String? = null, val way: String? = null,
    val audio: List<RemoteChoice> = emptyList(), val subtitles: List<RemoteChoice> = emptyList(), val chapters: List<Part> = emptyList(),
    /** Name einer [StreamQuality] und eines [AudioLayout]. */
    val quality: String? = null, val layout: String? = null,
    /** Arten der Hochskalierung, die dieses Gerät kann, und was sie gerade bewirkt. Leer: Es kann keine. Seit [UPSCALES_SINCE]. */
    val upscaling: List<RemoteChoice> = emptyList(), val upscalingStatus: String? = null,
) {
    @Serializable
    data class Part(val start: Double, val title: String)

    val text: String get() = json.encodeToString(this)

    companion object {
        private val json = Json { ignoreUnknownKeys = true }

        fun read(text: String): RemoteReport? = try {
            json.decodeFromString<RemoteReport>(text)
        } catch (_: SerializationException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}

/** Befehle, die nur ein Pluuu Player versteht. Sie reisen im Text einer Nachricht, eigene lässt der Server nicht durch. */
sealed interface PluuuOrder {
    val text: String

    data class Layout(val layout: AudioLayout) : PluuuOrder { override val text get() = "ton=${layout.name}" }
    data class Quality(val quality: StreamQuality) : PluuuOrder { override val text get() = "qualitaet=${quality.name}" }
    data class Audio(val id: String) : PluuuOrder { override val text get() = "tonspur=$id" }
    data class Subtitles(val id: String) : PluuuOrder { override val text get() = "untertitel=$id" }

    /** Kennung aus [RemoteReport.upscaling]. Jede Plattform hat eigene Arten. */
    data class Upscaling(val id: String) : PluuuOrder { override val text get() = "hochskalieren=$id" }

    /** Was läuft bei dir? Die Antwort geht an das Gerät mit dieser Kennung. */
    data class Report(val device: String) : PluuuOrder { override val text get() = "frage=$device" }

    companion object {
        fun read(text: String): PluuuOrder? {
            val value = text.substringAfter('=', "").ifEmpty { return null }
            return when (text.substringBefore('=')) {
                "ton" -> AudioLayout.entries.firstOrNull { it.name == value }?.let(::Layout)
                "qualitaet" -> StreamQuality.entries.firstOrNull { it.name == value }?.let(::Quality)
                "tonspur" -> Audio(value)
                "untertitel" -> Subtitles(value)
                "hochskalieren" -> Upscaling(value)
                "frage" -> Report(value)
                else -> null
            }
        }
    }
}

suspend fun JellyfinClient.order(device: RemoteDevice, order: PluuuOrder) = command(device, "DisplayMessage", "Header" to PLUUU_ORDER, "Text" to order.text, "TimeoutMs" to "1000")
suspend fun JellyfinClient.answer(device: RemoteDevice, report: RemoteReport) = command(device, "DisplayMessage", "Header" to PLUUU_ANSWER, "Text" to report.text, "TimeoutMs" to "1000")

/** „0.9.10“ ist neuer als „0.9.9“. */
internal fun isAtLeast(version: String?, wanted: String): Boolean {
    fun parts(text: String) = text.split('.').map { part -> part.takeWhile { it.isDigit() }.toIntOrNull() ?: 0 }
    val (own, needed) = parts(version ?: return false) to parts(wanted)
    for (index in 0 until maxOf(own.size, needed.size)) {
        val difference = (own.getOrNull(index) ?: 0) - (needed.getOrNull(index) ?: 0)
        if (difference != 0) return difference > 0
    }
    return true
}

/**
 * Alles, was die Fernbedienung über den laufenden Titel zeigt. Am besten weiß es das Gerät selbst ([report]), sonst hilft, was der Server kennt.
 * Fehlt etwas, sagt ein Hinweis, warum. So verschwindet nichts einfach.
 * @param details Der Titel mit allen Angaben, sobald er geladen ist.
 */
class RemoteState(private val device: RemoteDevice, private val details: JellyfinItem?, report: RemoteReport?, private val language: (String?) -> String?) {
    private val item = device.nowPlayingItem
    val report = report?.takeIf { it.device == device.deviceId && it.item == item?.id }
    private val state = device.playState

    /** Die Quelle, die dort läuft. Kennt der Titel ihre Spuren nicht, stehen sie manchmal in der Sitzung. */
    val source: JellyfinMediaSource? = run {
        val all = details?.mediaSources.orEmpty()
        val found = all.firstOrNull { it.id == state?.mediaSourceId } ?: all.firstOrNull()
        val streams = item?.mediaStreams?.takeIf { it.isNotEmpty() }
        if (found?.mediaStreams.isNullOrEmpty() && streams != null) (found ?: JellyfinMediaSource(id = state?.mediaSourceId)).copy(mediaStreams = streams) else found
    }

    private val transcoding: String? = device.transcodingInfo?.takeIf { state?.playMethod == "Transcode" }?.let { change ->
        val parts = listOfNotNull(change.videoCodec?.takeIf { change.isVideoDirect != true }?.uppercase(), change.audioCodec?.takeIf { change.isAudioDirect != true }?.uppercase())
        "Umgewandelt" + if (parts.isEmpty()) "" else ": ${parts.joinToString(", ")}"
    }

    val labels: List<String> = this.report?.labels?.takeIf { it.isNotEmpty() } ?: (source?.let { MediaBadges.line(it, state?.audioStreamIndex) }.orEmpty() + listOfNotNull(transcoding))

    val picture: String? = this.report?.picture ?: source?.let { source ->
        val info = VersionInfo(source)
        (listOfNotNull(info.resolution) + info.dynamicRange.take(1) + listOfNotNull(source.videoStream?.codec?.uppercase())).joinToString(" · ").ifEmpty { null }
    }
    val file: String? = this.report?.file ?: source?.let { source ->
        listOfNotNull(VersionInfo(source).release, source.container?.substringBefore(',')?.uppercase(), MediaBadges.megabits(source.totalBitrate)).joinToString(" · ").ifEmpty { null }
    }
    val way: String? = this.report?.way ?: when (state?.playMethod) {
        "Transcode" -> transcoding?.replace("Umgewandelt", "Vom Server umgewandelt")
        null -> null
        else -> "Original"
    }

    private val activeAudio = source?.let { source -> source.audioStreams.firstOrNull { it.index == state?.audioStreamIndex } ?: source.audioStreams.firstOrNull { it.isDefault == true } ?: source.audioStreams.firstOrNull() }

    val audio: List<RemoteChoice> = this.report?.audio ?: source?.audioStreams.orEmpty().map { RemoteChoice("${it.index}", audioName(it), it === activeAudio) }
    val subtitles: List<RemoteChoice> = this.report?.subtitles ?: source?.subtitleStreams.orEmpty().takeIf { it.isNotEmpty() }?.let { streams ->
        val active = state?.subtitleStreamIndex ?: -1
        listOf(RemoteChoice("-1", "Aus", active < 0)) + streams.map { RemoteChoice("${it.index}", it.displayTitle ?: language(it.language) ?: "Untertitel", it.index == active) }
    }.orEmpty()
    val sound: String? = this.report?.sound ?: audio.firstOrNull { it.isOn }?.name

    val quality: StreamQuality? = StreamQuality.entries.firstOrNull { it.name == this.report?.quality }
    val layout: AudioLayout? = AudioLayout.entries.firstOrNull { it.name == this.report?.layout }

    /** Warum sich etwas nicht umstellen lässt. null: Es geht. */
    val audioNote: String? = if (audio.isEmpty()) "Zu diesem Titel sind keine Tonspuren bekannt." else if (this.report == null && !device.can("SetAudioStreamIndex")) "Dieses Gerät lässt sich nicht umstellen." else null
    val subtitleNote: String? = if (subtitles.isEmpty()) "Dieser Titel hat keine Untertitel." else if (this.report == null && !device.can("SetSubtitleStreamIndex")) "Dieses Gerät lässt sich nicht umstellen." else null
    val layoutNote: String? = needs("0.15.0")
    val qualityNote: String? = needs(REPORTS_SINCE)
    val upscaling: List<RemoteChoice> = this.report?.upscaling.orEmpty()
    val upscalingNote: String? = needs(UPSCALES_SINCE) ?: if (this.report == null) "Das Gerät hat noch nicht geantwortet." else if (upscaling.isEmpty()) "Dieses Gerät kann nicht hochskalieren." else null

    private fun needs(version: String): String? = when {
        !device.isPluuu -> "Geht nur, wenn dort Pluuu Player läuft."
        isAtLeast(device.applicationVersion, version) -> null
        else -> "Braucht dort Pluuu Player $version, es läuft ${device.applicationVersion ?: "eine ältere Fassung"}."
    }

    /** Kapitel vom Server mit ihren Bildern, sonst die vom Gerät, sonst feste Schritte zum Springen. */
    fun chapters(known: List<Chapter>, duration: Double): List<Chapter> =
        known.ifEmpty { report?.chapters.orEmpty().map { Chapter(it.start, it.title) } }.ifEmpty { Chapters.sections(duration) }

    private fun audioName(stream: JellyfinStream) = listOfNotNull(
        language(stream.language) ?: stream.title ?: "Tonspur",
        MediaBadges.audioName(stream.codec.orEmpty(), stream.profile, stream.audioSpatialFormat == "DolbyAtmos" || stream.profile.orEmpty().contains("Atmos"), stream.audioSpatialFormat == "DTSX").ifEmpty { null },
        MediaBadges.channelLayout(stream.channels ?: 0), if (LosslessAudio.isLossless(stream.codec.orEmpty(), stream.profile)) "Lossless" else null,
    ).joinToString(" · ")
}
