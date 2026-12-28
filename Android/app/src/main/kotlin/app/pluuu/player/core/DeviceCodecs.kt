package app.pluuu.player.core

import android.content.Context
import android.content.res.Configuration
import android.media.MediaCodecList
import android.app.UiModeManager
import app.pluuu.kit.DeviceProfile

/** Fragt das Gerät, welche Bildformate sein Chip beherrscht. Ton rechnet zur Not der eingebaute FFmpeg-Decoder. */
class DeviceCodecs(context: Context) {
    /** Fernseher oder Stick, also Bedienung mit der Fernbedienung. Fire TV meldet sich nicht immer als Fernseher. */
    val isTv: Boolean = (context.getSystemService(Context.UI_MODE_SERVICE) as UiModeManager).currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
        context.packageManager.hasSystemFeature("android.software.leanback") || context.packageManager.hasSystemFeature("amazon.hardware.fire_tv")

    private val types: Set<String> by lazy {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }.flatMap { it.supportedTypes.toList() }.map { it.lowercase() }.toSet()
    }

    val profile: DeviceProfile by lazy {
        val video = listOf(
            "video/avc" to "h264", "video/hevc" to "hevc", "video/av01" to "av1", "video/x-vnd.on2.vp9" to "vp9", "video/x-vnd.on2.vp8" to "vp8", "video/mpeg2" to "mpeg2video",
            "video/mp4v-es" to "mpeg4", "video/3gpp" to "h263", "video/wvc1" to "vc1", "video/x-ms-wmv" to "wmv3",
        ).filter { it.first in types }.map { it.second }
        DeviceProfile(video.ifEmpty { listOf("h264") }, DeviceProfile.ALL_AUDIO)
    }

    val supportsDolbyVision: Boolean get() = "video/dolby-vision" in types
}
