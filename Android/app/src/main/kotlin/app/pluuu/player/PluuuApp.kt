package app.pluuu.player

import android.app.ActivityManager
import android.app.Application
import android.os.Process
import android.os.SystemClock
import android.util.Log
import app.pluuu.kit.SharedHttp
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Folders
import app.pluuu.player.design.BackdropPace
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.disk.directory
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.allowRgb565
import coil3.request.crossfade

class PluuuApp : Application(), SingletonImageLoader.Factory {
    lateinit var model: AppModel
        private set

    override fun onCreate() {
        super.onCreate()
        mark("App beginnt")
        BackdropPace.isSaving = isWeak
        Folders.open(this)
        model = AppModel(this)
        mark("Daten geladen")
    }

    companion object {
        /** Wie lange der Start bis hierher gedauert hat. `tempo-test.py` liest es aus dem Protokoll. */
        fun mark(step: String) {
            Log.i("PluuuStart", "$step ${SystemClock.uptimeMillis() - Process.getStartUptimeMillis()} ms")
        }
    }

    /** Wenig Arbeitsspeicher, wie bei vielen Fire TV Sticks. Dort sparen Bilder und Hintergrund, damit das Blättern flüssig bleibt. */
    private val isWeak by lazy {
        val manager = getSystemService(ActivityManager::class.java)
        manager.isLowRamDevice || ActivityManager.MemoryInfo().also(manager::getMemoryInfo).totalMem < 2_300_000_000
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader = ImageLoader.Builder(context).components { add(OkHttpNetworkFetcherFactory({ SharedHttp })) }
        .memoryCache { MemoryCache.Builder().maxSizePercent(context, if (isWeak) 0.15 else 0.2).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("bilder")).maxSizeBytes(300L * 1024 * 1024).build() }
        // Bilder ohne Durchsichtigkeit brauchen so nur den halben Speicher.
        .allowRgb565(isWeak).crossfade(if (isWeak) 0 else 180).build()
}
