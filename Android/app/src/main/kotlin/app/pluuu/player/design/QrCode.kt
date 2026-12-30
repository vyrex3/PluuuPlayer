package app.pluuu.player.design

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.google.zxing.qrcode.encoder.Encoder
import kotlin.math.ceil

/** QR-Code auf hellem Grund, damit ihn jede Kamera erkennt, auch bei dunklen Stilen. */
@Composable
fun QrCode(text: String, label: String, size: Dp = 210.dp, modifier: Modifier = Modifier) {
    val code = remember(text) { Encoder.encode(text, ErrorCorrectionLevel.M).matrix }
    Canvas(modifier.semantics { contentDescription = label }.size(size).background(Color.White, rounded(12f)).padding(size * 0.08f)) {
        val module = this.size.width / code.width
        for (row in 0 until code.height) for (column in 0 until code.width) if (code[column, row].toInt() == 1) {
            // Auf ganze Punkte gerundet, sonst bleiben zwischen den Kästchen helle Linien stehen.
            val (left, top) = (column * module).toInt().toFloat() to (row * module).toInt().toFloat()
            drawRect(Color.Black, Offset(left, top), Size(ceil((column + 1) * module) - left, ceil((row + 1) * module) - top))
        }
    }
}
