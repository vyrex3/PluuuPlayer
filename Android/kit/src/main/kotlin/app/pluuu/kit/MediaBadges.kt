package app.pluuu.kit

/** Kurze Qualitätsangaben für die Detailseite, zum Beispiel ["4K", "Dolby Vision", "TrueHD Atmos", "7.1"]. */
object MediaBadges {
    fun of(source: JellyfinMediaSource): List<String> {
        // Kennt der Server die Datei noch nicht, steht das Wichtigste meistens in ihrem Namen.
        if (source.mediaStreams?.any { it.type != "Subtitle" } != true) return VersionInfo(source).run { listOfNotNull(resolution) + dynamicRange + audio }
        return source.videoStream?.let(::video).orEmpty() + source.mainAudio?.let(::audio).orEmpty()
    }

    /** Alles Wichtige in einer Zeile, zum Beispiel ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"]. */
    fun line(source: JellyfinMediaSource, audioIndex: Int? = null): List<String> {
        val info = VersionInfo(source)
        val stream = source.audioStreams.firstOrNull { it.index == audioIndex } ?: source.mainAudio
        val sound = stream?.let { listOfNotNull(listOfNotNull(format(it), channelLayout(it.channels ?: 0)).joinToString(" ").ifEmpty { null }, if (LosslessAudio.isLossless(it.codec.orEmpty(), it.profile)) "Lossless" else null) }
        return listOfNotNull(info.resolution) + info.dynamicRange.take(1) + listOfNotNull(info.release) + (sound ?: info.audio) + listOfNotNull(megabits(source.totalBitrate))
    }

    /** „62 MBit/s“ oder „4,8 MBit/s“. */
    fun megabits(bitsPerSecond: Double?): String? = bitsPerSecond?.takeIf { it > 0 }?.let { "%.${if (it < 9_950_000) 1 else 0}f MBit/s".format(java.util.Locale.GERMANY, it / 1e6) }

    private fun video(stream: JellyfinStream) = listOfNotNull(resolution(stream.width ?: 0, stream.height ?: 0)) + dynamicRange(stream.videoRangeType.orEmpty())

    /** Prüft Breite und Höhe, weil Kinofilme oft ohne schwarze Balken gespeichert sind (3840x1600). */
    fun resolution(width: Int, height: Int): String? = when {
        width <= 0 || height <= 0 -> null
        width >= 3200 || height >= 2000 -> "4K"
        width >= 1800 || height >= 1000 -> "1080p"
        width >= 1200 || height >= 700 -> "720p"
        else -> "SD"
    }

    /** Bildformate einer Datei, das beste zuerst. Leer bei SDR. */
    fun dynamicRange(type: String): List<String> = when {
        type == "DOVIInvalid" -> emptyList()
        type == "HDR10Plus" -> listOf("HDR10+")
        type == "HDR10" || type == "HLG" -> listOf(type)
        type.startsWith("DOVI") -> if (type.endsWith("HDR10Plus")) listOf("Dolby Vision", "HDR10+") else listOf("Dolby Vision")
        else -> emptyList()
    }

    internal fun audio(stream: JellyfinStream): List<String> = listOfNotNull(
        format(stream), channelLayout(stream.channels ?: 0), if (LosslessAudio.isLossless(stream.codec.orEmpty(), stream.profile)) "Lossless" else null,
    )

    private fun format(stream: JellyfinStream): String? {
        val codec = stream.codec ?: return null
        val profile = stream.profile.orEmpty().lowercase()
        return audioName(
            codec, profile, isAtmos = stream.audioSpatialFormat == "DolbyAtmos" || "atmos" in profile,
            isDtsx = stream.audioSpatialFormat == "DTSX" || "dts:x" in profile,
        )
    }

    /** Name eines Tonformats, so wie er auf Hüllen steht. */
    fun audioName(codec: String, profile: String?, isAtmos: Boolean, isDtsx: Boolean): String {
        val detail = profile.orEmpty().lowercase()
        return when (val name = codec.lowercase()) {
            "truehd" -> if (isAtmos) "TrueHD Atmos" else "Dolby TrueHD"
            "eac3" -> if (isAtmos) "Dolby Atmos" else "Dolby Digital+"
            "ac3" -> "Dolby Digital"
            "dts", "dca" -> when {
                isDtsx -> "DTS:X"
                "dts-hd ma" in detail -> "DTS-HD MA"
                "dts-hd" in detail -> "DTS-HD"
                else -> "DTS"
            }
            else -> if (name.startsWith("pcm_")) "PCM" else name.uppercase()
        }
    }

    fun channelLayout(channels: Int): String? = when (channels) {
        1 -> "Mono"
        2 -> "Stereo"
        6 -> "5.1"
        7 -> "6.1"
        8 -> "7.1"
        else -> null
    }
}

object LosslessAudio {
    fun isLossless(codec: String, profile: String?): Boolean = when (val name = codec.lowercase()) {
        "truehd", "mlp", "flac", "alac", "wmalossless" -> true
        // Nur DTS-HD Master Audio ist verlustfrei. DTS und DTS-HD High Resolution sind es nicht.
        "dts", "dca" -> profile?.contains("DTS-HD MA", ignoreCase = true) == true
        "pcm_alaw", "pcm_mulaw" -> false
        else -> name.startsWith("pcm_")
    }
}
