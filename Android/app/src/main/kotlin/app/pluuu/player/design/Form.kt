package app.pluuu.player.design

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicSecureTextField
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.KeyboardActionHandler
import androidx.compose.foundation.text.input.TextFieldDecorator
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.InterceptPlatformTextInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.awaitCancellation

// Bausteine für Seiten mit Einstellungen, aufgebaut wie die Listen auf dem iPhone.

/** Abschnitt mit Überschrift, Kasten und Hinweis darunter. */
@Composable
fun Section(title: String? = null, note: String? = null, modifier: Modifier = Modifier, rows: @Composable () -> Unit) {
    val theme = LocalTheme.current
    Column(modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        if (title != null) Words(title, Modifier.padding(horizontal = 16.dp), 14.sp, FontWeight.SemiBold, opacity = 0.8f)
        CompositionLocalProvider(LocalInk provides theme.colors.surface.text) {
            Column(Modifier.fillMaxWidth().background(theme.colors.surface.color, rounded(14f)).padding(vertical = 4.dp).animateContentSize()) { rows() }
        }
        if (note != null) Words(note, Modifier.padding(horizontal = 16.dp), 13.sp, opacity = 0.75f)
    }
}

@Composable
private fun FormRow(modifier: Modifier = Modifier, content: @Composable () -> Unit) = Box(modifier.fillMaxWidth().defaultMinSize(minHeight = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp), Alignment.CenterStart) { content() }

@Composable
private fun PressableRow(onClick: () -> Unit, label: String? = null, modifier: Modifier = Modifier, place: String? = label, content: @Composable () -> Unit) =
    Pressable(onClick, modifier.fillMaxWidth().padding(horizontal = 4.dp), label = label, shape = rounded(10f), focusScale = 1.01f, place = place) { FormRow(content = content) }

@Composable
private fun Pair(label: String, control: @Composable () -> Unit) = Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
    Words(label, Modifier.weight(1f))
    control()
}

@Composable
fun ValueRow(label: String, value: String) = FormRow { Pair(label) { Words(value, Modifier.widthIn(max = 260.dp), opacity = 0.75f) } }

@Composable
fun TextRow(text: String) = FormRow { Words(text) }

@Composable
fun MessageRow(symbol: String, text: String) = FormRow {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(symbol)
        Words(text)
    }
}

private val warning = Color(0xFFFF5A5F)

@Composable
fun LinkRow(symbol: String?, text: String, isDestructive: Boolean = false, note: String? = null, isChecked: Boolean = false, onClick: () -> Unit) = PressableRow(onClick, text) {
    val color = if (isDestructive) warning else LocalInk.current
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        if (symbol != null) Icon(symbol, 20.dp, color)
        Column(Modifier.weight(1f)) {
            Words(text, weight = FontWeight.SemiBold, color = color)
            if (note != null) Words(note, size = 12.5.sp, weight = FontWeight.SemiBold, opacity = 0.75f)
        }
        if (isChecked) Icon(Symbols.CheckCircle, 20.dp) else if (!isDestructive) Icon(Symbols.ChevronRight, 20.dp)
    }
}

@Composable
fun ToggleRow(label: String, value: Boolean, onChange: (Boolean) -> Unit) {
    val theme = LocalTheme.current
    val part by animateFloatAsState(if (value) 1f else 0f, label = "Schalter")
    PressableRow({ onChange(!value) }, modifier = Modifier.semantics { toggleableState = if (value) ToggleableState.On else ToggleableState.Off }, place = label) {
        Pair(label) {
            Box(
                Modifier.size(50.dp, 30.dp).background(if (value) theme.colors.accent.color else Color.Transparent, Capsule)
                    .border(2.dp, if (value) theme.colors.accent.color else LocalInk.current.copy(alpha = 0.6f), Capsule),
                Alignment.CenterStart,
            ) { Box(Modifier.offset(x = 5.dp + 20.dp * part).size(20.dp).background(if (value) theme.colors.accent.text else LocalInk.current.copy(alpha = 0.75f), Capsule)) }
        }
    }
}

