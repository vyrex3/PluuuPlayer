package app.pluuu.player.design

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.FlowRowScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asComposePath
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.PathParser
import kotlinx.coroutines.delay

val LocalTheme = staticCompositionLocalOf { AppTheme() }
val LocalMascot = compositionLocalOf { MascotLook() }
/** Solange gesetzt, bewegt sich nichts von selbst, etwa im Stromsparmodus. */
val LocalIsStill = compositionLocalOf { false }
/** Fernseher: größere Schrift, Abstand zum Rand und ein Rahmen um das, was gerade ausgewählt ist. */
val LocalIsTv = staticCompositionLocalOf { false }
val LocalInk = compositionLocalOf { Color.White }

// Schrift

@Composable
private fun family(): FontFamily {
    val assets = LocalContext.current.assets
    return when (LocalTheme.current.spec.font) {
        FontDesign.Default -> FontFamily.SansSerif
        FontDesign.Serif -> FontFamily.Serif
        FontDesign.Monospaced -> FontFamily.Monospace
        FontDesign.Rounded -> remember {
            FontFamily(
                listOf(400, 600, 700, 800, 900).map { Font("Nunito-$it.ttf", assets, FontWeight(it)) } +
                    listOf(700, 900).map { Font("Nunito-${it}Kursiv.ttf", assets, FontWeight(it), FontStyle.Italic) },
            )
        }
    }
}

@Composable
fun textStyle(size: TextUnit, weight: FontWeight, color: Color = LocalInk.current, isItalic: Boolean = false, shadow: Shadow? = null, align: TextAlign = TextAlign.Unspecified) = TextStyle(
    color = color, fontSize = if (LocalIsTv.current) size * 1.12f else size, fontWeight = weight, fontFamily = family(), fontStyle = if (isItalic) FontStyle.Italic else FontStyle.Normal,
    shadow = shadow, textAlign = align, lineHeight = size * if (LocalIsTv.current) 1.5f else 1.32f,
)

@Composable
fun Words(
    text: String, modifier: Modifier = Modifier, size: TextUnit = 15.sp, weight: FontWeight = FontWeight.Normal, color: Color = LocalInk.current, opacity: Float = 1f,
    lines: Int = Int.MAX_VALUE, isItalic: Boolean = false, shadow: Shadow? = null, align: TextAlign = TextAlign.Unspecified,
    /** Trennt lange Wörter nach deutschen Regeln, statt sie irgendwo zu brechen. */
    hyphenates: Boolean = false,
) = BasicText(
    text, modifier,
    textStyle(size, weight, color.copy(alpha = color.alpha * opacity), isItalic, shadow, align).let { if (hyphenates) it.copy(hyphens = Hyphens.Auto, lineBreak = LineBreak.Paragraph, localeList = LocaleList("de")) else it }, maxLines = lines, overflow = TextOverflow.Ellipsis,
)

private val iconPaths = HashMap<String, Path>()

@Composable
fun Icon(symbol: String, size: Dp = 22.dp, color: Color = LocalInk.current, modifier: Modifier = Modifier) {
    val path = remember(symbol) { iconPaths.getOrPut(symbol) { PathParser.createPathFromPathData(symbol).asComposePath() } }
    Canvas(modifier.size(size)) { scale(this.size.width / 24, Offset.Zero) { drawPath(path, color) } }
}

@Composable
fun Label(symbol: String, text: String, size: TextUnit = 15.sp, weight: FontWeight = FontWeight.ExtraBold, lines: Int = 1, color: Color = LocalInk.current) =
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(symbol, (size.value * if (LocalIsTv.current) 1.4f else 1.25f).dp, color)
        Words(text, size = size, weight = weight, lines = lines, color = color)
    }

// Bewegung

@Composable
fun isLively(): Boolean = LocalTheme.current.liveliness == Liveliness.Full && !LocalIsStill.current

