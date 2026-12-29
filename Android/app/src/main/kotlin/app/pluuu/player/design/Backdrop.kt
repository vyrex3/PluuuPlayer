package app.pluuu.player.design

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.PathParser
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

internal const val WHITE = 0xFFFFFFFF.toInt()
internal fun Int.alpha(opacity: Float): Int = (this and 0xFFFFFF) or ((opacity.coerceIn(0f, 1f) * 255).toInt() shl 24)

/** Läuft mit, solange [isRunning]. Gelesen wird die Zeit nur beim Zeichnen, die Oberfläche baut sich dafür nicht neu auf. */
@Composable
internal fun rememberClock(isRunning: Boolean, framesPerSecond: Int): () -> Double {
    // Dieselbe Uhr wie bei withFrameNanos. Mit 0 begonnen, hielte sich die Figur für seit Stunden unbeachtet und schliefe sofort ein.
    var now by remember { mutableLongStateOf(System.nanoTime()) }
    LaunchedEffect(isRunning, framesPerSecond) {
        if (!isRunning) return@LaunchedEffect
        // Dazwischen schlafen, statt bei jedem Bild des Geräts nachzusehen. Sonst arbeitet Android 60-mal in der Sekunde für nichts.
        while (true) {
            withFrameNanos { now = it }
            delay(1000L / framesPerSecond - 5)
        }
    }
    return remember { { now / 1e9 } }
}

/** Schwache Geräte zeichnen den bewegten Hintergrund seltener. */
internal object BackdropPace {
    var isSaving = false
}

/** Hintergrund ganzer Seiten: Farbe, Muster und Bewegung. */
@Composable
fun Backdrop(theme: AppTheme, isStill: Boolean, modifier: Modifier = Modifier) {
    val clock = rememberClock(!isStill && theme.activeMotion != Motion.Off, if (BackdropPace.isSaving) 15 else if (LocalIsTv.current) 24 else 30)
    Spacer(
        modifier.fillMaxSize().drawWithCache {
            // Farbe und Muster einmal als Bild. Tausende Punkte bei jedem Bild neu zu zeichnen wäre zu teuer.
            val area = Size(size.width / density, size.height / density)
            val still = if (area.width < 1 || area.height < 1) null else PatternArt.still(area, theme, density)
            val motion = if (theme.activeMotion == Motion.Off || still == null) null else MotionArt(theme, theme.activeMotion, area, density)
            onDrawBehind {
                drawIntoCanvas {
                    val canvas = it.nativeCanvas
                    if (still != null) canvas.drawBitmap(still, null, RectF(0f, 0f, size.width, size.height), smooth)
                    if (motion != null) {
                        canvas.save()
                        canvas.scale(density, density)
                        motion.draw(canvas, clock())
                        canvas.restore()
                    }
                }
            }
        },
    )
}

private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)

