package app.pluuu.player.design

import android.graphics.Canvas
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathOperation
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.LocalTime
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.random.Random
import kotlinx.coroutines.delay

/** Kurze Bewegungen, mit denen die Figur auf etwas antwortet. */
enum class Reaction { Nod, Hop, Spin, Love, Party, Wiggle, Wave }

/** Nimmt Reaktionen für eine Figur entgegen. */
class MascotCue {
    internal val motion = MascotMotion()
    fun play(reaction: Reaction) = motion.play(reaction)
}

@Composable
fun rememberMascotCue() = remember { MascotCue() }

/**
 * Die lebendige Figur. Sie blinzelt, atmet, schaut sich um und schläft ein, wenn lange nichts passiert.
 * [look] gibt ein festes Aussehen vor, etwa für Kacheln. [isAlive] false zeigt ein Standbild. [temper] gilt, egal was eingestellt ist.
 */
@Composable
fun Mascot(size: Dp, modifier: Modifier = Modifier, look: MascotLook = LocalMascot.current, isAlive: Boolean = true, temper: Temper? = null, cue: MascotCue = rememberMascotCue()) {
    val theme = LocalTheme.current
    val outfit = remember(look, theme.style) { look.dress(theme.style) }
    val isStill = !isAlive || LocalIsStill.current
    val clock = rememberClock(!isStill, if (LocalIsTv.current) 30 else 40)
    val art = remember { MascotArt() }
    val still = remember { Pose() }
    Spacer(
        modifier.size(size).clearAndSetSemantics {}.drawBehind {
            drawIntoCanvas {
                val canvas = it.nativeCanvas
                val scale = min(this.size.width, this.size.height) / MascotArt.SIDE
                canvas.save()
                canvas.translate((this.size.width - MascotArt.SIDE * scale) / 2, (this.size.height - MascotArt.SIDE * scale) / 2)
                canvas.scale(scale, scale)
                val now = clock()
                art.draw(canvas, outfit, if (isStill) still else cue.motion.pose(now, temper ?: look.temper, look.speed.factor, theme))
                if (!isStill) cue.motion.drawFlying(canvas, art, now)
                canvas.restore()
            }
        },
    )
}

/** Berechnet die Haltung für jeden Augenblick. Dieselben Bewegungen wie in MascotView.swift und Mascot.cs. */
internal class MascotMotion {
    private class Flying(
        val bit: MascotArt.Bit, val start: Double, val life: Double, val x: Float, val y: Float, val speedX: Float, val speedY: Float, val spin: Float, val scale: Float, val color: Int,
    )

    private val flying = mutableListOf<Flying>()
    private var start = -1.0
    private var last = 0.0
    private var lastActive = 0.0
    private var nextBit = 0.0
    private var waiting: Reaction? = null
    private var reaction: Pair<Reaction, Double>? = null
    private var lookX = 0f
    private var lookY = 0f
    private var wasAsleep = false

    /** Beginnt mit dem nächsten Bild. */
    fun play(kind: Reaction) {
        // Ein Nicken unterbricht nichts Größeres.
        if (kind == Reaction.Nod && reaction != null) return
        waiting = kind
    }

    private fun wave(turns: Double) = sin(turns * PI * 2).toFloat()