/** Blendet beim ersten Erscheinen ein und gleitet dabei an den richtigen Platz. [order]: der wievielte in einer Gruppe. */
@Composable
fun Modifier.entering(order: Int = 0, x: Dp = 0.dp, y: Dp = 26.dp): Modifier {
    val level = if (LocalIsStill.current) Liveliness.Off else LocalTheme.current.liveliness
    var isDone by rememberSaveable { mutableStateOf(false) }
    val part = remember { Animatable(if (isDone || level == Liveliness.Off) 1f else 0f) }
    LaunchedEffect(Unit) {
        isDone = true
        if (part.value == 1f) return@LaunchedEffect
        // Spätere kommen etwas später, aber nie so spät, dass man beim Scrollen auf sie wartet.
        if (level == Liveliness.Full) delay(order.coerceAtMost(8) * 40L)
        part.animateTo(1f, spring(0.7f, Spring.StiffnessMediumLow))
    }
    return graphicsLayer {
        alpha = part.value.coerceIn(0f, 1f)
        if (level == Liveliness.Full) {
            translationX = x.toPx() * (1 - part.value)
            translationY = y.toPx() * (1 - part.value)
        }
    }
}

// Drücken

/** Merkt sich am Fernseher für eine Seite, was zuletzt ausgewählt war. So steht man nach „Zurück“ wieder auf demselben Film. */
class FocusMemory {
    var last: String? = null
        internal set
    /** Was die Auswahl bekommen soll, sobald es wieder da ist. */
    var wanted by mutableStateOf<String?>(null)

    fun recall() {
        wanted = last
    }
}

/** Nur am Fernseher gesetzt. */
val LocalFocusMemory = staticCompositionLocalOf<FocusMemory?> { null }
/** Name der Reihe, denn derselbe Film kann in mehreren stehen. */
val LocalRow = compositionLocalOf { "" }

/** Alles, was man drücken kann. Gibt federnd nach und zeigt am Fernseher einen Rahmen, solange es ausgewählt ist. */
@Composable
fun Pressable(
    onClick: () -> Unit, modifier: Modifier = Modifier, onLongClick: (() -> Unit)? = null, label: String? = null, shape: Shape = rounded(16f), isEnabled: Boolean = true,
    focusScale: Float = 1.06f, interaction: MutableInteractionSource = remember { MutableInteractionSource() }, place: String? = label, content: @Composable BoxScope.() -> Unit,
) {
    val isPressed by interaction.collectIsPressedAsState()
    val isFocused by interaction.collectIsFocusedAsState()
    val target = if (isPressed) 0.94f else if (isFocused) focusScale else 1f
    val scale by animateFloatAsState(target, spring(0.5f, Spring.StiffnessMedium), label = "Druck")
    val ring = LocalTheme.current.colors.highlight.color
    val memory = LocalFocusMemory.current
    val requester = remember { FocusRequester() }
    if (memory != null && place != null) {
        val spot = "${LocalRow.current}|$place"
        LaunchedEffect(isFocused) { if (isFocused) memory.last = spot }
        if (memory.wanted == spot) LaunchedEffect(Unit) {
            while (runCatching { requester.requestFocus() }.getOrDefault(false).not()) delay(60)
            memory.wanted = null
        }
    }
    Box(
        modifier.then(if (memory != null) Modifier.focusRequester(requester) else Modifier).graphicsLayer {
            scaleX = scale
            scaleY = scale
        }.drawWithContent {
            drawContent()
            if (isFocused) {
                val gap = 5.dp.toPx()
                translate(-gap, -gap) { drawOutline(shape.createOutline(Size(size.width + 2 * gap, size.height + 2 * gap), layoutDirection, this), ring, style = Stroke(3.5.dp.toPx())) }
            }
        }.combinedClickable(interaction, null, isEnabled, role = Role.Button, onLongClick = onLongClick, onClick = onClick)
            .then(if (label == null) Modifier else Modifier.semantics { contentDescription = label }),
        content = content,
    )
}

