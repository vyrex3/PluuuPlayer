package app.pluuu.player.core

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.FileProvider
import app.pluuu.kit.AppRelease
import app.pluuu.kit.SharedHttp
import app.pluuu.kit.await
import app.pluuu.player.BuildConfig
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.Request

/** Sucht bei GitHub nach einer neuen Version, lädt sie und gibt sie an Android weiter. Installiert wird erst, wenn man dort zustimmt. */
class UpdateCenter(private val context: Context, private val scope: CoroutineScope) {
    @Serializable
    private data class Saved(val asked: String = "")

    /** Neuere Version, falls es eine gibt. */
    var release by mutableStateOf<AppRelease?>(null)
        private set

    /** 0 bis 1, solange sie lädt. */
    var progress by mutableStateOf<Float?>(null)
        private set
    var message by mutableStateOf<String?>(null)
        private set

    /** true: Danach wurde noch nicht gefragt. */
    var isOffered by mutableStateOf(false)
    private val folder = File(context.cacheDir, "neu")

    /** Nur mit einem Kabel und Entwicklerrechten zu ändern: Damit prüft der Emulator den ganzen Weg, solange es noch nichts Neueres gibt. */
    private val current = Settings.Global.getString(context.contentResolver, "pluuu_version") ?: BuildConfig.VERSION_NAME

    fun look(isAsked: Boolean = false) {
        if (isAsked) message = "Wird gesucht …"
        scope.launch {
            val found = attempt {
                try {
                    AppRelease.latest()
                } catch (error: Exception) {
                    // Ohne den Grund lässt sich im Nachhinein nicht sagen, ob GitHub, das Netz oder die App schuld war.
                    if (error !is CancellationException) Log.w("PluuuUpdate", "${error::class.java.simpleName}: ${error.message?.take(300)}")
                    throw error
                }
            }
            release = found?.takeIf { it.isNewerThan(current) && it.asset(FILE) != null }
            message = if (!isAsked || release != null) null else if (found == null) "GitHub antwortet gerade nicht." else "Du hast die neueste Version."
            val version = release?.version
            if (version == null) {
                // Ist die neue Version installiert, braucht niemand mehr ihre Datei.
                if (found != null) withContext(Dispatchers.IO) { folder.deleteRecursively() }
            } else if (!isAsked && Preferences.load<Saved>("aktualisierung")?.asked != version) {
                // Nach jeder Version nur einmal. In den Einstellungen steht sie weiter.
                Preferences.save("aktualisierung", Saved(version))
                isOffered = true
            }
        }
    }

    fun install() {
        val asset = release?.asset(FILE) ?: return
        if (progress != null) return
        progress = 0f
        message = null
        scope.launch {
            try {
                open(download(asset))
            } catch (error: CancellationException) {
                throw error
            } catch (_: IOException) {
                message = "Das Laden hat nicht geklappt. Versuch es später noch einmal."
            } finally {
                progress = null
            }
        }
    }

    private suspend fun download(asset: AppRelease.Asset): File = withContext(Dispatchers.IO) {
        folder.mkdirs()
        val file = File(folder, FILE)
        val wanted = asset.digest?.removePrefix("sha256:")
        // Hat jemand die Installation abgebrochen, liegt die Datei noch da.
        if (wanted != null && file.length() == asset.size && sum(file) == wanted) return@withContext file
        val response = SharedHttp.newCall(Request.Builder().url(asset.address).build()).await()
        response.use {
            if (!it.isSuccessful) throw IOException("GitHub ${it.code}")
            val source = it.body.byteStream()
            file.outputStream().use { target ->
                val buffer = ByteArray(1 shl 16)
                var (done, shown) = 0L to 0f
                while (true) {
                    ensureActive()
                    val count = source.read(buffer)
                    if (count < 0) break
                    target.write(buffer, 0, count)
                    done += count
                    val part = if (asset.size > 0) (done.toFloat() / asset.size).coerceAtMost(1f) else 0f
                    if (part - shown >= 0.02f) {
                        shown = part
                        withContext(Dispatchers.Main) { progress = part }
                    }
                }
            }
        }
        if (asset.size > 0 && file.length() != asset.size || wanted != null && sum(file) != wanted) {
            file.delete()
            throw IOException("Datei unvollständig")
        }
        file
    }

    private fun sum(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { source ->
            val buffer = ByteArray(1 shl 16)
            while (true) {
                val count = source.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** Android prüft selbst, dass die neue Fassung denselben Schlüssel trägt, und fragt vor dem Installieren. */
    private fun open(file: File) {
        val address = FileProvider.getUriForFile(context, "${context.packageName}.dateien", file)
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(address, "application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            message = "Dieses Gerät lässt die Installation hier nicht zu. Lade die APK von github.com/${AppRelease.REPO}."
        }
    }

    private companion object {
        const val FILE = "PluuuPlayer-Android.apk"
    }
}