/** Zeichnungen für die Muster im Hintergrund, übernommen aus PatternArt.swift. Alle Maße in dp. */
internal object PatternArt {
    fun still(size: Size, theme: AppTheme, scale: Float): Bitmap {
        val bitmap = Bitmap.createBitmap(ceil(size.width * scale).toInt(), ceil(size.height * scale).toInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(theme.colors.background.color.toArgb())
        canvas.scale(scale, scale)
        if (!theme.activeMotion.replaces(theme.pattern)) draw(canvas, size, theme)
        return bitmap
    }

    private fun draw(canvas: Canvas, size: Size, theme: AppTheme) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        fun fill(path: Path, color: Int, opacity: Float) {
            paint.style = Paint.Style.FILL
            paint.color = color.alpha(opacity)
            canvas.drawPath(path, paint)
        }
        fun stroke(path: Path, color: Int, opacity: Float, width: Float) {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = width
            paint.color = color.alpha(opacity)
            canvas.drawPath(path, paint)
        }
        val colors = theme.colors
        val (text, accent, highlight) = Triple(colors.background.text.toArgb(), colors.accent.color.toArgb(), colors.highlight.color.toArgb())
        when (theme.pattern) {
            Pattern.Dots -> fill(dots(size), text, 0.09f)
            Pattern.Stripes -> fill(stripes(size), text, 0.09f)
            Pattern.SpeedLines -> fill(speedLines(size), text, 0.09f)
            Pattern.Petals -> fill(petals(size), highlight, 0.16f)
            Pattern.Grid -> {
                stroke(gridRows(size, 0f), accent, 0.35f, 1f)
                stroke(gridColumns(size), accent, 0.35f, 1f)
            }
            Pattern.Webs -> stroke(webs(size), text, 0.13f, 1.2f)
            Pattern.Paper -> {
                val lines = Path()
                var y = 60f
                while (y <= size.height) {
                    lines.moveTo(0f, y)
                    lines.lineTo(size.width, y)
                    y += 30
                }
                stroke(lines, accent, 0.16f, 1f)
                paint.style = Paint.Style.FILL
                paint.color = 0xFF0000.alpha(0.3f)
                canvas.drawRect(30f, 0f, 31.5f, size.height, paint)
            }
            Pattern.Circuit -> stroke(circuit(size), highlight, 0.22f, 1.5f)
            Pattern.Stars -> for (layer in 0..2) fill(stars(size, layer), WHITE, 0.25f + 0.3f * layer)
            Pattern.Sprinkles -> {
                paint.strokeCap = Paint.Cap.ROUND
                listOf(accent, highlight, 0xFFD23F).forEachIndexed { layer, color -> stroke(sprinkles(size, layer), color, 0.35f, 6f) }
            }
            Pattern.Glow -> glow(canvas, size, size.width / 2, 0f, max(620f, size.width * 0.45f), accent, 0.28f)
            Pattern.Blobs -> {
                glow(canvas, size, 0f, 0f, max(420f, size.width * 0.4f), accent, 0.5f)
                glow(canvas, size, size.width, size.height / 2, max(380f, size.width * 0.36f), highlight, 0.45f)
                glow(canvas, size, 0f, size.height, max(460f, size.width * 0.42f), colors.surface.color.toArgb(), 1f)
            }
            Pattern.None -> Unit
        }
    }

    private fun glow(canvas: Canvas, size: Size, x: Float, y: Float, radius: Float, color: Int, opacity: Float) {
        val paint = Paint(Paint.DITHER_FLAG)
        paint.shader = RadialGradient(x, y, radius, color.alpha(opacity), color.alpha(0f), Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, size.width, size.height, paint)
    }

    private fun stars(size: Size, layer: Int) = Path().apply {
        for (index in 0 until 120 / (layer + 1)) {
            val seed = index * 3 + layer * 500
            addCircle(size.width * noise(seed), size.height * noise(seed + 1), 0.8f + layer * 0.8f * (0.5f + noise(seed + 2)), Path.Direction.CW)
        }
    }

    private fun sprinkles(size: Size, layer: Int) = Path().apply {
        for (index in 0 until 36) {
            val seed = index * 3 + layer * 300
            val (x, y, angle) = Triple(size.width * noise(seed), size.height * noise(seed + 1), PI.toFloat() * 2 * noise(seed + 2))
            moveTo(x, y)
            lineTo(x + cos(angle) * 14, y + sin(angle) * 14)
        }
    }

    /** Spinnennetze in zwei gegenüberliegenden Ecken. */
    private fun webs(size: Size) = Path().apply {
        for ((x, y, start) in listOf(Triple(size.width, 0f, PI / 2), Triple(0f, size.height, -PI / 2))) {
            val reach = min(size.width, size.height) * 0.75f
            fun at(spoke: Float, distance: Float): Pair<Float, Float> {
                val angle = start + spoke / 5 * PI / 2
                return x + (cos(angle) * distance).toFloat() to y + (sin(angle) * distance).toFloat()
            }
            for (spoke in 0..5) {
                moveTo(x, y)
                at(spoke.toFloat(), reach).let { lineTo(it.first, it.second) }
            }
            for (ring in 1..6) {
                val distance = reach * ring / 6.5f
                at(0f, distance).let { moveTo(it.first, it.second) }
                for (spoke in 1..5) {
                    val (control, end) = at(spoke - 0.5f, distance * 0.88f) to at(spoke.toFloat(), distance)
                    quadTo(control.first, control.second, end.first, end.second)
                }
            }
        }
    }

