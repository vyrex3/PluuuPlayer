package app.pluuu.kit

/**
 * Lesbare Angaben zu einer Fassung eines Titels, für die Auswahl vor dem Abspielen.
 * Kennt der Server die Datei noch nicht genau, liest es die Angaben aus ihrem Namen.
 */
class VersionInfo(source: JellyfinMediaSource) {
    val title: String
    /** Weitere Zeilen, die der Server zum Namen liefert. */
    val details: List<String>
    val resolution: String?
    val dynamicRange: List<String>
    val audio: List<String>
    /** Sprachen des Tons als Kürzel, zum Beispiel ["DE", "EN"]. */
    val languages: List<String>
    val codec: String?
    val sizeInGigabytes: Double?
    /** Woher die Datei stammt, zum Beispiel „Blu-ray Remux“ oder „WEB-DL“. */
    val release: String?

    val badges: List<String> get() = listOfNotNull(resolution) + dynamicRange + audio + languages

    init {
        val name = source.name.orEmpty()
        val lines = name.lines().map(String::trim).filter(String::isNotEmpty)
        title = lines.firstOrNull() ?: "Original"
        details = lines.drop(1)

        fun has(pattern: String) = Regex("(?<![A-Za-z0-9])(?:$pattern)(?![A-Za-z0-9+])", RegexOption.IGNORE_CASE).containsMatchIn(name)
        fun first(vararg choices: Pair<String, String>) = choices.firstOrNull { has(it.second) }?.first

        val video = source.videoStream
        resolution = video?.let { MediaBadges.resolution(it.width ?: 0, it.height ?: 0) }
            ?: first("4K" to "2160p|4K|UHD", "1080p" to "1080[pi]|FHD", "720p" to "720p", "SD" to "576[pi]|480[pi]|SD")

        val known = MediaBadges.dynamicRange(video?.videoRangeType.orEmpty())
        dynamicRange = if (known.isNotEmpty() || video?.videoRangeType == "SDR") known else listOfNotNull(
            if (has("DV|DoVi|Dolby ?Vision")) "Dolby Vision" else null,
            first("HDR10+" to "HDR10\\+|HDR10P|HDR10Plus", "HDR10" to "HDR10", "HDR" to "HDR"),
        )

        val (trueHd, channels) = "TrueHD(?:[ .]?[57]\\.1)?" to "(?:[ .]?[257]\\.[01])?"
        audio = source.mainAudio?.let(MediaBadges::audio) ?: listOfNotNull(
            if (has(trueHd) && has("Atmos")) "TrueHD Atmos" else first(
                "Dolby Atmos" to "Atmos|DDPA$channels", "Dolby TrueHD" to trueHd, "DTS:X" to "DTS[:-]?X$channels", "DTS-HD MA" to "DTS-?HD[ .-]?MA$channels",
                "DTS-HD" to "DTS-?HD$channels", "DTS" to "DTS$channels", "FLAC" to "FLAC$channels", "PCM" to "LPCM$channels",
                "Dolby Digital+" to "DDP$channels|E-?AC-?3$channels|DD\\+$channels", "Dolby Digital" to "AC-?3$channels|DD[ .]?[25]\\.[01]",
            ),
            if (has("$trueHd|DTS-?HD[ .-]?MA$channels|DTS[:-]?X$channels|FLAC$channels|LPCM$channels")) "Lossless" else null,
        )

        languages = source.audioStreams.mapNotNull { languageCode(it.language) }.ifEmpty {
            flagLanguages(name) + listOfNotNull(
                if (has("German|Deutsch|GER|DEU")) "DE" else null, if (has("English|ENG")) "EN" else null, if (has("Multi")) "Multi" else null,
            )
        }.distinct()

        codec = video?.codec?.let(::codecName) ?: first("HEVC" to "HEVC|[xH]\\.?265", "AV1" to "AV1", "H.264" to "AVC|[xH]\\.?264")
        // Der Dateiname sagt es meistens deutlicher als der Name der Fassung.
        val file = source.path.orEmpty().substringBefore('?').substringAfterLast('/').substringAfterLast('\\')
        fun names(pattern: String) = Regex("(?<![A-Za-z0-9])(?:$pattern)(?![A-Za-z0-9])", RegexOption.IGNORE_CASE).let { it.containsMatchIn(name) || it.containsMatchIn(file) }
        release = when {
            names("(?:BD|UHD)?[ ._-]?Remux") -> "Blu-ray Remux"
            names("Blu-?Ray|BD-?Rip|BR-?Rip|BDMV|BD(?:25|50|66|100)") || source.container?.lowercase() in setOf("m2ts", "bluray") || file.lowercase().endsWith(".m2ts") -> "Blu-ray"
            names("WEB-?Rip") -> "WEBRip"
            names("WEB(?:-?DL)?") -> "WEB-DL"
            names("U?HDTV") -> "HDTV"
            names("DVD(?:-?Rip|5|9)?") -> "DVD"
            else -> null
        }
        sizeInGigabytes = source.size?.takeIf { it > 0 }?.let { it / 1_000_000_000.0 }
    }