/** Knopf im Aussehen des Designs. [place]: fester Name für die Auswahl am Fernseher, falls sich die Beschriftung ändert. */
@Composable
fun ThemedButton(
    text: String?, onClick: () -> Unit, modifier: Modifier = Modifier, isProminent: Boolean = false, symbol: String? = null, isEnabled: Boolean = true, label: String? = null, place: String? = label ?: text,
) {
    val theme = LocalTheme.current
    val look = theme.buttonLook
    val color = if (isProminent) theme.colors.accent else theme.colors.surface
    val shape = theme.buttonShape.shape
    val depth = if (look == ButtonLook.Comic) theme.depth.dp else 0.dp
    val interaction = remember { MutableInteractionSource() }
    val isPressed by interaction.collectIsPressedAsState()
    val ink = if (look == ButtonLook.Outline) theme.colors.background.text else color.text
    Pressable(onClick, modifier.graphicsLayer { alpha = if (isEnabled) 1f else 0.5f }, label = label ?: text, shape = shape, isEnabled = isEnabled, interaction = interaction, place = place) {
        Box(
            Modifier.drawBehind {
                // Der harte Schatten verschwindet beim Drücken unter dem Knopf.
                if (depth > 0.dp && !isPressed) translate(0f, depth.toPx()) { drawOutline(shape.createOutline(size, layoutDirection, this), theme.outline) }
            }.then(if (look == ButtonLook.Glow && isProminent) Modifier.shadow(12.dp, shape, ambientColor = color.color, spotColor = color.color) else Modifier)
                .background(
                    when (look) {
                        ButtonLook.Outline -> color.color.copy(alpha = 0.18f)
                        ButtonLook.Glass -> if (isProminent) color.color.copy(alpha = 0.82f) else glass(theme, 0.55f)
                        else -> color.color
                    },
                    shape,
                ).then(
                    when (look) {
                        ButtonLook.Comic -> Modifier.border(theme.outlineWidth.dp, theme.outline, shape)
                        ButtonLook.Outline ->
                            Modifier.border(if (theme.hasThickOutlines) 2.5.dp else 1.5.dp, if (isProminent) theme.colors.accent.color else theme.colors.background.text.copy(alpha = 0.6f), shape)
                        ButtonLook.Glow, ButtonLook.Glass -> Modifier.border(1.5.dp, Color.White.copy(alpha = 0.7f), shape)
                        ButtonLook.Flat -> Modifier
                    },
                ).defaultMinSize(minHeight = if (LocalIsTv.current) 50.dp else 46.dp).padding(horizontal = if (theme.buttonShape == ButtonShape.Slanted) 26.dp else 18.dp, vertical = 8.dp),
            Alignment.Center,
        ) {
            CompositionLocalProvider(LocalInk provides ink) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (symbol != null) Icon(symbol, if (text == null) 24.dp else 20.dp)
                    if (text != null) Words(text, weight = FontWeight.ExtraBold, lines = 1, isItalic = theme.spec.isItalic)
                }
            }
        }
    }
}

/** Milchglas ohne Weichzeichner: ein heller Schleier über dem Hintergrund. */
fun glass(theme: AppTheme, opacity: Float = 0.62f): Color = androidx.compose.ui.graphics.lerp(theme.colors.surface.color, Color.White, 0.14f).copy(alpha = opacity)

// Rahmen

/** Rahmen des gewählten Stils um ein Bild oder einen Kasten: Form, Rand und Schatten. */
@Composable
fun Modifier.themedFrame(radius: Float = 14f): Modifier {
    val theme = LocalTheme.current
    val frame = theme.spec.frame
    val shape = remember(frame, radius) { frame.shape(radius) }
    val (accent, highlight) = theme.colors.accent.color to theme.colors.highlight.color
    val isThick = theme.hasThickOutlines
    fun hard(color: Color, x: Float, y: Float) = Modifier.drawBehind { translate(x.dp.toPx(), y.dp.toPx()) { drawOutline(shape.createOutline(size, layoutDirection, this), color) } }
    val shadow = when (frame) {
        FrameKind.Comic -> hard(theme.outline, theme.depth, theme.depth)
        FrameKind.Cut -> hard(accent, -3f, 4f)
        FrameKind.Pixel -> hard(accent, 4f, 4f)
        FrameKind.Circuit -> hard(highlight, 3f, 3f)
        FrameKind.Soft, FrameKind.Gold, FrameKind.Glass -> Modifier.shadow(8.dp, shape)
        FrameKind.Orbit -> Modifier.shadow(12.dp, shape, ambientColor = highlight, spotColor = highlight)
        FrameKind.Bubble -> Modifier.shadow(8.dp, shape, ambientColor = accent, spotColor = accent)
        FrameKind.Manga -> Modifier.drawBehind { 7.dp.toPx().let { drawRect(Color.White, Offset(-it, -it), Size(size.width + 2 * it, size.height + 2 * it)) } }
        FrameKind.Sketch -> Modifier.drawBehind {
            translate(2.5.dp.toPx(), 2.dp.toPx()) { drawOutline(shape.createOutline(size, layoutDirection, this), theme.outline.copy(alpha = 0.35f), style = Stroke(1.5.dp.toPx())) }
        }
        FrameKind.Drip -> Modifier
    }
    val (color, width) = when (frame) {
        FrameKind.Comic -> theme.outline to theme.outlineWidth
        FrameKind.Cut -> highlight to if (isThick) 3f else 1.5f
        FrameKind.Soft -> theme.colors.background.text.copy(alpha = 0.12f) to if (isThick) 2f else 1f
        FrameKind.Pixel -> highlight to if (isThick) 2.5f else 1f
        FrameKind.Gold -> accent.copy(alpha = 0.7f) to if (isThick) 2f else 1f
        FrameKind.Manga -> theme.outline to if (isThick) 5f else 2f
        FrameKind.Orbit -> highlight.copy(alpha = 0.8f) to if (isThick) 3f else 1.5f
        FrameKind.Drip, FrameKind.Circuit -> accent to if (isThick) 3f else 1.5f
        FrameKind.Bubble -> Color.White to if (isThick) 6f else 4f
        FrameKind.Glass -> Color.White.copy(alpha = 0.5f) to if (isThick) 2.5f else 1f
        FrameKind.Sketch -> theme.outline to if (isThick) 3f else 1.8f
    }
    return then(shadow).clip(shape).drawWithContent {
        drawContent()
        // Der Rand liegt über dem Inhalt. Die äußere Hälfte schneidet die Form ab, deshalb doppelt so breit.
        drawOutline(shape.createOutline(size, layoutDirection, this), color, style = Stroke(width.dp.toPx() * 1.7f))
    }
}

