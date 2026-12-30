package app.pluuu.player.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import app.pluuu.kit.AudioShape
import app.pluuu.kit.ChannelMixer
import java.nio.ByteBuffer

/** Rechnet den Ton auf andere Lautsprecher um, verteilt Stereo und hebt Stimmen an. Die Rechnung selbst steht in [ChannelMixer]. */
@OptIn(UnstableApi::class)
class ShapingProcessor(private val shape: AudioShape, private val available: Int) : BaseAudioProcessor() {
    private var mixer: ChannelMixer? = null

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        val inputs = inputAudioFormat.channelCount
        val next = ChannelMixer(inputs, shape.channels(inputs, available), inputAudioFormat.sampleRate, shape)
        if (!next.isNeeded || inputs > 8) return AudioProcessor.AudioFormat.NOT_SET
        mixer = next
        return AudioProcessor.AudioFormat(inputAudioFormat.sampleRate, next.outputs, C.ENCODING_PCM_16BIT)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val mixer = mixer ?: return
        val (from, to) = mixer.inputs * 2 to mixer.outputs * 2
        val frames = inputBuffer.remaining() / from
        if (frames == 0) return
        val output = replaceOutputBuffer(frames * to)
        val start = inputBuffer.position()
        for (frame in 0 until frames) mixer.frame({ inputBuffer.getShort(start + frame * from + it * 2) }) { channel, value -> output.putShort(frame * to + channel * 2, value) }
        inputBuffer.position(start + frames * from)
        output.position(0)
        output.limit(frames * to)
    }
}
