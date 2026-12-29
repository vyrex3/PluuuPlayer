package app.pluuu.player.design

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import kotlin.random.Random
import kotlinx.serialization.Serializable

/** Etwas, das man an der Figur auswählen kann. */
interface MascotPart {
    val title: String
}

@Serializable
enum class Headwear(override val title: String) : MascotPart {
    None("Nichts"), Headband("Stirnband"), Headphones("Kopfhörer"), Crown("Krone"), PartyHat("Partyhut"), WizardHat("Zauberhut"), SantaHat("Wintermütze"), Cap("Kappe"),
    Flower("Blume"), Helmet("Raumhelm")
}

@Serializable
enum class Eyewear(override val title: String) : MascotPart {
    None("Keine"), Cinema("3D-Brille"), Visor("Visier"), Pixel("Pixelbrille"), Hearts("Herzbrille"), Round("Runde Brille")
}

@Serializable
enum class Extra(override val title: String) : MascotPart {
    None("Nichts"), BowTie("Fliege"), Lollipop("Lutscher"), Pencil("Bleistift"), Wings("Flügel"), Scarf("Schal"), Popcorn("Popcorn")
}

@Serializable
enum class EyeKind(override val title: String) : MascotPart {
    Normal("Normal"), Stars("Sterne"), Hearts("Herzen"), Happy("Fröhlich"), Sleepy("Müde"), Cat("Katze")
}

@Serializable
enum class Skin(override val title: String) : MascotPart {
    Plain("Einfarbig"), Sprinkles("Streusel"), Shine("Glas"), Ink("Tusche"), Sketch("Skizze"), Dots("Punkte"), Stripes("Streifen")
}

@Serializable
enum class Temper(val title: String) { Cheerful("Fröhlich"), Calm("Ruhig"), Dancing("Tanzt"), Floating("Schwebt"), Still("Steht still") }

/** Farben und Kleidung, fertig zum Zeichnen. */
data class Outfit(
    val body: Int, val dark: Int, val light: Int, val leaf: Int = 0x4CD964, val cheek: Int = 0xFF5FA2, val beak: Int = 0xFFD23F, val eyeWhite: Int = 0xFFFFFF,
    val head: Headwear = Headwear.None, val glasses: Eyewear = Eyewear.None, val extra: Extra = Extra.None, val eyes: EyeKind = EyeKind.Normal, val skin: Skin = Skin.Plain,
) {
    /** Hohe Hüte brauchen Platz über dem Blatt. Dann rückt die Figur etwas nach unten und wird kleiner. */
    val headroom: Float
        get() = when (head) {
            Headwear.PartyHat, Headwear.WizardHat, Headwear.SantaHat -> 170f
            Headwear.Crown -> 60f
            else -> 0f
        }
}

/** Die Figur der App, wie sie der Benutzer gestaltet hat. null heißt überall: passend zum Kostüm. */
@Serializable
data class MascotLook(
    val name: String = DEFAULT_NAME,
    /** null: passend zum Stil der App. */
    val costume: AppStyle? = null,
    val head: Headwear? = null,
    val glasses: Eyewear? = null,
    val extra: Extra? = null,
    val eyes: EyeKind? = null,
    val skin: Skin? = null,
    val usesOwnColors: Boolean = false,
    val body: Rgb = Rgb(0x7B3FF2),
    val leaf: Rgb = Rgb(0x4CD964),
    val beak: Rgb = Rgb(0xFFD23F),
    val temper: Temper = Temper.Cheerful,
    val speed: Level = Level.Medium,
    val talks: Boolean = true,
) {
    val shownName: String get() = name.trim().ifEmpty { DEFAULT_NAME }

    fun dress(style: AppStyle): Outfit {
        val base = costumes[costume ?: style] ?: costumes.getValue(AppStyle.Modern)
        val outfit = base.copy(head = head ?: base.head, glasses = glasses ?: base.glasses, extra = extra ?: base.extra, eyes = eyes ?: base.eyes, skin = skin ?: base.skin)
        if (!usesOwnColors) return outfit
        return outfit.copy(
            body = body.hex, dark = Rgb(lerp(body.color, Color(0xFF12062A), 0.32f)).hex, light = Rgb(lerp(body.color, Color.White, 0.38f)).hex, leaf = leaf.hex, beak = beak.hex,
        )
    }

    /** Würfelt Kleidung und Farben. Name und Verhalten bleiben. */
    fun shuffled(random: Random = Random): MascotLook {
        fun bright(hue: Float) = Rgb(Color.hsv(hue % 360, random.nextInt(45, 90) / 100f, random.nextInt(80, 100) / 100f))
        val hue = random.nextFloat() * 360
        return copy(
            costume = AppStyle.Cartoon, head = Headwear.entries.random(random), glasses = if (random.nextBoolean()) Eyewear.None else Eyewear.entries.random(random),
            extra = Extra.entries.random(random), eyes = if (random.nextBoolean()) EyeKind.Normal else EyeKind.entries.random(random),
            skin = if (random.nextInt(3) == 0) Skin.entries.random(random) else Skin.Plain, usesOwnColors = true, body = bright(hue), leaf = bright(hue + 120),
            beak = bright(hue + 190),
        )
    }

    companion object {
        const val DEFAULT_NAME = "Pluuu"
    }
}

private val plain = Outfit(0x7B3FF2, 0x5A22C8, 0xA67BFF)

/** Nachgezeichnet nach den Bildern in Art.xcassets. */
private val costumes = mapOf(
    AppStyle.Cartoon to plain,
    AppStyle.Anime to plain.copy(head = Headwear.Headband, eyes = EyeKind.Stars),
    AppStyle.Manga to Outfit(0x555555, 0x000000, 0x999999, 0xD4D4D4, 0x6D6D6D, 0xF3F3F3, eyes = EyeKind.Stars, skin = Skin.Ink),
    AppStyle.Modern to plain.copy(head = Headwear.Headphones),
    AppStyle.Glass to Outfit(0x74B4F5, 0x59A5F0, 0xFFFFFF, cheek = 0xFFB3DD, beak = 0xFFFFFF, skin = Skin.Shine),
    AppStyle.Retro to Outfit(0xC22BD6, 0x7A159C, 0xFF7BF0, glasses = Eyewear.Pixel),
    AppStyle.Cyber to Outfit(0x23263A, 0x12141F, 0x4A5072, 0x00E5C0, 0xFF2E63, 0xFCEE0A, glasses = Eyewear.Visor),
    AppStyle.Space to Outfit(0x4A7BF3, 0x3257C0, 0x8FB4FF, head = Headwear.Helmet),
    AppStyle.Cinema to Outfit(0x8E2440, 0x5F1228, 0xC0566F, glasses = Eyewear.Cinema, extra = Extra.BowTie),
    AppStyle.Spooky to Outfit(0x5FAE3A, 0x35761F, 0xA5E06D, 0x6B3FA0, 0x3F8A2A, 0xFF7A1A, 0xFFF3A8, extra = Extra.Wings),
    AppStyle.Candy to Outfit(0xFF86C2, 0xE4559D, 0xFFC4E2, 0x7CF5D6, 0xFF4F8F, 0xFFF27A, extra = Extra.Lollipop, skin = Skin.Sprinkles),
    AppStyle.Sketch to Outfit(0xFFFDF5, 0xEFE9D6, 0xFFFDF5, 0xDFF3D6, 0xFFC7D6, 0xFFE9A0, extra = Extra.Pencil, skin = Skin.Sketch),
)
