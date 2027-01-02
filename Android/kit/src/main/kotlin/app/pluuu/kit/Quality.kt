package app.pluuu.kit

import java.util.Locale
import kotlinx.serialization.Serializable

/** Wie groß der Film beim Schauen sein darf. Alles außer dem Original rechnet der Server vorher kleiner. */
@Serializable
enum class StreamQuality(val bitrate: Int, val height: Int) {
    Original(DeviceProfile.MAX_BITRATE, Int.MAX_VALUE), UhdHigh(40_000_000, 2160), Uhd(25_000_000, 2160), FullHdHigh(20_000_000, 1080), FullHd(10_000_000, 1080), Hd(5_000_000, 720), Sd(2_000_000, 480), Mini(1_000_000, 360);

    val title: String get() = if (this == Original) "Original (Direct Play)" else "${if (height == 2160) "4K" else "${height}p"} · ${bitrate / 1_000_000} Mbit/s"

    /** Was eine Stunde höchstens verbraucht, in Gigabyte. */
    val gigabytesPerHour: Double? get() = if (this == Original) null else bitrate * 3600.0 / 8 / 1_000_000_000

    /** Name samt Verbrauch, für die Auswahl. */
    val description: String get() = gigabytesPerHour?.let { "$title · höchstens ${"%.2f".format(Locale.GERMANY, it).trimEnd('0').trimEnd(',')} GB pro Stunde" } ?: title

    /** So groß kommt das Bild an, wenn der Server es auf diese Stufe verkleinert. null, wenn er die Größe der Datei nicht kennt. */
    fun size(source: JellyfinMediaSource?): Pair<Int, Int>? {
        val (wide, high) = (source?.videoStream?.width ?: 0) to (source?.videoStream?.height ?: 0)
        return if (wide <= 0 || high <= 0) null else if (high <= height.toLong() + 8) wide to high else (wide.toLong() * height / high / 2 * 2).toInt() to height
    }

    /** Ob die Datei schon klein genug ist. Weiß der Server es nicht, gilt sie als zu groß. */
    fun fits(source: JellyfinMediaSource): Boolean {
        if (this == Original) return true
        val (size, ticks) = (source.size ?: 0) to (source.runTimeTicks ?: 0)
        val real = source.bitrate?.toDouble() ?: if (size > 0 && ticks > 0) size * 8 / Ticks.seconds(ticks) else return false
        // 1088 statt 1080 Zeilen kommen bei älteren Aufnahmen vor.
        return real <= bitrate && (source.videoStream?.height ?: 0) <= height + 8
    }
}

/**
 * Wie die App einen Titel haben möchte.
 * @param serverConvertsDts Der Server soll DTS in Dolby Digital umrechnen, weil das Gerät es nicht selbst kann.
 * @param forcesTranscode Letzter Ausweg, wenn sich nichts anderes öffnen ließ: das Format, das jedes Gerät versteht.
 */
data class StreamOptions(val quality: StreamQuality = StreamQuality.Original, val serverConvertsDts: Boolean = false, val forcesTranscode: Boolean = false)