    fun pose(now: Double, temper: Temper, speed: Float, theme: AppTheme): Pose {
        if (start < 0) {
            start = now
            last = now
            lastActive = now
        }
        waiting?.let {
            waiting = null
            lastActive = now
            reaction = it to now
            burst(it, now, theme)
        }
        val passed = (now - last).coerceIn(0.0, 0.1)
        last = now
        flying.removeAll { now > it.start + it.life }
        val time = (now - start) * speed
        val pose = Pose()
        val isAsleep = now - lastActive > 100 && temper != Temper.Dancing
        if (wasAsleep && !isAsleep && reaction == null) reaction = Reaction.Hop to now
        wasAsleep = isAsleep

        // Schaut alle paar Sekunden in eine andere Richtung.
        val (targetX, targetY) = targets[((time / 2.9).toInt() * 5 + 3) % targets.size]
        val pull = min(passed * 7, 1.0).toFloat()
        lookX += (targetX - lookX) * pull
        lookY += (targetY - lookY) * pull
        pose.lookX = lookX
        pose.lookY = lookY
        pose.angle = lookX * 3
        pose.leaf = wave(time / 3.1) * 4
        pose.sway = wave(time / 2.3)

        if (isAsleep) {
            pose.isAsleep = true
            pose.angle = 5 + wave(time / 6) * 1.5f
            pose.scaleY = 1 + wave(time / 4.4) * 0.028f
            pose.scaleX = 1 - wave(time / 4.4) * 0.012f
            if (now > nextBit) {
                nextBit = now + 1.7
                flying += Flying(MascotArt.Bit.Sleep, now, 2.6, 760f, 250f, 60f, -95f, 10f, 1.5f, WHITE)
            }
            return pose
        }
        blink(pose, time)
        when (temper) {
            Temper.Cheerful -> {
                breathe(pose, time, 0.02f)
                fidget(pose, time)
            }
            Temper.Calm -> {
                breathe(pose, time, 0.014f)
                pose.angle += wave(time / 7) * 1.5f
            }
            Temper.Dancing -> dance(pose, time / 0.62, now, theme)
            Temper.Floating -> {
                pose.y = -56 + wave(time / 3.6) * 34
                pose.angle += wave(time / 5.3) * 5
                pose.leaf = wave(time / 1.9) * 7
            }
            Temper.Still -> Unit
        }
        react(pose, now)
        return pose
    }

    private fun dance(pose: Pose, beat: Double, now: Double, theme: AppTheme) {
        val up = abs(wave(beat / 2))
        pose.x = wave(beat / 4) * 44
        pose.y = -up * 58
        pose.angle += wave(beat / 4) * 13
        pose.scaleY = 1 - (1 - up) * 0.1f
        pose.scaleX = 1 + (1 - up) * 0.07f
        pose.leaf = wave(beat / 2) * 16
        pose.sway = wave(beat / 2)
        if (now <= nextBit) return
        nextBit = now + 0.95
        val side = if (Random.nextBoolean()) -1 else 1
        val color = (if (Random.nextBoolean()) theme.colors.accent else theme.colors.highlight).color.toArgb()
        flying += Flying(MascotArt.Bit.Note, now, 1.7, 512f + side * 380, 330f, side * 70f, -190f, side * 18f, 1.5f, color)
    }

    private fun breathe(pose: Pose, time: Double, depth: Float) {
        pose.scaleY = 1 + wave(time / 3.2) * depth
        pose.scaleX = 1 - wave(time / 3.2) * depth * 0.6f
    }

    private fun blink(pose: Pose, time: Double) {
        val (every, length) = 3.7 to 0.17
        val phase = time % every
        if (phase < length) pose.blink = wave(phase / length / 2)
        // Ab und zu zweimal kurz hintereinander.
        if ((time / every).toInt() % 3 == 1 && phase > 0.28 && phase < 0.28 + length) pose.blink = wave((phase - 0.28) / length / 2)
    }

    /** Kleine Einfälle zwischendurch. Welcher drankommt, ergibt sich aus der Zeit. */
    private fun fidget(pose: Pose, time: Double) {
        val every = 4.6
        val phase = time % every
        when ((((time / every).toLong() * 2654435761L and 0xFFFFFFFFL) shr 16) % 6) {
            0L -> hop(pose, phase / 0.75, 90f)
            1L -> {
                hop(pose, phase / 0.55, 60f)
                hop(pose, (phase - 0.55) / 0.6, 85f)
            }
            2L -> if (phase < 1) pose.angle += wave(phase * 3) * 7 * (1 - phase).toFloat()
            3L -> if (phase < 1.2) pose.leaf += wave(phase * 4) * 22 * (1 - phase / 1.2).toFloat()
            4L -> if (phase < 2) pose.angle += wave(phase / 4) * 9
        }
    }

