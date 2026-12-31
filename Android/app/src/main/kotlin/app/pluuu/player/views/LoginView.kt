package app.pluuu.player.views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.player.core.Formats
import app.pluuu.player.core.attempt
import app.pluuu.player.design.BusyRing
import app.pluuu.player.design.Field
import app.pluuu.player.design.Flow
import app.pluuu.player.design.Lettering
import app.pluuu.player.design.LocalIsTv
import app.pluuu.player.design.Mascot
import app.pluuu.player.design.QrCode
import app.pluuu.player.design.Symbols
import app.pluuu.player.design.ThemedButton
import app.pluuu.player.design.ThemedPanel
import app.pluuu.player.design.Words
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Erst der Server, dann Quick Connect oder Name und Passwort. Das Passwort wird nie gespeichert. */
@Composable
fun LoginView() {
    val app = LocalApp.current
    val scope = rememberCoroutineScope()
    val address = rememberTextFieldState()
    val name = rememberTextFieldState()
    // Absichtlich nicht dauerhaft gemerkt.
    val password = remember { TextFieldState() }
    var accounts by remember { mutableStateOf(app.accounts()) }
    var server by remember { mutableStateOf<Pair<JellyfinClient, String>?>(null) }
    var code by remember { mutableStateOf<String?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf(app.loginNotice.also { app.loginNotice = null }) }

    // Warum es gerade keinen Code gibt. Die App versucht es trotzdem weiter.
    var codeFailure by remember { mutableStateOf<String?>(null) }
    fun work(action: suspend () -> Unit) {
        if (isWorking) return
        isWorking = true
        failure = null
        scope.launch {
            try {
                action()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failure = Formats.errorText(error)
            }
            isWorking = false
        }
    }
    fun connect() = work {
        val (client, info) = JellyfinClient.discover(address.text.toString(), app.info)
        server = client to (info.serverName ?: "Jellyfin")
    }
    fun signIn() = server?.let { (client, title) -> work { app.signedIn(client.signIn(name.text.trim().toString(), password.text.toString()), title) } }

    // Quick Connect läuft nebenbei: Am Fernseher tippt niemand gern ein Passwort.
    LaunchedEffect(server) {
        code = null
        codeFailure = null
        val (client, title) = server ?: return@LaunchedEffect
        if (!client.isQuickConnectEnabled()) return@LaunchedEffect
        while (true) {
            val state = try {
                client.startQuickConnect()
            } catch (error: JellyfinException) {
                code = null
                codeFailure = "Der Server gibt gerade keinen Code für Quick Connect heraus. ${Formats.errorText(error)}"
                delay(5000)
                continue
            }
            codeFailure = null
            code = state.code
            // Nach einigen Minuten verfällt der Code, dann holt die App einen neuen.
            repeat(90) {
                delay(3000)
                val now = attempt { client.quickConnectState(state.secret) }
                if (now?.authenticated == true) {
                    attempt { client.signIn(state.secret) }?.let { return@LaunchedEffect app.signedIn(it, title) }
                }
            }
        }
    }

    val panel = @Composable {
        ThemedPanel(Modifier.fillMaxWidth(), 18.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val found = server
                if (found == null) {
                    if (accounts.isNotEmpty()) {
                        Words("Gemerkte Konten", size = 18.sp, weight = FontWeight.Black)
                        accounts.forEach { account ->
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                ThemedButton("${account.name} · ${account.server}", account.use, Modifier.weight(1f), symbol = Symbols.Person)
                                ThemedButton(null, {
                                    account.forget()
                                    accounts = app.accounts()
                                }, symbol = Symbols.Close, label = "${account.name} vergessen")
                            }
                        }
                    }
                    Words("Jellyfin-Server", size = 18.sp, weight = FontWeight.Black)
                    Field(
                        address, "Adresse, z. B. 192.168.1.5:8096", Modifier.fillMaxWidth(),
                        KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go), { if (address.text.isNotBlank()) connect() },
                    )
                    ThemedButton("Verbinden", ::connect, isProminent = true, isEnabled = address.text.isNotBlank() && !isWorking)
                } else {
                    Words(found.second, size = 18.sp, weight = FontWeight.Black)
                    if (found.first.baseUrl.startsWith("http://")) Words(
                        "Die Verbindung ist unverschlüsselt. Im eigenen Heimnetz ist das üblich, unterwegs solltest du HTTPS verwenden.", size = 13.sp, opacity = 0.8f,
                    )
                    code?.let {
                        if (LocalIsTv.current) {
                            Words("Mit dem Handy anmelden", weight = FontWeight.ExtraBold)
                            Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
                                QrCode(found.first.quickConnectPage(it), "QR-Code zum Anmelden mit dem Handy", 170.dp)
                                Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                                    Words("Scanne den Code mit der Kamera. Melde dich dort bei Jellyfin an und bestätige.", size = 13.sp)
                                    Words(it, size = 34.sp, weight = FontWeight.Black)
                                    Words("Oder gib ihn in Jellyfin auf einem angemeldeten Gerät unter Quick Connect ein.", size = 12.sp, opacity = 0.8f)
                                }
                            }
                        } else {
                            Words("Quick Connect", weight = FontWeight.ExtraBold)
                            Words(it, size = 38.sp, weight = FontWeight.Black)
                            Words("Gib den Code in Jellyfin auf einem angemeldeten Gerät unter Quick Connect ein.", size = 13.sp, opacity = 0.8f)
                        }
                    }
                    codeFailure?.let { Words(it, size = 13.sp, weight = FontWeight.Bold) }
                    Words("Mit Passwort", weight = FontWeight.ExtraBold)
                    Field(
                        name, "Benutzername", Modifier.fillMaxWidth(),
                        KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Text, imeAction = ImeAction.Next),
                    )
                    Field(
                        password, "Passwort", Modifier.fillMaxWidth(), KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
                        { if (name.text.isNotBlank()) signIn() }, isSecret = true,
                    )
                    Flow(12.dp) {
                        ThemedButton("Anmelden", { signIn() }, isProminent = true, symbol = Symbols.PersonCheck, isEnabled = name.text.isNotBlank() && !isWorking)
                        ThemedButton("Anderer Server", { server = null })
                    }
                }
                if (isWorking) BusyRing(28.dp)
                failure?.let { Words(it, weight = FontWeight.Bold) }
            }
        }
    }
    Box(Modifier.fillMaxSize().safeDrawingPadding().imePadding(), Alignment.Center) {
        // Am Fernseher nebeneinander, damit das Eingabefeld über der Tastatur sichtbar bleibt.
        if (LocalIsTv.current) Row(Modifier.padding(horizontal = 48.dp), Arrangement.spacedBy(40.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
                Mascot(170.dp)
                Lettering("Pluuu Player", 38.sp)
            }
            Box(Modifier.weight(1.2f).verticalScroll(rememberScrollState()).padding(vertical = 20.dp, horizontal = 8.dp)) { panel() }
        } else Column(
            Modifier.verticalScroll(rememberScrollState()).padding(22.dp).widthIn(max = 520.dp).fillMaxWidth(), Arrangement.spacedBy(18.dp), Alignment.CenterHorizontally,
        ) {
            Mascot(160.dp)
            Lettering("Pluuu Player", 36.sp)
            panel()
        }
    }
}
