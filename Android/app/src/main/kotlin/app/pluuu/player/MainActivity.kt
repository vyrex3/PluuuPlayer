package app.pluuu.player

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.util.Rational
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.view.doOnPreDraw
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import app.pluuu.kit.Handover
import app.pluuu.player.core.AppModel
import app.pluuu.player.views.RootView
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val model: AppModel get() = (application as PluuuApp).model
    private var isInPicture by mutableStateOf(false)
    private var isStill by mutableStateOf(false)
    private val askNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        open(intent)
        PluuuApp.mark("Fenster beginnt")
        setContent { RootView(model, isStill, isInPicture, ::askForNotifications) }
        window.decorView.doOnPreDraw { PluuuApp.mark("Erstes Bild") }
        // Drückt jemand auf seinem Handy die Pfeile, wirkt das hier wie die eigene Fernbedienung.
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                model.connect.keys.collect { key ->
                    dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, key))
                    dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, key))
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    /** Antwort von AniList aus dem Browser, oder die Kamera hat den QR-Code eines Fernsehers gelesen. */
    private fun open(intent: Intent?) {
        val link = intent?.dataString?.takeIf { it.startsWith("pluuuplayer://") } ?: return
        val handover = Handover.read(link)
        if (handover != null) model.handover = handover else model.trackers.links.tryEmit(link)
    }

    override fun onResume() {
        super.onResume()
        // Im Stromsparmodus und bei ausgeschalteten Animationen bewegt sich nichts von selbst.
        val power = getSystemService(POWER_SERVICE) as PowerManager
        isStill = power.isPowerSaveMode || Settings.Global.getFloat(contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        model.downloads.pump()
    }

    override fun onStart() {
        super.onStart()
        model.connect.open()
        // Zurück in der App: Läuft in der Watch Party noch etwas, geht es an der Stelle der anderen weiter.
        if (hasLeftParty) model.party.comeBack()
        hasLeftParty = false
    }

    private var hasLeftParty = false

    override fun onStop() {
        super.onStop()
        isStill = true
        if (isInPicture) return
        // Nur hier anhalten. Die anderen in der Watch Party schauen weiter.
        model.playback.applyPause(true)
        if (model.party.isActive) {
            hasLeftParty = true
            model.party.goAway()
        } else model.connect.close()
    }

    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    // Bild-in-Bild auf Handy und Tablet

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        val playback = model.playback
        if (model.codecs.isTv || Build.VERSION.SDK_INT < 26 || !playback.hasPicture || playback.isPaused || !packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        val size = playback.videoSize
        // Android erlaubt nur Seitenverhältnisse bis 2,39 zu 1.
        val ratio = if (size.height <= 0) Rational(16, 9) else (size.width.toFloat() / size.height).coerceIn(0.42f, 2.38f).let { Rational((it * 1000).toInt(), 1000) }
        runCatching { enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(ratio).build()) }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        isInPicture = isInPictureInPictureMode
    }
}