/** Auswahl aus einer Liste. Öffnet sich in einem Fenster, das sich mit Finger und Fernbedienung bedienen lässt. */
@Composable
fun <T> PickerRow(label: String, choices: List<T>, value: T, title: (T) -> String, onChange: (T) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    PressableRow({ isOpen = true }, "$label: ${title(value)}") {
        Pair(label) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Words(title(value), Modifier.widthIn(max = 200.dp), weight = FontWeight.Bold, opacity = 0.85f, lines = 1)
                Icon(Symbols.ChevronRight, 18.dp)
            }
        }
    }
    if (isOpen) ChoiceDialog(label, choices, value, title, { isOpen = false }) {
        isOpen = false
        onChange(it)
    }
}

@Composable
fun <T> ChoiceDialog(title: String, choices: List<T>, value: T?, text: (T) -> String, onClose: () -> Unit, onChoose: (T) -> Unit) = Sheet(onClose) {
    val focus = remember { FocusRequester() }
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Words(title, Modifier.padding(start = 12.dp, bottom = 8.dp), 20.sp, FontWeight.Black)
        for (choice in choices) Pressable(
            { onChoose(choice) }, Modifier.fillMaxWidth().then(if (choice == (value ?: choices.first())) Modifier.focusRequester(focus) else Modifier), shape = rounded(10f), focusScale = 1.01f,
        ) {
            Row(Modifier.fillMaxWidth().padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Icon(if (choice == value) Symbols.CheckCircle else Symbols.Circle, 20.dp)
                Words(text(choice), size = 16.sp, weight = if (choice == value) FontWeight.ExtraBold else FontWeight.SemiBold)
            }
        }
    }
    if (LocalIsTv.current) LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** Fenster über der Seite, im Aussehen des Designs. */
@Composable
fun Sheet(onClose: () -> Unit, width: Dp = 460.dp, content: @Composable () -> Unit) {
    val (theme, mascot, isTv, isStill) = listOf(LocalTheme.current, LocalMascot.current, LocalIsTv.current, LocalIsStill.current)
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        CompositionLocalProvider(LocalTheme provides theme as AppTheme, LocalMascot provides mascot as MascotLook, LocalIsTv provides isTv as Boolean, LocalIsStill provides isStill as Boolean, LocalFocusMemory provides null) {
            Box(Modifier.padding(20.dp).entering(y = 40.dp)) { ThemedPanel(Modifier.widthIn(max = width).fillMaxWidth().heightIn(max = 620.dp), 20.dp, content) }
        }
    }
}

/** Kurze Rückfrage mit einem Knopf zum Bestätigen. */
@Composable
fun AskDialog(title: String, message: String?, confirm: String, onClose: () -> Unit, onConfirm: () -> Unit) = Sheet(onClose) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Words(title, size = 20.sp, weight = FontWeight.Black)
        if (message != null) Words(message)
        Flow(12.dp) {
            ThemedButton(confirm, {
                onClose()
                onConfirm()
            }, isProminent = true)
            ThemedButton("Abbrechen", onClose)
        }
    }
}

