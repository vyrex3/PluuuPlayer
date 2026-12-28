package app.pluuu.player.design

import android.graphics.Path
import android.graphics.RectF
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asComposePath
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.min
import kotlin.math.sin

/** Immer dieselben „zufälligen" Zahlen zwischen 0 und 1, damit nichts flackert. */
fun noise(index: Int): Float {
    val value = sin(index * 12.9898) * 43758.5453
    return (value - floor(value)).toFloat()
}

/** Die Formen der Stile, übernommen aus Shapes.swift. [unit] ist die Zahl der Bildpunkte je dp. */
object Shapes {
    private fun polygon(vararg points: Pair<Float, Float>) = Path().apply {
        points.forEachIndexed { index, (x, y) -> if (index == 0) moveTo(x, y) else lineTo(x, y) }
        close()
    }

    /** Parallelogramm, wie bei Einblendungen in Anime. */
    fun slanted(rect: RectF): Path {
        val slant = min(rect.height() * 0.32f, rect.width() / 4)
        return polygon(rect.left + slant to rect.top, rect.right to rect.top, rect.right - slant to rect.bottom, rect.left to rect.bottom)
    }

    /** Rechteck mit zwei abgeschnittenen Ecken. */
    fun cutCorner(rect: RectF, wanted: Float): Path {
        val cut = min(wanted, min(rect.width(), rect.height()) / 3)
        return polygon(
            rect.left + cut to rect.top, rect.right to rect.top, rect.right to rect.bottom - cut, rect.right - cut to rect.bottom, rect.left to rect.bottom, rect.left to rect.top + cut,
        )
    }

    /** Von Hand gezeichnetes Rechteck mit leicht krummen Linien. */
    fun wobbly(rect: RectF, unit: Float): Path {
        val wobble = min(rect.width(), rect.height()) * 0.03f + 1.5f * unit
        fun at(x: Float, y: Float, seed: Int) =
            (x + (noise(seed) - 0.5f) * wobble * 2).coerceIn(rect.left, rect.right) to (y + (noise(seed + 50) - 0.5f) * wobble * 2).coerceIn(rect.top, rect.bottom)
        val corners = listOf(
            at(rect.left + wobble, rect.top + wobble, 1), at(rect.right - wobble, rect.top + wobble, 2), at(rect.right - wobble, rect.bottom - wobble, 3),
            at(rect.left + wobble, rect.bottom - wobble, 4),
        )
        return Path().apply {
            moveTo(corners[0].first, corners[0].second)
            for (index in 0..3) {
                val (start, end) = corners[index] to corners[(index + 1) % 4]
                val control = at((start.first + end.first) / 2, (start.second + end.second) / 2, index + 9)
                quadTo(control.first, control.second, end.first, end.second)
            }
            close()
        }
    }

    /** Abgerundetes Rechteck, dessen Unterkante wie Schleim herunterläuft. */
    fun drip(rect: RectF, unit: Float): Path {
        val radius = min(12 * unit, min(rect.width(), rect.height()) / 4)
        val depth = min(12 * unit, rect.height() * 0.12f)
        val count = maxOf((rect.width() / (26 * unit)).toInt(), 2)
        val step = rect.width() / count
        val floor = rect.bottom - depth
        return Path().apply {
            moveTo(rect.left, floor)
            lineTo(rect.left, rect.top + radius)
            quadTo(rect.left, rect.top, rect.left + radius, rect.top)
            lineTo(rect.right - radius, rect.top)
            quadTo(rect.right, rect.top, rect.right, rect.top + radius)
            lineTo(rect.right, floor)
            for (index in 0 until count) {
                val start = rect.right - index * step
                val drop = floor + depth * (0.65f + 0.65f * noise(index + 3))
                cubicTo(start - step * 0.2f, drop, start - step * 0.8f, drop, start - step, floor)
            }
            close()
        }
    }

    /** Stern mit vielen Zacken. [depth] nah 1: flache Wellen, klein: spitze Zacken. */
    fun burst(rect: RectF, points: Int, depth: Float, isRound: Boolean = false): Path {
        val outer = min(rect.width(), rect.height()) / 2
        fun at(index: Int, scale: Float): Pair<Float, Float> {
            val angle = index / (points * 2.0) * PI * 2 - PI / 2
            return rect.centerX() + (cos(angle) * outer * scale).toFloat() to rect.centerY() + (sin(angle) * outer * scale).toFloat()
        }
        if (!isRound) return polygon(*Array(points * 2) { at(it, if (it % 2 == 0) 1f else depth) })
        return Path().apply {
            at(-1, depth).let { (x, y) -> moveTo(x, y) }
            for (index in 0 until points) {
                val (control, end) = at(index * 2, 1.12f) to at(index * 2 + 1, depth)
                quadTo(control.first, control.second, end.first, end.second)
            }
            close()
        }
    }

    fun hexagon(rect: RectF): Path {
        val side = rect.width() / 4
        return polygon(
            rect.left to rect.centerY(), rect.left + side to rect.top, rect.right - side to rect.top, rect.right to rect.centerY(), rect.right - side to rect.bottom,
            rect.left + side to rect.bottom,
        )
    }
}

private class PathShape(private val make: (RectF, Float) -> Path) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density) =
        Outline.Generic(make(RectF(0f, 0f, size.width, size.height), density.density).asComposePath())
}

private class RoundShape(private val radius: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val corner = min(radius * density.density, min(size.width, size.height) / 2)
        return if (corner <= 0) Outline.Rectangle(Rect(0f, 0f, size.width, size.height))
        else Outline.Rounded(RoundRect(0f, 0f, size.width, size.height, CornerRadius(corner)))
    }
}

/** Abgerundetes Rechteck. [radius] in dp. */
fun rounded(radius: Float): Shape = RoundShape(radius)
val Capsule: Shape = RoundShape(10_000f)
val SlantedShape: Shape = PathShape { rect, _ -> Shapes.slanted(rect) }
val WobblyShape: Shape = PathShape(Shapes::wobbly)
fun cutCorner(cut: Float): Shape = PathShape { rect, unit -> Shapes.cutCorner(rect, cut * unit) }

/** Form eines Knopfs. */
val ButtonShape.shape: Shape
    get() = when (this) {
        ButtonShape.Bubble -> Capsule
        ButtonShape.Rounded -> rounded(14f)
        ButtonShape.Angular -> rounded(3f)
        ButtonShape.Slanted -> SlantedShape
        ButtonShape.Cut -> cutCorner(12f)
        ButtonShape.Wobbly -> WobblyShape
    }

/** Form eines Rahmens um Bilder und Kästen. */
fun FrameKind.shape(radius: Float): Shape = when (this) {
    FrameKind.Comic, FrameKind.Soft -> rounded(radius)
    FrameKind.Cut, FrameKind.Circuit -> cutCorner(radius)
    FrameKind.Glass, FrameKind.Orbit -> rounded(radius + 8)
    FrameKind.Bubble -> rounded(radius + 12)
    FrameKind.Gold -> rounded(4f)
    FrameKind.Drip -> PathShape(Shapes::drip)
    FrameKind.Sketch -> WobblyShape
    FrameKind.Pixel, FrameKind.Manga -> rounded(0f)
}
