package app.pluuu.player.player

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asComposePath
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.unit.dp
import app.pluuu.player.core.PlayerLook
import app.pluuu.player.design.AppTheme
import app.pluuu.player.design.BarStyle
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Capsule
import app.pluuu.player.design.DiscKind
import app.pluuu.player.design.Icon
import app.pluuu.player.design.LocalInk
import app.pluuu.player.design.LocalTheme
import app.pluuu.player.design.Pressable
import app.pluuu.player.design.Shapes
import app.pluuu.player.design.Symbols

private fun DrawScope.area(inset: Float = 0f) = android.graphics.RectF(inset, inset, size.width - inset, size.height - inset)

/** Hintergrund des großen Play-Knopfs, passend zum Stil. Übernommen aus PlayerParts.swift. */
private fun DrawScope.disc(theme: AppTheme) {
    val (accent, highlight, outline) = Triple(theme.colors.accent.color, theme.colors.highlight.color, theme.outline)
    val radius = size.width / 2
    when (theme.spec.disc) {
        DiscKind.Comic -> {
            drawCircle(outline, radius, center + Offset(0f, theme.depth.dp.toPx()))
            drawCircle(accent)
            drawCircle(outline, style = Stroke(theme.outlineWidth.dp.toPx()))
        }
        DiscKind.Diamond -> rotate(45f) {
            val inset = size.width * 0.11f
            val (corner, inner) = CornerRadius(10.dp.toPx()) to Size(size.width - 2 * inset, size.height - 2 * inset)
            drawRoundRect(accent, Offset(inset, inset), inner, corner)
            drawRoundRect(Color.White, Offset(inset, inset), inner, corner, Stroke(2.dp.toPx()))
        }
        DiscKind.Frosted -> {
            drawCircle(Color.White.copy(alpha = 0.25f))
            drawCircle(accent.copy(alpha = 0.75f))
            drawCircle(Color.White.copy(alpha = 0.5f), style = Stroke(1.dp.toPx()))
        }
        DiscKind.Square -> {
            drawRect(Color.Black.copy(alpha = 0.5f))
            drawRect(accent, style = Stroke(3.dp.toPx()))
        }
        DiscKind.Ring -> {
            drawCircle(Color.Black.copy(alpha = 0.45f))
            drawCircle(accent, style = Stroke(2.dp.toPx()))
            drawCircle(accent.copy(alpha = 0.5f), radius - 6.dp.toPx(), style = Stroke(1.dp.toPx()))
        }
        DiscKind.Burst -> Shapes.burst(area(-size.width * 0.075f), 14, 0.76f).asComposePath().let {
            drawPath(it, Color.White)
            drawPath(it, Color.Black, style = Stroke(3.dp.toPx()))
        }
        DiscKind.Planet -> {
            drawCircle(Brush.linearGradient(listOf(highlight, accent)), radius * 0.86f)
            rotate(-18f) { drawOval(highlight.copy(alpha = 0.9f), Offset(center.x - radius * 1.3f, center.y - radius * 0.3f), Size(radius * 2.6f, radius * 0.6f), style = Stroke(4.dp.toPx())) }
        }
        DiscKind.Glow -> {
            drawCircle(Brush.radialGradient(0.5f to accent.copy(alpha = 0.8f), 1f to Color.Transparent, radius = radius * 1.5f), radius * 1.5f)
            drawCircle(accent)
        }
        DiscKind.Scalloped -> Shapes.burst(area(), 12, 0.9f, isRound = true).asComposePath().let {
            drawPath(it, accent)
            drawPath(it, Color.White, style = Stroke(5.dp.toPx()))
        }
        DiscKind.Sketch -> {
            drawCircle(theme.colors.surface.color)
            drawCircle(outline, style = Stroke(2.5.dp.toPx()))
            rotate(12f) { scale(1.05f, 0.97f) { drawCircle(outline.copy(alpha = 0.5f), style = Stroke(1.5.dp.toPx())) } }
        }
        DiscKind.Hexagon -> Shapes.hexagon(area()).asComposePath().let {
            translate(4.dp.toPx(), 4.dp.toPx()) { drawPath(it, highlight) }
            drawPath(it, accent)
        }
    }
}

private fun discInk(theme: AppTheme) = when (theme.spec.disc) {
    DiscKind.Square, DiscKind.Ring -> theme.colors.accent.color
    DiscKind.Burst -> Color.Black
    DiscKind.Sketch -> theme.colors.surface.text
    else -> theme.colors.accent.text
}

/** Zurück, Play und Vor in der Mitte des Bildes. */
@Composable
fun TransportButtons(look: PlayerLook, isPlaying: Boolean, isBusy: Boolean, modifier: Modifier = Modifier, playModifier: Modifier = Modifier, onSkip: (Int) -> Unit = {}, onToggle: () -> Unit = {}) {
    val theme = LocalTheme.current
    val scale = look.buttonSize.scale
    @Composable
    fun skip(direction: Int) = Pressable({ onSkip(direction * look.skipSeconds) }, label = "${look.skipSeconds} Sekunden ${if (direction < 0) "zurück" else "vor"}", shape = Capsule) {
        Icon(skipSymbol(direction, look.skipSeconds), (44 * scale).dp, modifier = Modifier.padding((9 * scale).dp))
    }
    Row(modifier, Arrangement.spacedBy((38 * scale).dp), Alignment.CenterVertically) {
        skip(-1)
        Pressable(onToggle, playModifier, label = if (isPlaying) "Pause" else "Abspielen", shape = Capsule) {
            Box(Modifier.size((88 * scale).dp), Alignment.Center) {
                if (isBusy) BusyRing((60 * scale).dp, color = LocalInk.current) else {
                    Canvas(Modifier.fillMaxSize()) { disc(theme) }
                    Icon(if (isPlaying) Symbols.Pause else Symbols.Play, (46 * scale).dp, discInk(theme))
                }
            }
        }
        skip(1)
    }
}

