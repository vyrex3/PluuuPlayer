package app.pluuu.kit

/** Wählt unter den Tonspuren einer Sprache die beste. Dateien nennen oft eine einfache Spur als Standard, obwohl daneben eine verlustfreie liegt. */
data class AudioTrack(
    val id: Int, val language: String?, val codec: String, val profile: String? = null,
    /** 0, wenn unbekannt. */
    val channels: Int = 0, val isDefault: Boolean = false, val isAtmos: Boolean = false, val isDtsx: Boolean = false,
    /** Kommentar oder Beschreibung für Blinde. */
    val isSpecial: Boolean = false,
) {
    private val tongue get() = VersionInfo.languageCode(language)

    private val quality: Int
        get() = when {
            LosslessAudio.isLossless(codec, profile) -> if (codec == "truehd" && isAtmos) 100 else if (isDtsx) 98 else 90
            codec == "eac3" -> if (isAtmos) 85 else 60
            codec == "dts" || codec == "dca" -> if (isDtsx) 98 else if (profile.orEmpty().uppercase().contains("DTS-HD")) 58 else 55
            codec == "ac3" -> 50
            else -> 40
            // Raumklang geht vor: ein verlustfreies Stereo ersetzt kein 5.1.
        } + if (channels == 0 || channels >= 6) 1000 else 0

    companion object {
        /**
         * Die bessere Spur zu der, die sonst laufen würde. null, wenn es keine gibt.
         * @param current Spur, die ohne Zutun läuft. null: die Standardspur der gewünschten Sprache.
         * @param language gewünschte Sprache, leer: die der laufenden Spur.
         */
        fun better(current: Int?, language: String, tracks: List<AudioTrack>): Int? {
            val spoken = tracks.filterNot { it.isSpecial }
            val base = if (current != null) tracks.firstOrNull { it.id == current } else {
                val wanted = VersionInfo.languageCode(language)
                val choice = spoken.filter { wanted != null && it.tongue == wanted }.ifEmpty { tracks }
                choice.firstOrNull { it.isDefault } ?: choice.firstOrNull()
            }
            // Ohne Angabe der Sprache könnte die andere Spur eine andere Sprache sein.
            val tongue = base?.tongue ?: return null
            val best = spoken.filter { it.tongue == tongue }.maxWithOrNull(compareBy({ it.quality }, { it.channels }, { -it.id })) ?: return null
            return best.id.takeIf { best.id != base.id && (base.isSpecial || best.quality > base.quality) }
        }
    }
}
