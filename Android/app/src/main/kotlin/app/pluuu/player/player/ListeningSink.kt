package app.pluuu.player.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import app.pluuu.kit.SongFinder
import app.pluuu.kit.SoundClip
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Behält die letzten Sekunden Ton im Arbeitsspeicher, für die Liederkennung. Geht der Ton unverändert an einen Receiver, behält es das Signal
 * selbst, denn der Dienst versteht auch Dolby und DTS. Ändert nichts daran, was zu hören ist, und nichts davon verlässt von allein das Gerät.
 */
@OptIn(UnstableApi::class)
class ListeningSink(sink: AudioSink) : ForwardingAudioSink(sink) {
    /** Verschiebt den Ton gegen das Bild. Das Bild richtet sich nach dieser Uhr: Geht sie vor, kommt der Ton später. */
    @Volatile
    var delayUs = 0L

    override fun getCurrentPositionUs(sourceEnded: Boolean): Long =
        super.getCurrentPositionUs(sourceEnded).let { if (it == AudioSink.CURRENT_POSITION_NOT_SET) it else it + delayUs }

    private class Chunk(val data: ByteArray, val at: Long)

    private val lock = Any()

    // Einfacher Ton: ein Kanal mit etwa 16 kHz. Mehr braucht die Erkennung nicht, und es bleibt unter einem halben Megabyte.
    private var ring = ShortArray(0)
    private var written = 0L
    private var rate = 0
    private var channels = 0
    private var encoding = C.ENCODING_INVALID
    private var step = 1
    private var sum = 0f
    private var count = 0

    // Durchgereichter Ton
    private var extension: String? = null
    private val chunks = ArrayDeque<Chunk>()
    private var chunkBytes = 0

    override fun configure(audioSinkConfig: AudioSink.AudioSinkConfig) {
        super.configure(audioSinkConfig)
        prepare(audioSinkConfig.format)
    }

    private fun prepare(format: Format) = synchronized(lock) {
        clear()
        val isPlain = format.sampleMimeType == MimeTypes.AUDIO_RAW
        extension = if (isPlain) null else when (format.sampleMimeType) {
            MimeTypes.AUDIO_AC3 -> "ac3"
            MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_E_AC3_JOC -> "eac3"
            MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_DTS_HD, MimeTypes.AUDIO_DTS_EXPRESS, MimeTypes.AUDIO_DTS_X -> "dts"
            MimeTypes.AUDIO_TRUEHD -> "thd"
            else -> null
        }
        encoding = if (isPlain) format.pcmEncoding else C.ENCODING_INVALID
        channels = format.channelCount
        step = (format.sampleRate / 16_000).coerceAtLeast(1)
        rate = format.sampleRate / step
        ring = if (isPlain && rate > 0) ShortArray(rate * KEPT) else ShortArray(0)
    }

    override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
        val view = buffer.duplicate().order(ByteOrder.nativeOrder())
        val isDone = super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
        // Der Ausgang nimmt manchmal nur einen Teil an und bekommt denselben Puffer noch einmal. Es zählt, was er wirklich verbraucht hat.
        view.limit(buffer.position().coerceIn(view.position(), view.limit()))
        if (view.hasRemaining()) synchronized(lock) { if (extension != null) keep(view, presentationTimeUs) else if (ring.isNotEmpty()) mix(view) }
        return isDone
    }

    override fun flush() {
        super.flush()
        // Nach dem Spulen gehört der alte Ton nicht mehr dazu.
        synchronized(lock) { clear() }
    }

    private fun clear() {
        written = 0
        sum = 0f
        count = 0
        chunks.clear()
        chunkBytes = 0
    }

    private fun keep(view: ByteBuffer, at: Long) {
        val data = ByteArray(view.remaining()).also(view::get)
        chunks += Chunk(data, at)
        chunkBytes += data.size
        while (chunks.size > 1 && (at - chunks.first().at > KEPT * 1_000_000L || chunkBytes > MOST_BYTES)) chunkBytes -= chunks.removeFirst().data.size
    }

    /** Mischt alle Kanäle zu einem und fasst mehrere Tonwerte zusammen. */
    private fun mix(view: ByteBuffer) {
        val width = when (encoding) {
            C.ENCODING_PCM_16BIT -> 2
            C.ENCODING_PCM_24BIT -> 3
            C.ENCODING_PCM_32BIT, C.ENCODING_PCM_FLOAT -> 4
            else -> return
        }
        if (channels <= 0) return
        while (view.remaining() >= width * channels) {
            var frame = 0f
            repeat(channels) {
                frame += when (encoding) {
                    C.ENCODING_PCM_16BIT -> view.getShort() / 32768f
                    C.ENCODING_PCM_FLOAT -> view.getFloat()
                    C.ENCODING_PCM_32BIT -> view.getInt() / 2147483648f
                    else -> {
                        view.get()
                        view.getShort() / 32768f
                    }
                }
            }
            sum += frame / channels
            if (++count < step) continue
            ring[(written++ % ring.size).toInt()] = (sum / step * 32767).toInt().coerceIn(-32768, 32767).toShort()
            sum = 0f
            count = 0
        }
    }

    /** So viele Sekunden sind schon beisammen. */
    val seconds: Double
        get() = synchronized(lock) {
            if (extension != null) (chunks.lastOrNull()?.at ?: 0).minus(chunks.firstOrNull()?.at ?: 0) / 1e6 else if (rate == 0) 0.0 else minOf(written, ring.size.toLong()).toDouble() / rate
        }

    /** Die letzten Sekunden als Datei. */
    fun clip(): SoundClip? = synchronized(lock) {
        extension?.let { type -> return if (chunks.isEmpty()) null else SoundClip(ByteArrayOutputStream(chunkBytes).also { all -> chunks.forEach { all.write(it.data) } }.toByteArray(), "ton.$type") }
        if (rate == 0 || written == 0L) return null
        val length = minOf(written, rate.toLong() * SongFinder.SECONDS, ring.size.toLong()).toInt()
        SoundClip(SongFinder.wav(ShortArray(length) { ring[((written - length + it) % ring.size).toInt()] }, rate), "ton.wav")
    }

    private companion object {
        const val KEPT = SongFinder.SECONDS + 2
        const val MOST_BYTES = 6_000_000
    }
}
