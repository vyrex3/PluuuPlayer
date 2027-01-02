package app.pluuu.player.player

import android.content.Context
import android.net.Uri
import android.os.Process
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheKeyFactory
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Lädt große Filme weiter voraus, als in den Arbeitsspeicher passt. Ist der Vorrat des Players voll, geht es ab dort auf den Gerätespeicher weiter, und der Player liest es
 * später von da. Ein Film mit 80 MBit/s braucht für drei Minuten 1,8 GB, ein Fire TV Stick hat für den Player nur etwa 200 MB.
 */
@UnstableApi
class ReadAhead(private val context: Context, private val scope: CoroutineScope) {
    @Volatile
    private var address: String? = null
    private var job: Job? = null
    private var writer: CacheWriter? = null

    /** Bis hierhin hat der Player die Datei selbst gelesen. */
    @Volatile
    private var reached = 0L

    @Volatile
    private var isAtEnd = false

    /** So viele Byte liegen hinter dem Vorrat des Players schon auf dem Gerät. */
    @Volatile
    var stored = 0L
        private set

    private fun key(uri: String) = uri.hashCode().toString()
    private val keys = CacheKeyFactory { key(it.uri.toString()) }

    /** Für den Player: nimmt, was schon auf dem Gerät liegt, sonst kommt es wie immer aus dem Netz. */
    fun reading(upstream: DataSource.Factory): DataSource.Factory {
        val cached = CacheDataSource.Factory().setCache(cache(context)).setCacheKeyFactory(keys).setUpstreamDataSourceFactory(upstream).setCacheWriteDataSinkFactory(null)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        return DataSource.Factory { Watching(cached.createDataSource()) }
    }

    private inner class Watching(private val inner: DataSource) : DataSource by inner {
        private var isFilm = false

        override fun open(spec: DataSpec): Long {
            isFilm = spec.uri.toString() == address
            if (isFilm) reached = spec.position
            return inner.open(spec)
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int = inner.read(buffer, offset, length).also { if (isFilm && it > 0) reached += it }
    }

    /** Ein neuer Film. Was vom letzten noch da ist, kommt weg. null: nicht vorausladen. */
    fun begin(uri: String?) {
        stop()
        address = uri
        reached = 0
        stored = 0
        isAtEnd = false
    }

    /**
     * Läuft mit der Uhr des Players mit.
     * @param isFull Der Player hat so viel geladen, wie in den Arbeitsspeicher passt.
     * @param bytesPerSecond Datenrate des Films.
     */
    fun update(upstream: DataSource.Factory, isFull: Boolean, wantedBytes: Long, bytesPerSecond: Double) {
        val uri = address ?: return
        if (job?.isActive == true || !isFull || isAtEnd) return
        job = scope.launch(quiet) {
            val (cache, name) = cache(context) to key(uri)
            val from = reached
            // Was schon gesehen ist, macht Platz. Ein Stück davor bleibt fürs Zurückspulen.
            for (span in cache.getCachedSpans(name).toList()) if (span.position + span.length < from - KEPT) cache.removeSpan(span)
            val ahead = cache.getCachedLength(name, from, Long.MAX_VALUE).coerceAtLeast(0)
            stored = ahead
            if (ahead >= minOf(wantedBytes, folder(context).usableSpace / 4)) {
                delay(2000)
                return@launch
            }
            val begin = System.currentTimeMillis()
            val source = CacheDataSource.Factory().setCache(cache).setCacheKeyFactory(keys).setUpstreamDataSourceFactory(upstream).createDataSourceForDownloading()
            val spec = DataSpec.Builder().setUri(Uri.parse(uri)).setPosition(from + ahead).setLength(PIECE).build()
            try {
                CacheWriter(source, spec, null, null).also { writer = it }.cache()
                stored = ahead + PIECE
                // Ungebremst nähme das Laden und Schreiben dem Player auf kleinen Geräten die Rechenzeit weg, und der Film ruckelte.
                delay((PIECE / (bytesPerSecond * 2.5) * 1000).toLong() - (System.currentTimeMillis() - begin))
            } catch (_: InterruptedException) {
                // Gestoppt.
            } catch (_: IOException) {
                // Hinter dem Ende der Datei, oder die Quelle erlaubt keine zweite Verbindung. Dann bleibt es beim Arbeitsspeicher.
                isAtEnd = true
            }
        }
    }

    fun stop() {
        address = null
        writer?.cancel()
        writer = null
        val last = job
        last?.cancel()
        job = scope.launch(quiet) {
            last?.join()
            val cache = cache(context)
            for (name in cache.keys.toList()) cache.removeResource(name)
        }
    }

    private companion object {
        const val PIECE = 8L * 1024 * 1024

        /** Ein einzelner Faden, der allem anderen den Vortritt lässt. */
        val quiet = Executors.newSingleThreadExecutor { work ->
            Thread({
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                work.run()
            }, "voraus").apply { isDaemon = true }
        }.asCoroutineDispatcher()

        const val KEPT = 60L * 1024 * 1024
        private var shared: SimpleCache? = null

        fun folder(context: Context) = File(context.cacheDir, "voraus").apply { mkdirs() }

        /** Für einen Ordner darf es nur einen geben. */
        @Synchronized
        fun cache(context: Context): SimpleCache = shared ?: SimpleCache(folder(context), NoOpCacheEvictor(), StandaloneDatabaseProvider(context)).also { shared = it }
    }
}
