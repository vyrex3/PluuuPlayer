package app.pluuu.player.views

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.Handover
import app.pluuu.kit.TrackerException
import app.pluuu.kit.TrackerFailure
import app.pluuu.kit.command
import app.pluuu.kit.devices
import app.pluuu.player.core.Formats
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Sheet
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.Words
import java.util.concurrent.CancellationException
import kotlinx.coroutines.launch

/** Erscheint auf dem Handy, nachdem die Kamera den QR-Code eines Fernsehers gelesen hat. */
@Composable
fun HandoverDialog(handover: Handover) {
    val (app, client) = LocalApp.current to LocalClient.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isWorking by remember(handover) { mutableStateOf(false) }
    var isDone by remember(handover) { mutableStateOf(false) }
    var failure by remember(handover) { mutableStateOf<String?>(null) }
    val (service, screen) = handover.service.name to handover.deviceName
    val isKnown = handover.service.sharesSignIn && app.trackers.isConnected(handover.service)
    fun send() {
        isWorking = true
        failure = null
        scope.launch {
            try {
                suspend fun signIn() = app.trackers.signInWithBrowser(handover.service) { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(it))) } }
                val token = if (handover.service.sharesSignIn) {
                    if (!app.trackers.isConnected(handover.service)) app.trackers.connect(handover.service, signIn())
                    app.trackers.token(handover.service) ?: throw TrackerException(TrackerFailure.SignedOut)
                } else signIn()
                val device = client.devices().firstOrNull { it.deviceId == handover.deviceId }
                if (device == null) failure = "Der Fernseher ist gerade nicht erreichbar. Er muss am selben Jellyfin-Server angemeldet sein und den Code noch zeigen."
                else {
                    client.command(device, "DisplayMessage", "Header" to Handover.HEADER, "Text" to handover.seal(token), "TimeoutMs" to "1000")
                    isDone = true
                }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
            isWorking = false
        }
    }
    Sheet({ app.handover = null }) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Words(if (isDone) "Fertig" else "Am Fernseher anmelden", size = 20.sp, weight = FontWeight.Black)
            Words(
                when {
                    isDone -> "„$screen“ ist jetzt bei $service angemeldet."
                    isKnown -> "Deine Anmeldung bei $service von diesem Handy auf „$screen“ übernehmen?"
                    else -> "Melde dich hier bei $service an. „$screen“ übernimmt es dann."
                },
            )
            failure?.let { Words(it, weight = FontWeight.Bold) }
            if (isWorking) BusyRing(26.dp)
            Flow(12.dp) {
                if (!isDone) ThemedButton(if (isKnown) "Übernehmen" else "Bei $service anmelden", ::send, isProminent = true, symbol = Symbols.PersonCheck, isEnabled = !isWorking)
                ThemedButton(if (isDone) "Schließen" else "Abbrechen", { app.handover = null }, isProminent = isDone)
            }
        }
    }
}