/** Kasten für Texte und Listen in der Flächenfarbe des Designs. */
@Composable
fun ThemedPanel(modifier: Modifier = Modifier, padding: Dp = 16.dp, content: @Composable () -> Unit) {
    val theme = LocalTheme.current
    CompositionLocalProvider(LocalInk provides theme.colors.surface.text) {
        // Unten braucht der tropfende Rand etwas mehr Platz.
        Box(
            modifier.themedFrame(18f).background(if (theme.spec.frame == FrameKind.Glass) glass(theme) else theme.colors.surface.color)
                .padding(start = padding, top = padding, end = padding, bottom = padding + if (theme.spec.frame == FrameKind.Drip) 12.dp else 0.dp),
        ) { content() }
    }
}

// Beschriftung

/** Überschrift eines Abschnitts, je Stil anders gestaltet. */
@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) {
    val theme = LocalTheme.current
    val (accent, highlight, surface) = Triple(theme.colors.accent, theme.colors.highlight, theme.colors.surface)
    val onPage = theme.colors.background.text
    Box(modifier.semantics { heading() }) {
        when (theme.spec.heading) {
            HeadingKind.Sticker -> Words(
                text, Modifier.rotate(-1.5f).themedFrame(10f).background(highlight.color).padding(horizontal = 14.dp, vertical = 5.dp), 19.sp, FontWeight.Black, highlight.text, lines = 1,
            )
            HeadingKind.Ribbon -> Words(
                text,
                Modifier.drawBehind {
                    val shape = SlantedShape.createOutline(size, layoutDirection, this)
                    translate(7.dp.toPx(), 4.dp.toPx()) { drawOutline(shape, highlight.color) }
                    drawOutline(shape, accent.color)
                }.padding(horizontal = 22.dp, vertical = 5.dp),
                19.sp, FontWeight.Black, accent.text, lines = 1, isItalic = true,
            )
            HeadingKind.Caption -> Words(
                text.uppercase(),
                Modifier.background(accent.color).drawBehind { 12.dp.toPx().let { drawRect(highlight.color, Offset(size.width - it, size.height - it), Size(it, it)) } }
                    .padding(start = 14.dp, end = 26.dp, top = 5.dp, bottom = 6.dp),
                17.sp, FontWeight.Black, surface.color, lines = 1,
            )
            HeadingKind.Terminal -> Words("▶ " + text.uppercase(), size = 17.sp, weight = FontWeight.Bold, color = highlight.color, lines = 1, shadow = Shadow(highlight.color, blurRadius = 18f))
            HeadingKind.Rule -> Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(3.dp, 24.dp).background(accent.color))
                Words(text, size = 21.sp, weight = FontWeight.SemiBold, color = onPage, lines = 1)
                Box(Modifier.weight(1f, fill = false).widthIn(max = 240.dp).fillMaxWidth().height(1.dp).background(accent.color.copy(alpha = 0.5f)))
            }
            HeadingKind.Orbit -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Canvas(Modifier.size(30.dp, 26.dp).rotate(-20f)) {
                    drawCircle(accent.color, 8.dp.toPx())
                    drawOval(highlight.color, Offset(0f, center.y - 4.5.dp.toPx()), Size(size.width, 9.dp.toPx()), style = Stroke(2.dp.toPx()))
                }
                Words(text, size = 19.sp, weight = FontWeight.Bold, color = onPage, lines = 1)
            }
            HeadingKind.Glow -> Words(text, Modifier.rotate(-1f), 21.sp, FontWeight.Black, accent.color, lines = 1, isItalic = true, shadow = Shadow(accent.color, blurRadius = 22f))
            HeadingKind.Candy ->
                Words(text, Modifier.background(accent.color, Capsule).border(4.dp, Color.White, Capsule).padding(horizontal = 18.dp, vertical = 8.dp), 18.sp, FontWeight.Black, accent.text, lines = 1)
            HeadingKind.Glass -> Words(
                text, Modifier.background(glass(theme, 0.5f), Capsule).border(1.dp, Color.White.copy(alpha = 0.45f), Capsule).padding(horizontal = 16.dp, vertical = 7.dp), 18.sp,
                FontWeight.SemiBold, onPage, lines = 1,
            )
            HeadingKind.Marker -> Words(
                text,
                Modifier.drawBehind {
                    val tall = 14.dp.toPx()
                    translate(0f, size.height - tall) { drawOutline(WobblyShape.createOutline(Size(size.width, tall), layoutDirection, this), highlight.color) }
                }.padding(horizontal = 6.dp),
                21.sp, FontWeight.Bold, onPage, lines = 1,
            )
            HeadingKind.Hazard -> Row(Modifier.clip(cutCorner(9f)).background(accent.color), verticalAlignment = Alignment.CenterVertically) {
                Words("//", Modifier.background(surface.color).padding(horizontal = 8.dp, vertical = 5.dp), 15.sp, FontWeight.Black, accent.color)
                Words(text.uppercase(), Modifier.padding(horizontal = 10.dp, vertical = 5.dp), 15.sp, FontWeight.Black, accent.text, lines = 1)
            }
            HeadingKind.Plain -> Words(text, size = 21.sp, weight = FontWeight.Bold, color = onPage, lines = 1)
        }
    }
}

