package app.pluuu.player.design

import android.view.Gravity
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.delete
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider

/** true: Textfelder öffnen die Tastatur der App statt der des Geräts. */
val LocalOwnKeyboard = staticCompositionLocalOf { false }

private val letters = listOf("1234567890", "qwertzuiopü", "asdfghjklöä", "yxcvbnmß,.-")
private val signs = listOf("1234567890", "@:/.-_?&=#", "+!%;,()*'~", "\"$€<>[]{}|")

/** Tastatur der App am unteren Rand. Darüber bleibt zu sehen, was man gerade sucht. */
@Composable
internal fun AppKeyboard(state: TextFieldState, hint: String, isSecret: Boolean, onDone: () -> Unit, onClose: () -> Unit) {
    val (theme, isTv) = LocalTheme.current to LocalIsTv.current
    var isShifted by remember { mutableStateOf(false) }
    var showsSigns by remember { mutableStateOf(false) }
    val first = remember { FocusRequester() }
    fun type(text: String) {
        state.edit { replace(selection.start, selection.end, text) }
        isShifted = false
    }
    fun erase() = state.edit { if (selection.start != selection.end) delete(selection.start, selection.end) else if (selection.start > 0) delete(selection.start - 1, selection.start) }
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        LaunchedEffect(window) {
            window?.setDimAmount(0f)
            window?.setGravity(Gravity.BOTTOM)
        }
        CompositionLocalProvider(LocalFocusMemory provides null, LocalInk provides theme.colors.surface.text) {
            Column(
                Modifier.fillMaxWidth().widthIn(max = if (isTv) 820.dp else 640.dp).background(theme.colors.surface.color, rounded(20f)).navigationBarsPadding().padding(if (isTv) 16.dp else 8.dp),
                Arrangement.spacedBy(if (isTv) 8.dp else 6.dp), Alignment.CenterHorizontally,
            ) {
                val text = state.text.toString()
                Words(if (text.isEmpty()) hint else if (isSecret) "•".repeat(text.length) else text, Modifier.fillMaxWidth().padding(8.dp, 4.dp), 18.sp, FontWeight.ExtraBold, opacity = if (text.isEmpty()) 0.6f else 1f, lines = 1)
                @Composable
                fun Key(label: String, modifier: Modifier, name: String = label, isStrong: Boolean = false, action: () -> Unit) {
                    val color = if (isStrong) theme.colors.accent else theme.colors.background
                    Pressable(action, modifier, label = name, shape = rounded(9f), focusScale = 1.12f) {
                        Box(Modifier.fillMaxWidth().height(if (isTv) 42.dp else 46.dp).background(color.color, rounded(9f)), Alignment.Center) { Words(label, size = if (label.length > 2) 14.sp else 18.sp, weight = FontWeight.Bold, color = color.text, lines = 1) }
                    }
                }
                Column(Modifier.focusGroup(), Arrangement.spacedBy(if (isTv) 7.dp else 6.dp)) {
                    for ((row, keys) in (if (showsSigns) signs else letters).withIndex()) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(if (isTv) 7.dp else 4.dp)) {
                        for ((place, key) in keys.withIndex()) {
                            val shown = if (isShifted && key != 'ß') "$key".uppercase() else "$key"
                            Key(shown, Modifier.weight(1f).then(if (row == 1 && place == 0) Modifier.focusRequester(first) else Modifier)) { type(shown) }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(if (isTv) 7.dp else 4.dp)) {
                        Key("⇧", Modifier.weight(1.2f), "Großbuchstabe", isStrong = isShifted) { isShifted = !isShifted }
                        Key(if (showsSigns) "ABC" else "@:/", Modifier.weight(1.4f), if (showsSigns) "Buchstaben" else "Zeichen") { showsSigns = !showsSigns }
                        Key("Leer", Modifier.weight(3.4f), "Leerzeichen") { type(" ") }
                        Key("⌫", Modifier.weight(1.4f), "Löschen", action = ::erase)
                        Key("Fertig", Modifier.weight(2f), isStrong = true, action = onDone)
                    }
                }
            }
        }
    }
    if (isTv) LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}
