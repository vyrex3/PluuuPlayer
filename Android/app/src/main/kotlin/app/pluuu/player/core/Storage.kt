package app.pluuu.player.core

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Log
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinJson
import app.pluuu.kit.TrackerException
import app.pluuu.kit.VersionInfo
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.ProviderException
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.serializer

/** Fehlen gespeicherten Werten neue Felder, gelten deren Vorgaben. So überstehen sie jedes Update. */
internal val storeJson = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    encodeDefaults = false
}

/** Orte auf dem Gerät. */
object Folders {
    lateinit var settings: File
        private set
    lateinit var cache: File
        private set
    lateinit var downloads: File
        private set

    fun open(context: Context) {
        settings = File(context.filesDir, "einstellungen").apply { mkdirs() }
        cache = File(context.cacheDir, "listen").apply { mkdirs() }
        // Eigener Ordner der App, dafür braucht sie keine Berechtigung. Beim Entfernen der App verschwindet er mit.
        downloads = File(context.getExternalFilesDir(null) ?: context.filesDir, "Downloads").apply { mkdirs() }
    }

    /** Eigener Ordner für Prüfungen ohne Gerät. */
    internal fun use(folder: File) {
        settings = File(folder, "einstellungen").apply { mkdirs() }
        cache = File(folder, "listen").apply { mkdirs() }
        downloads = File(folder, "Downloads").apply { mkdirs() }
    }
}

/** Schreibt erst eine zweite Datei. Geht das Gerät aus, bleibt so die alte erhalten. */
internal fun File.replaceWith(data: ByteArray) {
    val next = File(parentFile, "$name.neu")
    try {
        next.writeBytes(data)
        if (!next.renameTo(this)) {
            delete()
            next.renameTo(this)
        }
    } catch (_: IOException) {
        next.delete()
    }
}

object Preferences {
    fun <T> load(key: String, serializer: KSerializer<T>): T? = try {
        storeJson.decodeFromString(serializer, File(Folders.settings, "$key.json").readText())
    } catch (_: IOException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    fun <T> save(key: String, serializer: KSerializer<T>, value: T) = File(Folders.settings, "$key.json").replaceWith(storeJson.encodeToString(serializer, value).toByteArray())
    inline fun <reified T> load(key: String): T? = load(key, serializer<T>())
    inline fun <reified T> save(key: String, value: T) = save(key, serializer<T>(), value)
}

/** Speichert Anmeldungen verschlüsselt. Den Schlüssel verwahrt Android, er verlässt das Gerät nie. */
object Vault {
    private const val STORE = "AndroidKeyStore"
    private const val NAME = "pluuu-anmeldung"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(NAME, null) as? SecretKey)?.let { return it }
        val maker = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        maker.init(
            KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build(),
        )
        return maker.generateKey()
    }

    private fun file(account: String) = File(Folders.settings, "$account.geheim")

    fun read(account: String): String? = try {
        val data = file(account).readBytes()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 1, data[0].toInt()))
        val start = 1 + data[0]
        String(cipher.doFinal(data, start, data.size - start))
    } catch (_: IOException) {
        null
    } catch (_: GeneralSecurityException) {
        null
    } catch (_: IndexOutOfBoundsException) {
        null
    } catch (_: ProviderException) {
        null
    }

    /** Der Schlüsselspeicher mancher Geräte fällt aus. Dann gilt die Anmeldung nur, bis die App endet, statt dass sie abstürzt. */
    fun write(account: String, text: String) = try {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        file(account).replaceWith(byteArrayOf(cipher.iv.size.toByte()) + cipher.iv + cipher.doFinal(text.toByteArray()))
    } catch (error: GeneralSecurityException) {
        Log.w("Pluuu", "Nicht gespeichert", error)
        delete(account)
    } catch (error: ProviderException) {
        Log.w("Pluuu", "Nicht gespeichert", error)
        delete(account)
    }

    fun delete(account: String) {
        file(account).delete()
    }

    inline fun <reified T> load(account: String): T? = read(account)?.let {
        try {
            Json.decodeFromString<T>(it)
        } catch (_: SerializationException) {
            null
        }
    }

    inline fun <reified T> save(account: String, value: T) = write(account, Json.encodeToString(serializer<T>(), value))
}