/** Kleine Angabe wie „4K" oder „2025". */
@Composable
fun Sticker(text: String, modifier: Modifier = Modifier) {
    val theme = LocalTheme.current
    val (accent, highlight, surface) = Triple(theme.colors.accent, theme.colors.highlight, theme.colors.surface)
    val kind = theme.spec.sticker
    val ink = when (kind) {
        StickerKind.Soft -> surface.text
        StickerKind.Boxed -> accent.color
        StickerKind.Inverted -> accent.text
        StickerKind.Glass -> Color.White
        else -> highlight.text
    }
    val back = when (kind) {
        StickerKind.Pill -> Modifier.background(highlight.color, Capsule).then(if (theme.hasThickOutlines) Modifier.border(2.dp, theme.outline, Capsule) else Modifier)
        StickerKind.Slanted -> Modifier.background(highlight.color, SlantedShape)
        StickerKind.Soft -> Modifier.background(surface.color, rounded(8f))
        StickerKind.Boxed -> Modifier.background(theme.colors.background.color.copy(alpha = 0.6f)).border(1.5.dp, accent.color)
        StickerKind.Inverted -> Modifier.background(accent.color)
        StickerKind.Glass -> Modifier.background(Color.White.copy(alpha = 0.18f), Capsule).border(1.dp, Color.White.copy(alpha = 0.5f), Capsule)
        StickerKind.Marker -> Modifier.background(highlight.color, WobblyShape)
    }
    Words(
        text, modifier.then(back).padding(horizontal = if (kind == StickerKind.Slanted) 14.dp else 10.dp, vertical = 5.dp), 12.sp, FontWeight.ExtraBold, ink, lines = 1,
        isItalic = kind == StickerKind.Slanted,
    )
}