    private fun circuit(size: Size) = Path().apply {
        for (trace in circuitTraces(size)) {
            trace.forEachIndexed { index, (x, y) -> if (index == 0) moveTo(x, y) else lineTo(x, y) }
            addCircle(trace[0].first, trace[0].second, 3f, Path.Direction.CW)
        }
    }

    /** Die einzelnen Leiterbahnen. An ihnen laufen im animierten Hintergrund Lichtpunkte entlang. */
    fun circuitTraces(size: Size): List<List<Pair<Float, Float>>> = List(40) { index ->
        val seed = index * 4
        val (x, y) = size.width * noise(seed) to size.height * noise(seed + 1)
        val direction = if (index % 2 == 0) 1 else -1
        val second = x + direction * (30 + 50 * noise(seed + 2))
        val third = second + direction * 18
        listOf(x to y, second to y, third to y + 18, third + direction * (30 + 60 * noise(seed + 3)) to y + 18)
    }

    fun petal(length: Float) = Path().apply {
        moveTo(0f, -length)
        quadTo(length, 0f, 0f, length)
        quadTo(-length * 0.7f, 0f, 0f, -length)
    }

    private fun petals(size: Size) = Path().apply {
        for (index in 0 until 50) {
            val place = Matrix()
            place.setRotate(360 * noise(index * 4 + 3))
            place.postTranslate(size.width * noise(index * 4 + 1), size.height * noise(index * 4 + 2))
            addPath(petal(10 + 16 * noise(index * 4)), place)
        }
    }

    /** Bewegungslinien, die auf einen Punkt zulaufen. */
    private fun speedLines(size: Size) = Path().apply {
        val (x, y, reach) = Triple(size.width * 0.72f, size.height * 0.2f, size.width + size.height)
        for (index in 0 until 70) {
            val angle = index / 70f * PI.toFloat() * 2 + 0.05f * noise(index)
            val width = 0.006f + 0.022f * noise(index + 100)
            val start = 90 + 150 * noise(index + 200)
            moveTo(x + cos(angle) * start, y + sin(angle) * start)
            lineTo(x + cos(angle - width) * reach, y + sin(angle - width) * reach)
            lineTo(x + cos(angle + width) * reach, y + sin(angle + width) * reach)
            close()
        }
    }

    /**
     * Querlinien eines Gitters in Fluchtperspektive wie in alten Videospielen. Wächst [phase] von 0 auf 1,
     * rückt jede Linie genau auf den Platz der nächsten.
     */
    fun gridRows(size: Size, phase: Float) = Path().apply {
        val horizon = size.height * 0.55f
        for (index in 0..14) {
            val y = horizon + (size.height - horizon) * ((index + phase) / 14).pow(2)
            moveTo(0f, y)
            lineTo(size.width, y)
        }
    }

    fun gridColumns(size: Size) = Path().apply {
        for (index in -14..14) {
            moveTo(size.width / 2 + index * size.width * 0.05f, size.height * 0.55f)
            lineTo(size.width / 2 + index * size.width * 0.3f, size.height)
        }
    }

    /** Rasterpunkte wie im gedruckten Comic, nach unten hin größer. */
    private fun dots(size: Size) = Path().apply {
        val step = 28f
        for (row in 0..(size.height / (step / 2)).toInt()) {
            val y = row * step / 2
            var x = if (row % 2 == 0) 0f else step / 2
            while (x <= size.width + step) {
                addCircle(x, y, 1.5f + 5 * y / max(size.height, 1f), Path.Direction.CW)
                x += step
            }
        }
    }

