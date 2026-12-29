package app.pluuu.player.design

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import kotlinx.serialization.Serializable

/** Farbe, die sich speichern und auf Lesbarkeit prüfen lässt. Dieselben Regeln wie in Theme.swift. */
@Serializable
data class Rgb(val hex: Int) {
    constructor(color: Color) : this(color.toArgb() and 0xFFFFFF)

    val color: Color get() = Color(0xFF000000.toInt() or hex)
    /** Helligkeit nach WCAG, 0 = schwarz, 1 = weiß. */
    val luminance: Float get() = color.luminance()
    /** Ab diesem Wert hat schwarzer Text mehr Kontrast als weißer. */
    val isDark: Boolean get() = luminance < 0.18f
    /** Schwarz oder Weiß, je nachdem, was auf dieser Farbe besser lesbar ist. */
    val text: Color get() = if (isDark) Color.White else Ink

    companion object {
        /** Dunkle Tinte für Konturen und Schrift. */
        val Ink = Color(0xFF1A0A2E)
    }
}

@Serializable
enum class ButtonShape(val title: String) { Bubble("Blase"), Rounded("Rund"), Angular("Eckig"), Slanted("Schräg"), Cut("Abgeschnitten"), Wobbly("Krumm") }

@Serializable
enum class ButtonLook(val title: String) { Comic("Comic"), Flat("Flach"), Outline("Kontur"), Glow("Leuchtend"), Glass("Glas") }

@Serializable
enum class Pattern(val title: String) {
    Dots("Punkte"), Stripes("Streifen"), Petals("Kirschblüten"), SpeedLines("Speedlines"), Grid("Neon-Gitter"), Glow("Lichtschein"), Stars("Sterne"), Webs("Spinnweben"),
    Sprinkles("Streusel"), Blobs("Farbwolken"), Paper("Papier"), Circuit("Leiterbahnen"), None("Keins"),
}

/** Was sich im Hintergrund bewegt. */
@Serializable
enum class Motion(val title: String) {
    Auto("Passend zum Stil"), Off("Aus"), Stars("Sternenhimmel"), Petals("Blütenregen"), Confetti("Konfetti"), Bubbles("Blasen"), Snow("Schnee"), Embers("Funken"),
    Bats("Fledermäuse"), Doodles("Kritzeleien"), Data("Datenstrom"), Grid("Neon-Fahrt"), Clouds("Farbwolken"), Stripes("Streifen"), SpeedLines("Speedlines"),
    Spotlight("Scheinwerfer");

    /** Zeichnet die Bewegung dasselbe wie das Muster, bleibt das unbewegte weg. */
    fun replaces(pattern: Pattern) = this == Grid && pattern == Pattern.Grid || this == Stripes && pattern == Pattern.Stripes || this == Clouds && pattern == Pattern.Blobs
}

@Serializable
enum class Level(val factor: Float, val speedTitle: String, val amountTitle: String, val sizeTitle: String) {
    Low(0.5f, "Langsam", "Wenig", "Klein"), Medium(1f, "Normal", "Normal", "Normal"), High(1.9f, "Schnell", "Viel", "Groß")
}

/** Wie viel sich in Seiten, Kacheln und Knöpfen bewegt. */
@Serializable
enum class Liveliness(val title: String) { Full("Viele"), Calm("Wenige"), Off("Keine") }

/** [surface]: Flächen wie Textfelder und Kästen. [accent]: wichtige Knöpfe und Regler. [highlight]: Überschriften und Aufkleber. */
@Serializable
data class ThemeColors(val background: Rgb, val surface: Rgb, val accent: Rgb, val highlight: Rgb)

data class Preset(val name: String, val colors: ThemeColors)