/** Regler von 0 bis 1. Am Fernseher mit den Tasten links und rechts. */
@Composable
fun Track(value: Float, onChange: (Float) -> Unit, modifier: Modifier = Modifier, label: String = "", back: Brush? = null, step: Float = 0.05f) {
    val theme = LocalTheme.current
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val change by rememberUpdatedState(onChange)
    val now by rememberUpdatedState(value)
    Box(
        modifier.height(36.dp).semantics {
            contentDescription = label
            stateDescription = "${(value * 100).toInt()} %"
        }.onKeyEvent {
            val way = if (it.key == Key.DirectionLeft) -1 else if (it.key == Key.DirectionRight) 1 else return@onKeyEvent false
            if (it.type == KeyEventType.KeyDown) change((now + way * step).coerceIn(0f, 1f))
            true
        }.focusable(interactionSource = interaction)
            .pointerInput(Unit) { detectTapGestures { change((it.x / size.width).coerceIn(0f, 1f)) } }
            .pointerInput(Unit) { detectHorizontalDragGestures { event, _ -> change((event.position.x / size.width).coerceIn(0f, 1f)) } }
            .drawBehind {
                val (tall, middle) = 8.dp.toPx() to size.height / 2
                val corner = CornerRadius(tall / 2)
                val area = Size(size.width, tall)
                if (back != null) drawRoundRect(back, Offset(0f, middle - tall / 2), area, corner) else {
                    drawRoundRect(theme.colors.surface.text.copy(alpha = 0.25f), Offset(0f, middle - tall / 2), area, corner)
                    drawRoundRect(theme.colors.accent.color, Offset(0f, middle - tall / 2), area.copy(width = size.width * value), corner)
                }
                val knob = Offset(size.width * value.coerceIn(0f, 1f), middle)
                drawCircle(if (isFocused) theme.colors.highlight.color else Color.White, (if (isFocused) 14 else 11).dp.toPx(), knob)
                drawCircle(if (back == null) theme.colors.accent.color else theme.outline, 8.dp.toPx(), knob)
            },
    )
}

@Composable
fun SliderRow(label: String, value: Float, range: ClosedFloatingPointRange<Float>, onChange: (Float) -> Unit) = FormRow {
    val length = range.endInclusive - range.start
    Pair(label) { Track((value - range.start) / length, { onChange(range.start + it * length) }, Modifier.width(190.dp), label) }
}

/** Farbe aus Farbton, Sättigung und Helligkeit. */
@Composable
fun ColorRow(label: String, value: Rgb, onChange: (Rgb) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    PressableRow({ isOpen = true }, "$label ändern") { Pair(label) { Box(Modifier.size(84.dp, 30.dp).background(value.color, rounded(8f)).border(2.dp, Color.Gray.copy(alpha = 0.6f), rounded(8f))) } }
    if (!isOpen) return
    // Merkt sich den Farbton, auch wenn die Farbe gerade grau ist.
    var parts by remember { mutableStateOf(FloatArray(3).also { android.graphics.Color.colorToHSV(value.color.toArgb(), it) }) }
    fun set(index: Int, part: Float) {
        parts = parts.copyOf().also { it[index] = part }
        onChange(Rgb(Color.hsv(parts[0].coerceIn(0f, 360f), parts[1], parts[2])))
    }
    Sheet({ isOpen = false }) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Words(label, Modifier.weight(1f), 20.sp, FontWeight.Black)
                Box(Modifier.size(72.dp, 40.dp).clip(rounded(10f)).background(value.color).border(2.dp, LocalInk.current.copy(alpha = 0.4f), rounded(10f)))
            }
            Words("Farbton", size = 13.sp, weight = FontWeight.Bold)
            Track(parts[0] / 360, { set(0, it * 360) }, Modifier.fillMaxWidth(), "Farbton", Brush.horizontalGradient(List(7) { Color.hsv(it * 60f % 360, 1f, 1f) }), 0.02f)
            Words("Kräftigkeit", size = 13.sp, weight = FontWeight.Bold)
            Track(parts[1], { set(1, it) }, Modifier.fillMaxWidth(), "Kräftigkeit", Brush.horizontalGradient(listOf(Color.hsv(parts[0], 0f, parts[2]), Color.hsv(parts[0], 1f, parts[2]))))
            Words("Helligkeit", size = 13.sp, weight = FontWeight.Bold)
            Track(parts[2], { set(2, it) }, Modifier.fillMaxWidth(), "Helligkeit", Brush.horizontalGradient(listOf(Color.Black, Color.hsv(parts[0], parts[1], 1f))))
            ThemedButton("Fertig", { isOpen = false }, isProminent = true)
        }
    }
}