    companion object {
        /** Sucht zu einer Fassung die ähnlichste, damit die nächste Folge in derselben Qualität und Sprache läuft. */
        fun closest(previous: JellyfinMediaSource, versions: List<JellyfinMediaSource>): JellyfinMediaSource? {
            if (versions.size < 2) return versions.firstOrNull()
            val wanted = VersionInfo(previous)
            return versions.maxByOrNull { source ->
                val info = VersionInfo(source)
                (if (info.resolution == wanted.resolution) 4 else 0) + (if (info.languages.any(wanted.languages::contains)) 4 else 0) +
                    (if (info.dynamicRange == wanted.dynamicRange) 2 else 0) + (if (info.codec == wanted.codec) 1 else 0)
            }
        }

        private fun codecName(codec: String) = when (codec.lowercase()) {
            "hevc", "h265" -> "HEVC"
            "h264", "avc" -> "H.264"
            else -> codec.uppercase()
        }

        private val shortCodes = mapOf(
            "ger" to "de", "deu" to "de", "german" to "de", "deutsch" to "de", "eng" to "en", "fre" to "fr", "fra" to "fr", "spa" to "es", "ita" to "it", "jpn" to "ja", "kor" to "ko",
            "tur" to "tr", "pol" to "pl", "rus" to "ru", "por" to "pt", "dut" to "nl", "nld" to "nl", "ara" to "ar", "chi" to "zh", "zho" to "zh",
            "hin" to "hi", "swe" to "sv", "dan" to "da", "nor" to "no", "fin" to "fi", "ukr" to "uk",
        )

        /** Macht aus "ger", "deu" oder "de-DE" das Kürzel "DE". */
        fun languageCode(language: String?): String? {
            val code = language.orEmpty().lowercase().substringBefore('-')
            return if (code in setOf("", "und", "zxx", "mis")) null else (shortCodes[code] ?: code).uppercase()
        }

        /** Flaggen-Emojis bestehen aus zwei Buchstaben des Länderkürzels. */
        private fun flagLanguages(text: String): List<String> {
            val letters = text.codePoints().toArray().map { if (it in 0x1F1E6..0x1F1FF) 'A' + (it - 0x1F1E6) else null }
            val result = mutableListOf<String>()
            var index = 0
            while (index + 1 < letters.size) {
                val (one, two) = letters[index] to letters[index + 1]
                if (one == null || two == null) {
                    index++
                    continue
                }
                result += when (val country = "$one$two") {
                    "GB", "US" -> "EN"
                    "JP" -> "JA"
                    "KR" -> "KO"
                    "AT" -> "DE"
                    "CN" -> "ZH"
                    else -> country
                }
                index += 2
            }
            return result
        }
    }
}