    fun stripes(size: Size) = Path().apply {
        val width = 26f
        var x = -size.height
        while (x <= size.width) {
            moveTo(x, size.height)
            lineTo(x + size.height, 0f)
            lineTo(x + size.height + width, 0f)
            lineTo(x + width, size.height)
            close()
            x += width * 2
        }
    }
}

/** Bewegte Hintergründe, übernommen aus BackdropMotion.swift. Jedes Teil ergibt sich allein aus der Zeit. Alle Maße in dp. */
private class MotionArt(theme: AppTheme, motion: Motion, private val size: Size, private val scale: Float) {
    private enum class Move { Fall, Rise, Fly, Twinkle }

    private class Part(
        val image: Bitmap, val width: Float, val height: Float, val x: Float, val y: Float, val opacity: Float, val move: Move, val seconds: Double, val phase: Double,
        val margin: Float, val sway: Float, val swayPhase: Double, val turns: Float, val wobbles: Boolean, val flaps: Boolean, val isRight: Boolean,
    )

    private val speed = theme.motionSpeed.factor
    private val amount = theme.motionAmount.factor
    private val parts = mutableListOf<Part>()
    private val layers = mutableListOf<(Canvas, Double) -> Unit>()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val target = RectF()

    init {
        val colors = theme.colors
        val (accent, highlight, ink) = Triple(colors.accent.color.toArgb(), colors.highlight.color.toArgb(), colors.background.text.toArgb())
        when (motion) {
            Motion.Stars -> {
                scatter(listOf(star(WHITE), star(highlight)), 34, 0.35f..1f, 0.9f, 3f..7f, Move.Twinkle)
                for (index in 0 until ceil(2 * amount).toInt()) shootingStar(index)
            }
            Motion.Petals -> scatter(listOf(petal(highlight), petal(accent)), 22, 0.45f..1f, 0.4f, 11f..20f, Move.Fall, sway = 46f, spins = true)
            Motion.Confetti ->
                scatter(listOf(sprinkle(accent), sprinkle(highlight), sprinkle(0xFFFFD23F.toInt())), 28, 0.6f..1f, 0.5f, 9f..17f, Move.Fall, sway = 18f, spins = true)
            Motion.Bubbles -> scatter(listOf(bubble(ink)), 18, 0.25f..1f, 0.24f, 12f..24f, Move.Rise, sway = 22f)
            Motion.Snow -> scatter(listOf(glow(WHITE)), 46, 0.12f..0.4f, 0.8f, 9f..20f, Move.Fall, sway = 26f)
            Motion.Embers -> scatter(listOf(glow(accent), glow(highlight)), 34, 0.12f..0.42f, 0.8f, 6f..13f, Move.Rise, sway = 30f)
            Motion.Bats -> {
                scatter(listOf(glow(accent)), 12, 0.1f..0.25f, 0.6f, 9f..16f, Move.Rise, sway = 24f)
                scatter(listOf(bat(ink)), 6, 0.35f..0.8f, 0.4f, 10f..18f, Move.Fly, flaps = true)
            }
            Motion.Doodles -> scatter(doodles(listOf(accent, 0xFFE5383B.toInt(), ink)), 14, 0.5f..1f, 0.38f, 6f..11f, Move.Twinkle, wobbles = true)
            Motion.Data -> dataStream(accent, highlight)
            Motion.Grid -> {
                neonGrid(accent)
                scatter(listOf(star(WHITE)), 18, 0.3f..0.7f, 0.5f, 3f..7f, Move.Twinkle, height = 0.5f)
            }
            // Bei Stilen ohne Muster bleibt auch die Bewegung zurückhaltend.
            Motion.Clouds -> clouds(listOf(accent, highlight, colors.surface.color.toArgb(), accent), if (theme.pattern == Pattern.None) 0.24f else 0.5f)
            Motion.Stripes -> stripesMove(ink)
            Motion.SpeedLines -> speedLines(ink)
            Motion.Spotlight -> {
                spotlights(accent)
                scatter(listOf(glow(accent)), 20, 0.08f..0.2f, 0.55f, 7f..13f, Move.Twinkle)
            }
            Motion.Auto, Motion.Off -> Unit
        }
    }

