package app.pluuu.player

import android.app.Application
import app.pluuu.kit.SharedHttp
import app.pluuu.player.core.AppModel
import app.pluuu.player.core.Folders
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.disk.directory
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade

class PluuuApp : Application(), SingletonImageLoader.Factory {
    lateinit var model: AppModel
        private set

    override fun onCreate() {
        super.onCreate()
        Folders.open(this)
        model = AppModel(this)
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader = ImageLoader.Builder(context).components { add(OkHttpNetworkFetcherFactory({ SharedHttp })) }
        .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.2).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("bilder")).maxSizeBytes(300L * 1024 * 1024).build() }.crossfade(180).build()
}
