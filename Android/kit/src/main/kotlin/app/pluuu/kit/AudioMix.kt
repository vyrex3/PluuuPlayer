package app.pluuu.kit

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.pow
import kotlinx.serialization.Serializable

/** Auf welche Lautsprecher der Ton kommt. */
@Serializable
enum class AudioLayout(val title: String, val channels: Int?) {
    Automatic("Automatisch", null), Stereo("Stereo 2.0", 2), Surround51("5.1", 6), Surround71("7.1", 8), Atmos("Dolby Atmos", null)
}

/**
 * Was der Player am Ton ändert. Dafür muss er ihn selbst umwandeln, Dolby und DTS gehen dann nicht mehr unverändert hinaus.
 * @param upmixes Verteilt Stereo auf alle Lautsprecher.
 * @param dialogDecibels Macht Stimmen lauter.
 * @param isNight Laute Stellen leiser, leise Stellen lauter.
 */
@Serializable
data class AudioShape(val layout: AudioLayout = AudioLayout.Automatic, val upmixes: Boolean = false, val dialogDecibels: Int = 0, val isNight: Boolean = false) {
    /** Kanäle, die nach dem Umrechnen übrig sind. Mehr als [available] nimmt der Ausgang nicht an. */
    fun channels(source: Int, available: Int): Int {
        val most = minOf(layout.channels ?: 8, available.coerceAtLeast(2))
        if (source > 2) return minOf(source, most).let { if (it in 3..5) 2 else if (it == 7) 6 else it }
        return if (upmixes && source == 2 && most >= 6) if (most >= 8) 8 else 6 else source
    }

    /** Ob dafür der Ton umgewandelt werden muss. */
    val changesSound: Boolean get() = dialogDecibels != 0 || isNight
}

/**
 * Rechnet Ton von einer Anordnung der Lautsprecher in eine andere um, mit 16 Bit je Wert. Dieselbe Rechnung machen auf Windows mpv und am Apple TV die Engine.
 * Reihenfolge der Kanäle: links, rechts, Mitte, Bass, hinten links, hinten rechts, seitlich links, seitlich rechts.
 */
class ChannelMixer(val inputs: Int, val outputs: Int, sampleRate: Int, private val shape: AudioShape) {
    private val matrix = matrix(inputs, outputs)
    private val isUpmix = inputs == 2 && outputs > 2
    private val dialog = 10.0.pow(shape.dialogDecibels / 20.0).toFloat()

    // Der Raumklang kommt beim Verteilen etwas später an. So bleiben Stimmen vorn.
    private val delay = FloatArray(if (isUpmix) sampleRate * 14 / 1000 else 1)
    private var place = 0
    private val bassPart = (1 - exp(-2 * Math.PI * 120 / sampleRate)).toFloat()
    private var bass = 0f

    private val attack = (1 - exp(-1000.0 / (5 * sampleRate))).toFloat()
    private val release = (1 - exp(-1000.0 / (250 * sampleRate))).toFloat()
    private val recovery = (1 - exp(-1000.0 / (120 * sampleRate))).toFloat()
    private var loudness = 0f
    private var limit = 1f

    /** Ob überhaupt etwas zu tun ist. */
    val isNeeded: Boolean get() = inputs != outputs || shape.changesSound

    private val source = FloatArray(inputs)
    private val result = FloatArray(outputs)

    /** Ein Moment auf allen Kanälen. [read] nennt den Wert eines Kanals, [write] nimmt das Ergebnis an. */
    fun frame(read: (Int) -> Short, write: (Int, Short) -> Unit) {
        for (channel in 0 until inputs) source[channel] = read(channel) / 32768f
        if (dialog != 1f) if (inputs >= 3) source[2] *= dialog else if (inputs == 2) {
            // Ohne Mitte stecken Stimmen in dem, was links und rechts gleich ist.
            val middle = (source[0] + source[1]) * 0.5f * (dialog - 1)
            source[0] += middle
            source[1] += middle
        }
        if (isUpmix) spread() else for (channel in 0 until outputs) {
            var sum = 0f
            for (input in 0 until inputs) sum += matrix[channel][input] * source[input]
            result[channel] = sum
        }
        var gain = 1f
        if (shape.isNight) {
            val peak = result.maxOf { abs(it) }
            loudness += (peak - loudness) * if (peak > loudness) attack else release
            val level = 20 * log10(max(loudness, 1e-5f))
            // Alles über -30 dB wird viermal schwächer, danach kommt das Ganze 10 dB lauter.
            gain = 10.0.pow(((if (level > -30) (-30 - level) * 0.75 else 0.0) + 10) / 20).toFloat()
        }
        // Nichts darf übersteuern. Der Begrenzer greift sofort und lässt langsam wieder los.
        val peak = result.maxOf { abs(it) } * gain
        val wanted = if (peak > 0.97f) 0.97f / peak else 1f
        limit = if (wanted < limit) wanted else limit + (minOf(wanted, 1f) - limit) * recovery
        for (channel in 0 until outputs) write(channel, (result[channel] * gain * limit * 32767).toInt().coerceIn(-32768, 32767).toShort())
    }

    private fun spread() {
        val (left, right) = source[0] to source[1]
        val (middle, side) = (left + right) * 0.5f to (left - right) * 0.6f
        val late = delay[place]
        delay[place] = side
        place = (place + 1) % delay.size
        bass += (middle - bass) * bassPart
        result[0] = left - middle * 0.3f
        result[1] = right - middle * 0.3f
        result[2] = middle * 0.75f
        result[3] = bass * 0.7f
        for (channel in 4 until outputs) result[channel] = if (channel % 2 == 0) late else -late
    }

    companion object {
        private const val HALF = 0.707f

        /** Wie viel von jedem Eingang auf jeden Ausgang kommt. */
        fun matrix(inputs: Int, outputs: Int): Array<FloatArray> {
            val matrix = Array(outputs) { FloatArray(inputs) }
            for (channel in 0 until minOf(inputs, outputs)) matrix[channel][channel] = 1f
            if (outputs == 2 && inputs > 2) {
                // 3: Mitte, 4: hinten zwei ohne Mitte, 5: alles ohne Bass
                val centre = if (inputs == 4) null else 2
                val behind = when (inputs) {
                    3 -> emptyList()
                    4 -> listOf(2, 3)
                    5 -> listOf(3, 4)
                    7 -> listOf(4, 5, 6)
                    else -> (4 until inputs).toList()
                }
                if (centre != null) for (side in 0..1) matrix[side][centre] = HALF
                if (inputs == 7) for (side in 0..1) matrix[side][4] = 0.5f
                (if (inputs == 7) listOf(5, 6) else behind).forEachIndexed { index, input -> matrix[index % 2][input] = HALF }
                // Etwas leiser, damit laute Stellen nicht dauernd am Begrenzer hängen.
                for (side in matrix) for (input in side.indices) side[input] *= 0.75f
            } else if (outputs == 6 && inputs == 7) {
                for (side in 4..5) matrix[side][4] = HALF
                matrix[4][5] = 1f
                matrix[5][5] = 0f
                matrix[5][6] = 1f
            } else if (outputs == 6 && inputs == 8) {
                for ((input, output) in listOf(6 to 4, 7 to 5)) matrix[output][input] = 1f
                matrix[4][4] = HALF
                matrix[5][5] = HALF
            }
            return matrix
        }
    }
}