    /** Ausholen, springen, federnd landen. */
    private fun hop(pose: Pose, part: Double, height: Float) {
        if (part < 0 || part > 1) return
        if (part < 0.2) squash(pose, wave(part / 0.2 / 2) * 0.13f)
        else if (part < 0.72) {
            val air = ((part - 0.2) / 0.52).toFloat()
            pose.y -= height * 4 * air * (1 - air)
            squash(pose, -0.09f * wave(air / 2.0))
            pose.leaf += (air - 0.5f) * 34
        } else {
            val landing = (part - 0.72) / 0.28
            squash(pose, wave(landing) * 0.09f * (1 - landing).toFloat() + wave(landing / 2) * 0.06f)
        }
    }

    private fun squash(pose: Pose, amount: Float) {
        pose.scaleY *= 1 - amount
        pose.scaleX *= 1 + amount * 0.75f
    }

    private fun react(pose: Pose, now: Double) {
        val (kind, begin) = reaction ?: return
        val part = (now - begin) / if (kind == Reaction.Nod) 0.45 else 0.95
        if (part >= 1) {
            reaction = null
            return
        }
        val fade = (1 - part).toFloat()
        when (kind) {
            Reaction.Nod -> hop(pose, part, 46f)
            Reaction.Hop -> hop(pose, part, 190f)
            Reaction.Love -> {
                hop(pose, part, 130f)
                pose.angle += wave(part * 2) * 9
            }
            Reaction.Party -> {
                hop(pose, part, 230f)
                pose.angle += wave(part * 3) * 12 * fade
            }
            Reaction.Wiggle -> pose.angle += wave(part * 5) * 15 * fade
            Reaction.Wave -> {
                hop(pose, part * 1.6, 80f)
                pose.angle += wave(part * 3) * 14 * fade
                pose.talk = abs(wave(now * 2.6))
            }
            Reaction.Spin -> {
                hop(pose, part, 170f)
                if (part > 0.2 && part < 0.72) {
                    // Um die eigene Mitte drehen, nicht um die Füße.
                    val way = (part - 0.2) / 0.52
                    val turn = way * way * (3 - 2 * way)
                    pose.angle += (turn * 360).toFloat()
                    pose.x -= 340 * wave(turn)
                    pose.y -= 340 - 340 * cos(turn * PI * 2).toFloat()
                }
            }
        }
    }

    private fun burst(kind: Reaction, now: Double, theme: AppTheme) {
        val (bit, count) = when (kind) {
            Reaction.Love -> MascotArt.Bit.Heart to 9
            Reaction.Party -> MascotArt.Bit.Dot to 16
            Reaction.Spin -> MascotArt.Bit.Star to 9
            else -> return
        }
        val (accent, highlight) = theme.colors.accent.color.toArgb() to theme.colors.highlight.color.toArgb()
        val colors = if (bit == MascotArt.Bit.Heart) listOf(0xFF4F8F, highlight) else listOf(accent, highlight, 0x5CE1E6, 0xFFD23F)
        for (index in 0 until count) {
            // Nach oben und zu den Seiten, nicht in den Boden.
            val angle = PI * (1.08 + 0.84 * (index + Random.nextDouble()) / count)
            val speed = Random.nextDouble(420.0, 840.0)
            flying += Flying(
                bit, now + Random.nextDouble(0.12, 0.22), Random.nextDouble(0.9, 1.4), 512f, 520f, (cos(angle) * speed).toFloat(), (sin(angle) * speed).toFloat(),
                Random.nextInt(-200, 200).toFloat(), 1 + Random.nextFloat() * 0.9f, colors[index % colors.size],
            )
        }
    }

    fun drawFlying(canvas: Canvas, art: MascotArt, now: Double) {
        for (bit in flying) {
            val age = (now - bit.start).toFloat()
            if (age < 0) continue
            val part = (age / bit.life).toFloat()
            // Herzen und Sterne fallen wieder, Noten und Schlafzeichen steigen einfach auf.
            val gravity = if (bit.bit == MascotArt.Bit.Note || bit.bit == MascotArt.Bit.Sleep) 0 else 640
            art.drawBit(
                canvas, bit.bit, bit.x + bit.speedX * age, bit.y + bit.speedY * age + gravity * age * age / 2, bit.spin * age, bit.scale * min(part * 6, 1f), bit.color,
                1 - part * part * part,
            )
        }
    }