/** Textfeld in den Farben des Designs. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun Field(
    state: TextFieldState, hint: String, modifier: Modifier = Modifier, keyboard: KeyboardOptions = KeyboardOptions.Default, onAction: (() -> Unit)? = null, isSecret: Boolean = false,
    symbol: String? = null, hasClear: Boolean = false, limit: InputTransformation? = null,
) {
    val theme = LocalTheme.current
    val ink = theme.colors.surface.text
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val shape = rounded(14f)
    val isTv = LocalIsTv.current
    val (focus, screenKeyboard) = LocalFocusManager.current to LocalSoftwareKeyboardController.current
    val usesOwn = LocalOwnKeyboard.current
    var isTyping by remember { mutableStateOf(false) }
    if (usesOwn) LaunchedEffect(interaction) { interaction.interactions.collect { if (it is PressInteraction.Release) isTyping = true } }
    if (isTyping) AppKeyboard(state, hint, isSecret, { isTyping = false; onAction?.invoke() }) { isTyping = false }
    // Mit der Fernbedienung wandert man über Felder hinweg. Die Tastatur öffnet sich erst mit der Auswahltaste.
    // Dafür darf das Feld sie beim Auswählen nicht selbst öffnen, verbindet sich dann aber auch nicht mit ihr. Sie ginge auf, und nichts käme an. Erst diese Angabe
    // verbindet beide.
    var opensKeyboard by remember { mutableStateOf(false) }
    LaunchedEffect(isFocused) { if (!isFocused) opensKeyboard = false }
    LaunchedEffect(opensKeyboard) {
        if (opensKeyboard) {
            withFrameNanos { }
            screenKeyboard?.show()
        }
    }
    val remoteKeys = Modifier.onPreviewKeyEvent { event ->
        when (event.key) {
            Key.DirectionUp, Key.DirectionDown -> {
                if (event.type == KeyEventType.KeyDown) focus.moveFocus(if (event.key == Key.DirectionUp) FocusDirection.Up else FocusDirection.Down)
                true
            }
            Key.DirectionCenter -> {
                if (event.type == KeyEventType.KeyUp) if (usesOwn) isTyping = true else if (opensKeyboard) screenKeyboard?.show() else opensKeyboard = true
                true
            }
            else -> false
        }
    }
    CompositionLocalProvider(LocalInk provides ink) {
        Row(
            modifier.background(theme.colors.surface.color, shape).border(2.dp, if (isFocused) theme.colors.accent.color else ink.copy(alpha = 0.25f), shape)
                .defaultMinSize(minHeight = 50.dp).padding(horizontal = 14.dp),
            Arrangement.spacedBy(10.dp), Alignment.CenterVertically,
        ) {
            if (symbol != null) Icon(symbol, 20.dp)
            val inner = Modifier.weight(1f).padding(vertical = 12.dp).semantics { contentDescription = hint }.then(if (isTv) remoteKeys else Modifier)
            val options = if (isTv) keyboard.copy(showKeyboardOnFocus = opensKeyboard && !usesOwn) else keyboard
            val action = onAction?.let { act -> KeyboardActionHandler { act() } }
            val (style, cursor) = textStyle(16.sp, FontWeight.SemiBold, ink) to SolidColor(theme.colors.accent.color)
            val decorator = TextFieldDecorator { field ->
                Box(contentAlignment = Alignment.CenterStart) {
                    if (state.text.isEmpty()) Words(hint, size = 16.sp, opacity = 0.6f, lines = 1)
                    field()
                }
            }
            // Mit der Tastatur der App darf die des Geräts gar nicht erst aufgehen.
            val typing = @Composable { if (isSecret) BasicSecureTextField(
                state, inner, textStyle = style, keyboardOptions = options, onKeyboardAction = action, interactionSource = interaction, cursorBrush = cursor, decorator = decorator,
            ) else BasicTextField(
                state, inner, inputTransformation = limit, textStyle = style, keyboardOptions = options, onKeyboardAction = action, lineLimits = TextFieldLineLimits.SingleLine,
                interactionSource = interaction, cursorBrush = cursor, decorator = decorator,
            ) }
            if (usesOwn) InterceptPlatformTextInput({ _, _ -> awaitCancellation() }, typing) else typing()
            if (hasClear && state.text.isNotEmpty()) Pressable({ state.clearText() }, label = "Leeren", shape = Capsule) { Icon(Symbols.Close, 20.dp, modifier = Modifier.padding(4.dp)) }
        }
    }
}