    fun draw(canvas: Canvas, time: Double) {
        for (layer in layers) layer(canvas, time)
        for (part in parts) draw(canvas, part, time)
    }

    // Zeit

    private fun loop(time: Double, seconds: Double, phase: Double): Float {
        val value = time / seconds + phase
        return (value - floor(value)).toFloat()
    }

    /** Pendelt zwischen -1 und 1. Ein Schwung hin und zurück dauert zweimal [seconds]. */
    private fun swing(time: Double, seconds: Double, phase: Double): Float = sin(PI * 2 * (time / (seconds * 2) + phase)).toFloat()

    /** Wert zwischen Stützpunkten: Zeitpunkt zu Wert. */
    private fun keyframes(phase: Float, vararg frames: Pair<Float, Float>): Float {
        for (index in 1 until frames.size) {
            val (from, to) = frames[index - 1] to frames[index]
            if (phase <= to.first) return from.second + (to.second - from.second) * (phase - from.first) / max(to.first - from.first, 1e-6f)
        }
        return frames.last().second
    }

    // Viele kleine Teile

    private fun scatter(
        images: List<Bitmap>, count: Int, sizes: ClosedFloatingPointRange<Float>, opacity: Float, seconds: ClosedFloatingPointRange<Float>, move: Move,
        sway: Float = 0f, spins: Boolean = false, flaps: Boolean = false, wobbles: Boolean = false, height: Float = 1f,
    ) {
        // Ein Tablet bekommt mehr Teile als ein Handy, aber nie so viele, dass es ruckelt.
        val area = (size.width * size.height / (390 * 844)).coerceIn(0.4f, 1.8f)
        for (index in 0 until min((count * amount * area).toInt(), 80)) {
            fun random(slot: Int) = noise(index * 11 + slot + 40)
            fun ClosedFloatingPointRange<Float>.at(slot: Int) = start + (endInclusive - start) * random(slot)
            val image = images[index % images.size]
            val factor = sizes.at(1)
            val (width, tall) = image.width / scale * factor to image.height / scale * factor
            parts += Part(
                image, width, tall, size.width * random(2), size.height * random(3) * height, opacity * (0.5f + 0.5f * random(4)), move, (seconds.at(5) / speed).toDouble(),
                random(6).toDouble(), tall + 20, sway * (0.5f + random(7)), random(8).toDouble(), if (!spins) 0f else if (index % 2 == 0) 360f else -360f, wobbles, flaps,
                index % 2 == 0,
            )
        }
    }

    private fun draw(canvas: Canvas, part: Part, time: Double) {
        var (x, y) = part.x to part.y
        var (opacity, angle, stretch) = Triple(part.opacity, 0f, 1f)
        val phase = loop(time, part.seconds, part.phase)
        when (part.move) {
            Move.Fall -> y = -part.margin + (size.height + 2 * part.margin) * phase
            Move.Rise -> y = size.height + part.margin - (size.height + 2 * part.margin) * phase
            Move.Fly -> {
                val edge = part.width + 20
                x = if (part.isRight) -edge + (size.width + 2 * edge) * phase else size.width + edge - (size.width + 2 * edge) * phase
                y += 30 * swing(time, part.seconds / 4, part.phase)
            }
            Move.Twinkle -> opacity *= keyframes(phase, 0f to 0f, 0.25f to 1f, 0.5f to 0.65f, 0.75f to 1f, 1f to 0f)
        }
        if (part.sway > 0) x += part.sway * swing(time, part.seconds / 3, part.swayPhase)
        if (part.turns != 0f) angle = part.turns * loop(time, part.seconds * 0.6, part.phase)
        if (part.wobbles) angle += 14.3f * swing(time, part.seconds / 5, part.phase)
        if (part.flaps) stretch = 0.65f + 0.4f * swing(time, 0.22, part.phase)
        canvas.save()
        canvas.translate(x, y)
        if (angle != 0f) canvas.rotate(angle)
        if (stretch != 1f) canvas.scale(1f, stretch)
        image(canvas, part.image, part.width, part.height, opacity)
        canvas.restore()
    }