    private companion object {
        val targets = listOf(0f to 0f, 0.8f to 0.1f, 0f to 0f, -0.8f to 0.2f, 0.3f to -0.7f, 0f to 0f, 0.7f to 0.6f, -0.5f to -0.4f)
    }
}

/** Die Figur oben links. Ein Druck bringt sie zum Lachen, langes Drücken führt zum Gestalten. */
@Composable
fun MascotCorner(size: Dp, onDesign: () -> Unit, modifier: Modifier = Modifier, isFocusable: Boolean = true) {
    val look = LocalMascot.current
    val cue = rememberMascotCue()
    var words by remember { mutableStateOf<String?>(null) }
    var shown by remember { mutableStateOf("") }
    var answer by remember { mutableIntStateOf(Random.nextInt(answers.size)) }
    fun say(text: String) {
        if (!look.talks) return
        shown = text
        words = text
    }
    LaunchedEffect(Unit) {
        delay(1200)
        cue.play(Reaction.Wave)
        say(greeting(look.shownName))
    }
    LaunchedEffect(words) {
        if (words == null) return@LaunchedEffect
        delay(3400)
        words = null
    }
    LaunchedEffect(look) { cue.play(Reaction.Party) }
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        val figure = @Composable { Mascot(size, cue = cue) }
        if (isFocusable) Pressable(
            onClick = {
                answer = (answer + 1) % answers.size
                cue.play(answers[answer])
                say((sayings + "Ich bin ${look.shownName}!").filter { it != shown }.random())
            },
            onLongClick = onDesign, label = "${look.shownName}, deine Figur", shape = rounded(20f),
        ) { figure() } else figure()
        AnimatedVisibility(
            words != null,
            enter = scaleIn(spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessMediumLow), 0.6f, TransformOrigin(0f, 0.5f)) + fadeIn(), exit = fadeOut(),
        ) { SpeechBubble(shown, Modifier.padding(start = 4.dp)) }
    }
}

private val answers = listOf(Reaction.Hop, Reaction.Spin, Reaction.Love, Reaction.Party, Reaction.Wiggle, Reaction.Wave)
private val sayings = listOf(
    "Was schauen wir heute?", "Popcorn bereit?", "Hihi, das kitzelt!", "Noch eine Folge?", "Drück mich noch mal!", "Heute mal ein Klassiker?", "Ich halte dir den Platz frei.",
    "Film ab!", "Licht aus, Ton an!", "Psst, gleich geht's los.", "Ich mag dich!", "Bereit, wenn du es bist.",
)

private fun greeting(name: String) = when (LocalTime.now().hour) {
    in 0..4 -> "So spät noch wach?"
    in 5..10 -> "Guten Morgen!"
    in 11..16 -> "Hallo, ich bin $name!"
    in 17..21 -> "Guten Abend!"
    else -> "Noch ein Film vor dem Schlafen?"
}

private object BubbleShape : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val unit = density.density
        val body = Path().apply {
            addRoundRect(RoundRect(11 * unit, 0f, size.width, size.height, CornerRadius(16 * unit)))
        }
        val tip = Path().apply {
            moveTo(13 * unit, size.height / 2 - 6 * unit)
            lineTo(0f, size.height / 2 + 3 * unit)
            lineTo(13 * unit, size.height / 2 + 7 * unit)
            close()
        }
        return Outline.Generic(Path().apply { op(body, tip, PathOperation.Union) })
    }
}

/** Weiße Sprechblase, deren Spitze nach links zur Figur zeigt. */
@Composable
fun SpeechBubble(text: String, modifier: Modifier = Modifier) = Words(
    text, modifier.background(Color.White, BubbleShape).border(2.5.dp, Rgb.Ink, BubbleShape).padding(start = 26.dp, end = 16.dp, top = 10.dp, bottom = 10.dp), size = 14.5.sp,
    weight = FontWeight.ExtraBold, color = Rgb.Ink,
)

/** Die Figur tanzt, solange eine Seite lädt. */
@Composable
fun BusyMascot(modifier: Modifier = Modifier) = Column(modifier, Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
    Mascot(if (LocalIsTv.current) 130.dp else 96.dp, temper = Temper.Dancing)
    BusyRing(26.dp)
}
