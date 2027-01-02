package app.pluuu.player.core

import app.pluuu.kit.AudioShape
import app.pluuu.kit.JellyfinMediaSource
import app.pluuu.kit.SkipMode
import app.pluuu.kit.StreamQuality
import app.pluuu.kit.VersionInfo
import app.pluuu.player.design.AppStyle
import app.pluuu.player.design.AppTheme
import app.pluuu.player.design.BarStyle
import app.pluuu.player.design.Rgb
import app.pluuu.player.design.spec
import kotlinx.serialization.Serializable

/** Wann vor dem Abspielen nach der Fassung gefragt wird. */
@Serializable
enum class SourceChoice(val title: String) { Always("Immer"), WhenSeveral("Bei mehreren"), Never("Nie") }

/** Welche Fassung ein Download nimmt, wenn der Server mehrere kennt. */
@Serializable
enum class DownloadQuality(val title: String) {
    Ask("Jedes Mal fragen"), Best("Beste Qualität"), FullHd("Bis 1080p"), Small("Kleinste Datei");

    /** Bei einer ganzen Staffel fragt die App nicht für jede Folge einzeln. */
    val seasonTitle: String get() = (if (this == Ask) FullHd else this).title

    fun pick(versions: List<JellyfinMediaSource>): JellyfinMediaSource? = when (this) {
        Best -> versions.maxByOrNull { it.size ?: 0 }
        Small -> versions.filter { (it.size ?: 0) > 0 }.minByOrNull { it.size!! } ?: versions.lastOrNull()
        Ask, FullHd -> listOf("1080p", "720p").firstNotNullOfOrNull { wanted -> versions.firstOrNull { VersionInfo(it).resolution == wanted } } ?: versions.firstOrNull()
    }
}

/** Wie viel vom Film die App im Voraus lädt. */
@Serializable
enum class BufferSize(val title: String, val seconds: Int, val startSeconds: Double, val share: Double) {
    Small("Klein, etwa 20 Sekunden", 30, 1.0, 0.2), Normal("Normal, etwa eine Minute", 120, 1.5, 0.45), Large("Groß, etwa 3 Minuten", 180, 5.0, 0.5), Huge("Sehr groß, etwa 10 Minuten", 600, 12.0, 0.6);

    /** Was nicht in den Arbeitsspeicher passt, lädt [app.pluuu.player.player.ReadAhead] auf den Gerätespeicher. */
    val usesStorage get() = this == Large || this == Huge
}

/** Was aus DTS wird. Viele Fernseher und Soundbars verstehen es nicht. */
@Serializable
enum class DtsOutput(val title: String) { Automatic("Automatisch"), Pcm("PCM"), DolbyDigital("Dolby Digital 5.1") }

/** Kleine Anzeige über dem Film: Bildformat, Ton, Datenrate. */
@Serializable
enum class StatsMode(val title: String) {
    Off("Aus"), Small("Klein"), Full("Ausführlich");

    val next: StatsMode get() = entries[(ordinal + 1) % entries.size]
}

@Serializable
data class PlayerSettings(
    val sourceChoice: SourceChoice = SourceChoice.WhenSeveral,
    /** Gibt Dolby und DTS unverändert an Fernseher oder Receiver weiter, samt Atmos. */
    val passesAudioThrough: Boolean = true,
    val dts: DtsOutput = DtsOutput.Automatic,
    /** Kleiner als das Original rechnet der Server den Film vorher um. */
    val quality: StreamQuality = StreamQuality.Original,
    /** Im Mobilfunk. null: wie zu Hause. */
    val mobileQuality: StreamQuality? = null,
    val buffer: BufferSize = BufferSize.Normal,
    /** Stellt den Fernseher auf die Bildrate des Films um. */
    val matchesFrameRate: Boolean = true,
    /** Leer: Standardspur der Datei. */
    val audioLanguage: String = "",
    /** Leer: keine Untertitel. */
    val subtitleLanguage: String = "",
    val playsNextEpisode: Boolean = true,
    /** Nach so vielen Folgen hintereinander fragt der Player, ob noch jemand zuschaut. 0: nie. */
    val asksAfter: Int = 4,
    /** So viele Sekunden springt er nach einer längeren Pause zurück. */
    val rewindsAfterPause: Int = 3,
    val downloadQuality: DownloadQuality = DownloadQuality.Ask,
    val downloadsOnlyOnWifi: Boolean = true,
    /** Andere Geräte mit demselben Benutzer dürfen diese App steuern. */
    val allowsControl: Boolean = true,
    /** Lautsprecher, Upmix, Stimmen und Nachtmodus. */
    val shape: AudioShape = AudioShape(),
    /** Intro, Rückblick und Werbung. */
    val intro: SkipMode = SkipMode.Button,
    /** Abspann und Vorschau. */
    val outro: SkipMode = SkipMode.Button,
    val stats: StatsMode = StatsMode.Off,
    /** Rechnet kleine Videos mit Lanczos hoch statt dem Gerät. */
    val sharpens: Boolean = false,
    /** Wahl aus Fassungen vor 0.22. Gilt noch, wenn sie eingeschaltet war. */
    val usesOwnKeyboard: Boolean = false,
    /** Tippt mit der Tastatur der App statt mit der des Geräts. null: am Fernseher ja, sonst nein. */
    val ownKeyboard: Boolean? = null,
) {
    companion object {
        val askSteps = listOf(0, 3, 4, 6, 10)
        val rewindSteps = listOf(0, 3, 5, 10, 20)
        fun askTitle(episodes: Int) = if (episodes == 0) "Nie" else "Nach $episodes Folgen"
        fun rewindTitle(seconds: Int) = if (seconds == 0) "Aus" else "$seconds Sekunden"
    }
}

@Serializable
enum class ButtonSize(val title: String, val scale: Float) { Small("Klein", 0.8f), Medium("Mittel", 1f), Large("Groß", 1.3f) }

/** Aussehen und Verhalten des Players. Unabhängig vom Rest der App einstellbar. */
@Serializable
data class PlayerLook(
    /** null: derselbe Stil wie die App. */
    val style: AppStyle? = null,
    val usesOwnColors: Boolean = false,
    val accent: Rgb = Rgb(0xFFD23F),
    val controls: Rgb = Rgb(0xFFFFFF),
    val buttonSize: ButtonSize = ButtonSize.Medium,
    val bar: BarStyle = BarStyle.Tube,
    val skipSeconds: Int = 10,
    /** Wie stark das Bild hinter den Knöpfen abdunkelt. */
    val dimming: Float = 0.45f,
    val showsFormats: Boolean = true,
    val subtitleSize: Float = 1f,
    val subtitleColor: Rgb = Rgb(0xFFFFFF),
    val hasSubtitleBox: Boolean = false,
) {
    /** Design, mit dem der Player gezeichnet wird. */
    fun theme(app: AppTheme): AppTheme {
        val theme = style?.let(AppTheme::standard) ?: app
        return if (usesOwnColors) theme.copy(colors = theme.colors.copy(accent = accent)) else theme
    }

    /** Stellt alles auf einen Stil ein, einschließlich der passenden Leiste. null übernimmt den Stil der App. */
    fun withStyle(style: AppStyle?, app: AppStyle) = copy(style = style, bar = (style ?: app).spec.bar)

    companion object {
        val SKIP_CHOICES = listOf(5, 10, 15, 30)
    }
}