    private fun image(canvas: Canvas, image: Bitmap, width: Float, height: Float, opacity: Float) {
        paint.color = WHITE.alpha(opacity)
        target.set(-width / 2, -height / 2, width / 2, height / 2)
        canvas.drawBitmap(image, null, target, paint)
    }

    private fun shootingStar(index: Int) {
        val angle = PI * 0.2
        val (startX, startY) = size.width * noise(index * 5 + 900) * 0.6f to size.height * noise(index * 5 + 901) * 0.45f
        val reach = max(size.width, 500f) * 0.8f
        val (seconds, phase) = ((9 + 6 * noise(index + 910)) / speed).toDouble() to noise(index + 920).toDouble()
        val trail = Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = LinearGradient(-65f, 0f, 65f, 0f, WHITE.alpha(0f), WHITE, Shader.TileMode.CLAMP) }
        layers += { canvas, time ->
            // Fliegt kurz und wartet dann, bis sie wieder an der Reihe ist.
            val now = loop(time, seconds, phase)
            val opacity = keyframes(now, 0f to 0f, 0.04f to 0.9f, 0.1f to 0f, 1f to 0f)
            if (opacity > 0) {
                canvas.save()
                canvas.translate(startX + (cos(angle) * reach * now * 10).toFloat(), startY + (sin(angle) * reach * now * 10).toFloat())
                canvas.rotate(36f)
                trail.alpha = (opacity * 255).toInt()
                canvas.drawRoundRect(-65f, -1f, 65f, 1f, 1f, 1f, trail)
                canvas.restore()
            }
        }
    }

    // Große Formen

    /** Lichtpunkte, die an den Leiterbahnen entlanglaufen. */
    private fun dataStream(first: Int, second: Int) {
        val traces = PatternArt.circuitTraces(size)
        val images = listOf(glow(first), glow(second))
        for (index in 0 until min((28 * amount).toInt(), traces.size * 2)) {
            val trace = traces[index * 7 % traces.size]
            val lengths = trace.zipWithNext { a, b -> hypot(b.first - a.first, b.second - a.second) }
            val total = lengths.sum()
            val (seconds, phase) = ((2.6f + 3 * noise(index + 50)) / speed).toDouble() to noise(index + 80).toDouble()
            layers += { canvas, time ->
                val now = loop(time, seconds, phase)
                var rest = now * total
                var leg = 0
                while (leg < lengths.size - 1 && rest > lengths[leg]) rest -= lengths[leg++]
                val part = rest / lengths[leg]
                val (from, to) = trace[leg] to trace[leg + 1]
                canvas.save()
                canvas.translate(from.first + (to.first - from.first) * part, from.second + (to.second - from.second) * part)
                image(canvas, images[index % 2], 18f, 18f, keyframes(now, 0f to 0f, 0.15f to 1f, 0.8f to 1f, 1f to 0f))
                canvas.restore()
            }
        }
    }

    private fun line(color: Int, opacity: Float, width: Float) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = width
        strokeCap = Paint.Cap.ROUND
        this.color = color.alpha(opacity)
    }

    private fun neonGrid(color: Int) {
        val columns = PatternArt.gridColumns(size)
        val pen = line(color, 0.4f, 1.2f)
        layers += { canvas, time ->
            canvas.drawPath(columns, pen)
            canvas.drawPath(PatternArt.gridRows(size, loop(time, 1.4 / speed, 0.0)), pen)
        }
    }

    private fun clouds(colors: List<Int>, opacity: Float) {
        val radius = max(size.width, size.height) * 0.95f / 2
        for (index in 0 until if (amount < 1) 2 else if (amount > 1) 4 else 3) {
            val cloud = Paint(Paint.DITHER_FLAG).apply {
                shader = RadialGradient(0f, 0f, radius, colors[index].alpha(opacity), colors[index].alpha(0f), Shader.TileMode.CLAMP)
            }
            fun stop(step: Int) = size.width * noise(index * 9 + step % 3 * 2 + 300) to size.height * noise(index * 9 + step % 3 * 2 + 301)
            fun curve(a: Float, b: Float, c: Float, d: Float, t: Float) =
                0.5f * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t)
            layers += { canvas, time ->
                val way = loop(time, ((26 + 8 * index) / speed).toDouble(), noise(index + 330).toDouble()) * 3
                val leg = way.toInt()
                val points = listOf(stop(leg + 2), stop(leg), stop(leg + 1), stop(leg + 2))
                canvas.save()
                canvas.translate(
                    curve(points[0].first, points[1].first, points[2].first, points[3].first, way - leg),
                    curve(points[0].second, points[1].second, points[2].second, points[3].second, way - leg),
                )
                val grow = 1 + 0.18f * swing(time, (7 / speed).toDouble(), noise(index + 340).toDouble())
                canvas.scale(grow, grow)
                canvas.drawCircle(0f, 0f, radius, cloud)
                canvas.restore()
            }
        }
    }

    private fun stripesMove(color: Int) {
        // Breiter als der Bildschirm und um genau einen Streifen verschoben, so sieht man keinen Übergang.
        val period = 52f
        val path = PatternArt.stripes(Size(size.width + period * 2, size.height))
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color.alpha(0.09f) }
        layers += { canvas, time ->
            canvas.save()
            canvas.translate(period * (loop(time, (5 / speed).toDouble(), 0.0) - 1), 0f)
            canvas.drawPath(path, fill)
            canvas.restore()
        }
    }

    /** Striche, die wie im Manga aus der Mitte herausschießen. */
    private fun speedLines(color: Int) {
        val (x, y, reach) = Triple(size.width * 0.72f, size.height * 0.2f, size.width + size.height)
        val pen = line(color, 0.2f, 1f)
        for (index in 0 until (26 * amount).toInt()) {
            val angle = PI.toFloat() * 2 * noise(index * 3 + 500)
            val width = 1.5f + 3 * noise(index * 3 + 501)
            val (seconds, phase) = ((1.6f + 2.2f * noise(index * 3 + 502)) / speed).toDouble() to noise(index + 560).toDouble()
            fun at(part: Float) = 90 + (reach - 90) * part
            layers += { canvas, time ->
                val now = loop(time, seconds, phase)
                val head = at(keyframes(now, 0f to 0f, 0.45f to 1f, 1f to 1f))
                val tail = at(keyframes(now, 0f to 0f, 0.12f to 0f, 0.55f to 1f, 1f to 1f))
                if (tail < head) {
                    pen.strokeWidth = width
                    canvas.drawLine(x + cos(angle) * tail, y + sin(angle) * tail, x + cos(angle) * head, y + sin(angle) * head, pen)
                }
            }
        }
    }

    private fun spotlights(color: Int) {
        val (reach, half) = size.height * 1.25f to size.width * 0.75f / 2
        val count = if (amount > 1) 3 else 2
        val beam = Paint(Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG).apply {
            shader = LinearGradient(0f, 0f, 0f, reach, color.alpha(0.26f), color.alpha(0f), Shader.TileMode.CLAMP)
        }
        val cone = Path().apply {
            moveTo(-14f, 0f)
            lineTo(14f, 0f)
            lineTo(half, reach)
            lineTo(-half, reach)
            close()
        }
        for (index in 0 until count) layers += { canvas, time ->
            canvas.save()
            // Dreht sich um die Lampe oben.
            canvas.translate(size.width * (0.2f + 0.6f * index / (count - 1)), -40f)
            canvas.rotate(18.3f * swing(time, ((7 + 2 * index) / speed).toDouble(), index * 0.45))
            canvas.drawPath(cone, beam)
            canvas.restore()
        }
    }

    // Bilder der Teile

    private fun picture(width: Int, height: Int, draw: (Canvas, Paint) -> Unit): Bitmap {
        val bitmap = Bitmap.createBitmap(ceil(width * scale).toInt(), ceil(height * scale).toInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.scale(scale, scale)
        draw(canvas, Paint(Paint.ANTI_ALIAS_FLAG))
        return bitmap
    }

    private fun filled(width: Int, height: Int, color: Int, path: Path) = picture(width, height) { canvas, paint ->
        paint.color = color
        canvas.drawPath(path, paint)
    }

    private fun glow(color: Int) = picture(40, 40) { canvas, paint ->
        paint.shader = RadialGradient(20f, 20f, 20f, intArrayOf(WHITE, color, color.alpha(0f)), floatArrayOf(0f, 0.35f, 1f), Shader.TileMode.CLAMP)
        canvas.drawCircle(20f, 20f, 20f, paint)
    }

    private fun star(color: Int) = filled(26, 26, color, Shapes.burst(RectF(1f, 1f, 25f, 25f), 4, 0.22f))
    private fun petal(color: Int) = filled(34, 56, color, PatternArt.petal(26f).apply { offset(14f, 28f) })
    private fun sprinkle(color: Int) = filled(8, 24, color, Path().apply { addRoundRect(1f, 1f, 7f, 23f, 3f, 3f, Path.Direction.CW) })
    private fun bat(color: Int) = filled(
        100, 48, color, PathParser.createPathFromPathData("M50 14L55 6L58 16Q76 2 98 8Q84 16 82 32Q74 24 66 34Q56 32 50 46Q44 32 34 34Q26 24 18 32Q16 16 2 8Q24 2 42 16L45 6Z"),
    )

    private fun bubble(color: Int) = picture(84, 84) { canvas, paint ->
        paint.color = color.alpha(0.25f)
        canvas.drawCircle(42f, 42f, 38f, paint)
        paint.color = color
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 4f
        canvas.drawCircle(42f, 42f, 38f, paint)
        paint.strokeWidth = 6f
        paint.strokeCap = Paint.Cap.ROUND
        canvas.drawArc(16f, 16f, 68f, 68f, 189f, 63f, false, paint)
    }

    /** Stern, Herz, Spirale und Zickzack wie mit dem Stift gezeichnet. */
    private fun doodles(colors: List<Int>): List<Bitmap> {
        fun line(count: Int, at: (Int) -> Pair<Float, Float>) = Path().apply {
            for (step in 0 until count) at(step).let { (x, y) -> if (step == 0) moveTo(x, y) else lineTo(x, y) }
        }
        val spiral = line(61) { step ->
            val (angle, radius) = step / 60f * PI.toFloat() * 5 to 2 + step / 60f * 20
            28 + cos(angle) * radius to 28 + sin(angle) * radius
        }
        val zigzag = line(7) { 4f + it * 8 to if (it % 2 == 0) 20f else 36f }
        val heart = PathParser.createPathFromPathData("M28 48C-6 26 14 0 28 18C42 0 62 26 28 48")
        return listOf(Shapes.burst(RectF(6f, 6f, 50f, 50f), 5, 0.45f), heart, spiral, zigzag).mapIndexed { index, path ->
            picture(56, 56) { canvas, paint ->
                paint.color = colors[index % colors.size]
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = 2.6f
                paint.strokeCap = Paint.Cap.ROUND
                paint.strokeJoin = Paint.Join.ROUND
                canvas.drawPath(path, paint)
            }
        }
    }
}