private fun skipSymbol(direction: Int, seconds: Int) = when (seconds) {
    5 -> if (direction < 0) Symbols.Back5 else Symbols.Forward5
    15 -> if (direction < 0) Symbols.Back15 else Symbols.Forward15
    30 -> if (direction < 0) Symbols.Back30 else Symbols.Forward30
    else -> if (direction < 0) Symbols.Back10 else Symbols.Forward10
}

/** Zeichnet die Zeitleiste im eingestellten Aussehen. [fraction], [buffered] und die Anfänge der Kapitel in [marks] gehen von 0 bis 1. */
@Composable
fun SeekTrack(bar: BarStyle, fraction: Float, modifier: Modifier = Modifier, buffered: Float = 0f, isActive: Boolean = false, marks: List<Float> = emptyList()) {
    val theme = LocalTheme.current
    val (accent, highlight, outline) = Triple(theme.colors.accent.color, theme.colors.highlight.color, theme.outline)
    Canvas(modifier) {
        val height = when (bar) {
            BarStyle.Line -> if (isActive) 8 else 5
            BarStyle.Energy -> 8
            BarStyle.Segments -> 12
            else -> 14
        }.dp.toPx()
        val (middle, top) = size.height / 2 to size.height / 2 - height / 2
        val done = size.width * fraction.coerceIn(0f, 1f)
        val corner = CornerRadius(height / 2)
        if (bar == BarStyle.Segments) {
            val (step, wide) = 9.dp.toPx() to 6.5.dp.toPx()
            var x = 0f
            while (x < size.width) {
                drawRect(if (x + wide / 2 <= done) accent else Color.White.copy(alpha = 0.3f), Offset(x, top), Size(minOf(wide, size.width - x), height))
                x += step
            }
        } else {
            val shape = Path().apply { addRoundRect(RoundRect(0f, top, size.width, top + height, corner)) }
            clipPath(shape) {
                drawRect(Color.White.copy(alpha = if (bar == BarStyle.Tube || bar == BarStyle.Candy) 1f else 0.3f), Offset(0f, top), Size(size.width, height))
                drawRect(accent.copy(alpha = 0.3f), Offset(0f, top), Size(size.width * buffered.coerceIn(0f, 1f), height))
                if (bar == BarStyle.Energy) drawRect(Brush.horizontalGradient(listOf(accent, highlight), 0f, size.width), Offset(0f, top), Size(done, height))
                else drawRect(accent, Offset(0f, top), Size(done, height))
                if (bar == BarStyle.Candy) clipRect(right = done) {
                    var x = -height
                    while (x <= done) {
                        val stripe = Path().apply {
                            moveTo(x, top + height)
                            lineTo(x + height, top)
                            lineTo(x + height + 8.dp.toPx(), top)
                            lineTo(x + 8.dp.toPx(), top + height)
                            close()
                        }
                        drawPath(stripe, Color.White.copy(alpha = 0.6f))
                        x += 18.dp.toPx()
                    }
                }
            }
            if (bar == BarStyle.Tube) drawPath(shape, outline, style = Stroke(2.5.dp.toPx()))
        }
        // Kleine Lücken zeigen, wo ein Kapitel beginnt.
        val gap = 2.dp.toPx()
        for (mark in marks) if (mark > 0.002f && mark < 0.998f) drawRect(Color.Black.copy(alpha = 0.6f), Offset(size.width * mark - gap / 2, top), Size(gap, height))
        val knob = Offset(done, middle)
        val grow = if (isActive) 1.35f else 1f
        fun ball(radius: Float, fill: Color, line: Color?, width: Float) {
            drawCircle(fill, radius.dp.toPx() * grow, knob)
            if (line != null) drawCircle(line, radius.dp.toPx() * grow, knob, style = Stroke(width.dp.toPx()))
        }
        when (bar) {
            BarStyle.Line -> ball(7.5f, Color.White, null, 0f)
            BarStyle.Tube -> ball(12f, accent, outline, 2.5f)
            BarStyle.Candy -> ball(11f, accent, Color.White, 4f)
            BarStyle.Segments -> {
                val (wide, tall) = 8.dp.toPx() * grow to 24.dp.toPx() * grow
                drawRect(accent, Offset(knob.x - wide / 2, knob.y - tall / 2), Size(wide, tall))
                drawRect(Color.White, Offset(knob.x - wide / 2, knob.y - tall / 2), Size(wide, tall), style = Stroke(1.5.dp.toPx()))
            }
            BarStyle.Energy -> rotate(45f, knob) { 7.2.dp.toPx().let { drawRect(Color.White, Offset(knob.x - it * grow, knob.y - it * grow), Size(it * 2 * grow, it * 2 * grow)) } }
        }
    }
}