internal val background = CoroutineScope(SupervisorJob() + Dispatchers.IO)

/** Merkt sich geladene Listen. Beim nächsten Öffnen stehen sie sofort da, bis der Server antwortet. */
object DiskCache {
    fun file(key: String) = File(Folders.cache, key.filter { it.isLetterOrDigit() || it == '-' } + ".json")

    suspend inline fun <reified T> load(key: String): T? = withContext(Dispatchers.IO) {
        try {
            JellyfinJson.decodeFromString<T>(file(key).readText())
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    inline fun <reified T> save(key: String, value: T) = saveText(key) { JellyfinJson.encodeToString(serializer<T>(), value) }

    fun saveText(key: String, text: () -> String) {
        background.launch { file(key).replaceWith(text().toByteArray()) }
    }

    fun age(key: String): Long = System.currentTimeMillis() - file(key).lastModified()
    fun clear() = Folders.cache.listFiles()?.forEach { it.delete() }
}

object Formats {
    /** Spielzeit als "4:05" oder "1:23:45". */
    fun playbackTime(seconds: Double): String {
        if (!seconds.isFinite() || seconds < 0) return "–:––"
        val whole = seconds.toLong()
        val (hours, minutes, rest) = Triple(whole / 3600, whole / 60 % 60, whole % 60)
        return if (hours > 0) "%d:%02d:%02d".format(hours, minutes, rest) else "%d:%02d".format(minutes, rest)
    }

    /** Spieldauer als "1 Std. 42 Min.". */
    fun shortDuration(seconds: Double): String {
        val minutes = Math.round(seconds / 60)
        return if (minutes < 60) "$minutes Min." else if (minutes % 60 == 0L) "${minutes / 60} Std." else "${minutes / 60} Std. ${minutes % 60} Min."
    }

    fun fileSize(bytes: Long): String = when {
        bytes >= 1_000_000_000 -> "%.2f GB".format(Locale.GERMANY, bytes / 1e9)
        bytes >= 1_000_000 -> "%.1f MB".format(Locale.GERMANY, bytes / 1e6)
        else -> "${bytes / 1000} KB"
    }

    private val clock = DateTimeFormatter.ofPattern("HH:mm")
    fun clock(time: Instant?): String = time?.atZone(ZoneId.systemDefault())?.format(clock) ?: "–"

    /** "Heute, 20:15", "Morgen, 20:15", "Mi., 20:15" oder "3. Jan.". */
    fun upcoming(seconds: Long, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val time = Instant.ofEpochSecond(seconds).atZone(zone)
        val hour = time.format(clock)
        return when (ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), time.toLocalDate())) {
            0L -> "Heute, $hour"
            1L -> "Morgen, $hour"
            in 2L..6L -> time.format(DateTimeFormatter.ofPattern("EEE", Locale.GERMANY)) + ", $hour"
            else -> time.format(DateTimeFormatter.ofPattern("d. MMM", Locale.GERMANY))
        }
    }

    private val weekday = DateTimeFormatter.ofPattern("EEE, d. MMM", Locale.GERMANY)

    /** „Heute", „Morgen" oder „Mi., 31. Dez.". */
    fun day(time: Instant?): String {
        val date = time?.atZone(ZoneId.systemDefault())?.toLocalDate() ?: return "–"
        return when (date.toEpochDay() - java.time.LocalDate.now().toEpochDay()) {
            0L -> "Heute"
            1L -> "Morgen"
            -1L -> "Gestern"
            else -> date.format(weekday)
        }
    }

    fun trackerError(error: Exception?): String = if (error is TrackerException) error.message.orEmpty() else "Keine Verbindung zum Dienst."

    /** "Deutsch" für "de" oder "ger". */
    fun language(code: String?): String? = VersionInfo.languageCode(code)?.let { Locale.forLanguageTag(it.lowercase()).getDisplayLanguage(Locale.GERMAN).replaceFirstChar(Char::uppercase) }

    /** Nie eine rohe technische Meldung zeigen. */
    fun errorText(error: Throwable): String = when (error) {
        is CancellationException -> throw error
        is JellyfinException, is TrackerException -> error.message.orEmpty()
        is IOException -> "Keine Verbindung zum Server."
        else -> "Etwas ist schiefgegangen. (${error.javaClass.simpleName})"
    }
}
