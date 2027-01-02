package app.pluuu.kit

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.Request

/** Die neueste veröffentlichte Version bei GitHub. */
@Serializable
data class AppRelease(@SerialName("tag_name") val tag: String, val assets: List<Asset> = emptyList()) {
    /** @param digest Prüfsumme, die GitHub nennt: „sha256:…“. */
    @Serializable
    data class Asset(val name: String, @SerialName("browser_download_url") val address: String, val size: Long = 0, val digest: String? = null)

    val version: String get() = tag.removePrefix("v")
    fun asset(name: String): Asset? = assets.firstOrNull { it.name == name && it.address.startsWith("https://github.com/$REPO/") }
    fun isNewerThan(current: String): Boolean {
        val (mine, other) = numbers(version) to numbers(current)
        for (index in 0 until maxOf(mine.size, other.size)) {
            val (a, b) = mine.getOrElse(index) { 0 } to other.getOrElse(index) { 0 }
            if (a != b) return a > b
        }
        return false
    }

    companion object {
        const val REPO = "vyrex3/PluuuPlayer"
        private val json = Json { ignoreUnknownKeys = true }
        private fun numbers(text: String) = text.split('.').map { part -> part.takeWhile { it.isDigit() }.toIntOrNull() ?: 0 }
        fun parse(text: String): AppRelease = json.decodeFromString(serializer(), text)
        suspend fun latest(): AppRelease {
            val response = SharedHttp.newCall(Request.Builder().url("https://api.github.com/repos/$REPO/releases/latest").header("Accept", "application/vnd.github+json").build()).await()
            val isGood = response.isSuccessful
            val text = response.text()
            if (!isGood) throw java.io.IOException("GitHub ${response.code}")
            return parse(text)
        }
    }
}