/** Weiße Schrift, die auf jedem Bild lesbar bleibt. */
@Composable
fun Lettering(text: String, size: TextUnit, modifier: Modifier = Modifier, lines: Int = 2) {
    val theme = LocalTheme.current
    @Composable
    fun copy(color: Color, x: Float = 0f, y: Float = 0f, shadow: Shadow? = null) = Words(
        text,
        Modifier.graphicsLayer {
            translationX = x * density
            translationY = y * density
        },
        size, FontWeight.Black, color, lines = lines, shadow = shadow,
    )
    // Die Kontur besteht aus vielen Kopien. Vorgelesen wird der Text nur einmal.
    Box(modifier.clearAndSetSemantics { contentDescription = text }) {
        when (theme.spec.lettering) {
            LetteringKind.Outlined -> for ((x, y) in listOf(2f to 2f, -2f to -2f, 2f to -2f, -2f to 2f, 0f to 3f, 3f to 0f, -3f to 0f, 0f to -3f)) copy(Rgb.Ink, x, y)
            LetteringKind.Accent -> copy(theme.colors.accent.color, 3f, 3f, Shadow(Color.Black, blurRadius = 16f))
            LetteringKind.Glow -> copy(Color.White, shadow = Shadow(theme.colors.accent.color, blurRadius = 34f))
            LetteringKind.Soft -> Unit
        }
        copy(Color.White, shadow = Shadow(Color.Black, blurRadius = if (theme.spec.lettering == LetteringKind.Outlined) 0f else 14f))
    }
}

/** Das Maskottchen mit einem Hinweis, für leere Seiten und Fehler. */
@Composable
fun MascotMessage(title: String, message: String? = null, modifier: Modifier = Modifier, actions: @Composable () -> Unit = {}) =
    Column(modifier.padding(30.dp).widthIn(max = 520.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
        Mascot(if (LocalIsTv.current) 170.dp else 130.dp)
        Words(title, size = 21.sp, weight = FontWeight.Black, align = TextAlign.Center)
        if (message != null) Words(message, size = 15.5.sp, align = TextAlign.Center)
        actions()
    }

@Composable
fun FailureView(message: String, modifier: Modifier = Modifier, button: Modifier = Modifier, retry: () -> Unit) =
    MascotMessage(LocalTheme.current.spec.words.error, message, modifier) { ThemedButton("Erneut versuchen", retry, button, isProminent = true) }

/** Hinweis mit den Worten des Stils, wenn es nichts zu zeigen gibt. */
@Composable
fun EmptyView(message: String?, modifier: Modifier = Modifier, actions: @Composable () -> Unit = {}) =
    MascotMessage(LocalTheme.current.spec.words.empty, message, modifier, actions)

/** Drehender Kreis, solange etwas lädt. */
@Composable
fun BusyRing(size: Dp = 36.dp, modifier: Modifier = Modifier, color: Color = LocalTheme.current.colors.accent.color) {
    val angle by rememberInfiniteTransition(label = "Laden").animateFloat(0f, 360f, infiniteRepeatable(tween(1200, easing = LinearEasing), RepeatMode.Restart), label = "Winkel")
    Canvas(modifier.size(size)) {
        val width = this.size.width / 9
        val (corner, area) = Offset(width / 2, width / 2) to Size(this.size.width - width, this.size.height - width)
        drawArc(Color.Gray.copy(alpha = 0.35f), 0f, 360f, false, corner, area, style = Stroke(width))
        drawArc(color, angle, 100f, false, corner, area, style = Stroke(width, cap = StrokeCap.Round))
    }
}

/** Balken, der zeigt, wie weit ein Titel geschaut ist. */
@Composable
fun ProgressLine(value: Float, modifier: Modifier = Modifier, height: Dp = 9.dp, isOnAccent: Boolean = false) {
    val theme = LocalTheme.current
    Box(modifier.fillMaxWidth().height(height).clip(Capsule).background(if (theme.spec.isQuiet) Color.Black.copy(alpha = 0.65f) else Color.White).drawBehind { drawRect(if (isOnAccent) theme.colors.accent.text else theme.colors.accent.color, size = Size(size.width * value.coerceIn(0f, 1f), size.height)) }
        .then(if (height >= 8.dp) Modifier.border(2.dp, theme.outline, Capsule) else Modifier))
}

/** Setzt Elemente nebeneinander und bricht um, wenn die Zeile voll ist. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Flow(spacing: Dp = 10.dp, modifier: Modifier = Modifier, content: @Composable FlowRowScope.() -> Unit) =
    FlowRow(modifier, Arrangement.spacedBy(spacing), Arrangement.spacedBy(spacing), content = content)

/** Dunkler Verlauf, auf dem weiße Schrift lesbar bleibt. */
val shade = Brush.verticalGradient(0.35f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.6f))