@Serializable
data class AppTheme(
    val style: AppStyle = AppStyle.Cartoon,
    val colors: ThemeColors = presets[0].colors,
    val buttonShape: ButtonShape = ButtonShape.Bubble,
    val buttonLook: ButtonLook = ButtonLook.Comic,
    val pattern: Pattern = Pattern.Dots,
    val hasThickOutlines: Boolean = true,
    val motion: Motion = Motion.Auto,
    val motionSpeed: Level = Level.Medium,
    val motionAmount: Level = Level.Medium,
    /** Auftritte von Seiten und Kacheln, unabhängig vom Hintergrund. */
    val liveliness: Liveliness = Liveliness.Full,
) {
    val spec: StyleSpec get() = style.spec

    val activeMotion: Motion
        get() = if (motion != Motion.Auto) motion else if (spec.isQuiet) Motion.Off else when (pattern) {
            Pattern.Dots -> Motion.Bubbles
            Pattern.Stripes -> Motion.Stripes
            Pattern.Petals -> Motion.Petals
            Pattern.SpeedLines -> Motion.SpeedLines
            Pattern.Grid -> Motion.Grid
            Pattern.Glow -> Motion.Spotlight
            Pattern.Stars -> Motion.Stars
            Pattern.Webs -> Motion.Bats
            Pattern.Sprinkles -> Motion.Confetti
            Pattern.Paper -> Motion.Doodles
            Pattern.Circuit -> Motion.Data
            Pattern.Blobs, Pattern.None -> Motion.Clouds
        }

    /** Dunkle Tinte für Konturen. Auf fast schwarzem Grund wäre sie unsichtbar, dort leuchtet die Akzentfarbe. */
    val outline: Color get() = if (spec.isQuiet) colors.background.text.copy(alpha = 0.28f) else if (colors.background.luminance < 0.02f) colors.accent.color else Rgb.Ink
    val outlineWidth: Float get() = if (hasThickOutlines) 3f else 1f
    /** Versatz des harten Schattens. */
    val depth: Float get() = if (hasThickOutlines) 4f else 2f

    /** Wechselt den Stil und behält, wie viel sich bewegen soll. */
    fun switchedTo(style: AppStyle) = standard(style).copy(
        liveliness = liveliness, motionSpeed = motionSpeed, motionAmount = motionAmount, motion = if (motion == Motion.Off) Motion.Off else Motion.Auto,
    )

    companion object {
        /** Fertig abgestimmtes Design für einen Stil. Danach lässt sich alles einzeln ändern. */
        fun standard(style: AppStyle): AppTheme = with(style.spec) {
            AppTheme(style, presets.first { it.name == palette }.colors, buttonShape, buttonLook, pattern, hasThickOutlines)
        }
    }
}

private fun preset(name: String, background: Int, surface: Int, accent: Int, highlight: Int) =
    Preset(name, ThemeColors(Rgb(background), Rgb(surface), Rgb(accent), Rgb(highlight)))

val presets = listOf(
    preset("Pluuu", 0x5A2DD6, 0x7444E8, 0xFFD23F, 0xFF7AB6),
    preset("Kaugummi", 0xFFC2E2, 0xFFFFFF, 0xE8207A, 0x5CE1E6),
    preset("Popcorn", 0xFFF1D0, 0xFFFFFF, 0xD62839, 0xFFC300),
    preset("Ozean", 0x0B5F9A, 0x1577B8, 0xFFE066, 0x7CF5D6),
    preset("Dschungel", 0x1B6B36, 0x27803F, 0xFFB703, 0xC6F16D),
    preset("Sakura", 0x2A1533, 0x43224F, 0xFF6FA8, 0xFFC4DD),
    preset("Shonen", 0x101C3D, 0x1D2F60, 0xFF7A1A, 0xFFD60A),
    preset("Graphit", 0x101114, 0x1E2026, 0x4C9BFF, 0xE8EAEE),
    preset("Papier", 0xF4F5F7, 0xFFFFFF, 0x0A63E0, 0x1C1D21),
    preset("Arcade", 0x120826, 0x24104A, 0xFF3FA4, 0x2DE2FF),
    preset("Samt", 0x1C0A0E, 0x33141B, 0xE0B84C, 0xF3DFA8),
    preset("Mitternacht", 0x0B0D1A, 0x1B1F3B, 0x4DE1FF, 0xFF6BDE),
    preset("Tinte", 0xF1F0EC, 0xFFFFFF, 0x17171C, 0xE5383B),
    preset("Eisblau", 0x123B66, 0x2A5F94, 0x8FE3FF, 0xFFC4EA),
    preset("Neon City", 0x0B0C14, 0x1A1D2B, 0xFCEE0A, 0x00E5FF),
    preset("Weltall", 0x0A0F2C, 0x17204D, 0xFF8A3D, 0x7FB2FF),
    preset("Gruft", 0x140F1F, 0x261B38, 0x8BE04E, 0xFF7A1A),
    preset("Zuckerwatte", 0xFFD9EC, 0xFFFFFF, 0xC42579, 0x5CE1E6),
    preset("Skizzenblock", 0xFFFBEF, 0xFFFFFF, 0x2F5DFF, 0xFFE066),
    preset("Lava", 0x2B0B0B, 0x4A1414, 0xFF6B1A, 0xFFC23D),
    preset("Minze", 0xD4F5E4, 0xFFFFFF, 0x0B7F57, 0xFF9BB3),
    preset("Lavendel", 0x3A2E5F, 0x51437F, 0xC9A7FF, 0xFFD6F2),
    preset("Abendrot", 0x4A1942, 0x6B2A5B, 0xFFA04D, 0xFF8FA8),
    preset("Dunkel", 0x15161A, 0x23252B, 0xF1F2F4, 0xA9AFBA),
    preset("Tiefschwarz", 0x000000, 0x0C0C0F, 0xD5D8DE, 0x858B96),
)
