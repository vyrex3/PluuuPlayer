package app.pluuu.kit

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Eine Figur aus einem Anime.
 * @param powers Was sie kann, auf Englisch. null, wenn der Text nichts dazu sagt.
 * @param about Wer sie ist, auf Englisch und ohne verratene Wendungen.
 */
@Serializable
data class AnimeCharacter(
    val id: Int, val name: String, val nativeName: String? = null, val image: String? = null, val isMain: Boolean = false, val voice: String? = null,
    val facts: List<CharacterFact> = emptyList(), val powers: String? = null, val about: String? = null,
    /** Wie viele Mitglieder von AniList die Figur zu ihren Lieblingen zählen. */
    val favourites: Int? = null,
    /** Je Sprache eine Stimme, Japanisch und Deutsch zuerst. */
    val voices: List<CharacterVoice> = emptyList(),
    /** Der ganze Text auf Englisch, Absatz für Absatz. Verratene Wendungen sind gekennzeichnet. */
    val story: List<StoryPart> = emptyList(),
)

@Serializable
data class CharacterVoice(val name: String, val language: String, val image: String? = null)

@Serializable
data class StoryPart(val text: String, val isSpoiler: Boolean = false)

@Serializable
data class CharacterFact(val label: String, val value: String)

/** Liest aus dem Text einer Figur, was sie kann. AniList schreibt vorn Angaben wie „__Cursed Technique:__ Limitless" und danach Sätze. */
object CharacterText {
    data class Reading(val facts: List<CharacterFact> = emptyList(), val powers: String? = null, val about: String? = null)

    /** Längster Text auf einer Karte. Mehr liest dort niemand. */
    const val LONGEST = 320

    private val spoiler = Regex("~!.*?(!~|$)", RegexOption.DOT_MATCHES_ALL)
    private val link = Regex("\\[([^\\]]*)\\]\\([^)]*\\)")
    private val field = Regex("^\\s*(?:__|\\*\\*)\\s*([^:_*]{2,40}?)\\s*:?\\s*(?:__|\\*\\*)\\s*:?\\s*(.+?)\\s*$")
    private val marks = Regex("__|\\*\\*|~~~|(?<!\\w)[_*](?=\\w)|(?<=\\w)[_*](?!\\w)")
    private val sentenceEnd = Regex("(?<=[.!?…])\\s+(?=[\"“‘(]?[A-Z0-9])|(?<=[.!?…][\"”’)])\\s+(?=[\"“‘(]?[A-Z0-9])")
    private val abbreviation = Regex("\\b(Mr|Mrs|Ms|Dr|St|Jr|Sr|No|vs)\\.$")

    /** Angaben, die eine Kraft nennen. */
    private val powerField = Regex(
        "technique|abilit|power|quirk|devil fruit|magic|nen\\b|haki|stand\\b|breathing|element|weapon|jutsu|kekkei|zanpakut|bankai|shikai|skill|spell|alchem|titan|noble phantasm|class\\b|sacred gear|geass|curse|" +
            "semblance|vision|affinity|talent|specialt|fighting style|ki\\b",
        RegexOption.IGNORE_CASE,
    )
    private val powerWord = Regex(
        "\\b(abilit(y|ies)|powers?|powerful|quirk|devil fruit|techniques?|magic(al)?|spells?|nen|haki|jutsu|sharingan|chakra|cursed energy|cursed techniques?|domain expansion|breathing|zanpakut\\w*|bankai|alchem\\w+|titan|" +
            "superhuman|strength|strongest|swords?(man|manship|woman)?|speed|reflexes|telepath\\w*|telekine\\w*|teleport\\w*|regenerat\\w*|immortal\\w*|transform\\w*|summon\\w*|manipulat\\w+|control(s|led)? (over|the)|" +
            "skilled|skills?|martial arts?|fighter|fighting|combat|sniper|marksman\\w*|genius|intellect|prodigy|weapons?|blades?|aura|energy|elemental|flames?|lightning|psychic|geass|mages?|mana|wizards?|witch(es)?|sorcer\\w*|warriors?|knights?|archers?|assassins?|ninjas?|fights?|wield(s|ing)?)\\b",
        RegexOption.IGNORE_CASE,
    )

    private val labels = mapOf(
        "species" to "Art", "race" to "Art", "occupation" to "Beruf", "occupations" to "Beruf", "affiliation" to "Zugehörigkeit", "affiliations" to "Zugehörigkeit", "grade" to "Grad", "rank" to "Rang",
        "cursed technique" to "Fluchtechnik", "cursed techniques" to "Fluchtechnik", "quirk" to "Macke", "devil fruit" to "Teufelsfrucht", "ability" to "Fähigkeit", "abilities" to "Fähigkeiten", "power" to "Kraft",
        "powers" to "Kräfte", "weapon" to "Waffe", "weapons" to "Waffen", "magic" to "Magie", "element" to "Element", "bounty" to "Kopfgeld", "class" to "Klasse", "position" to "Position", "height" to "Größe",
        "breathing style" to "Atemtechnik", "nen type" to "Nen-Art", "skill" to "Können", "skills" to "Können", "team" to "Team", "clan" to "Clan", "status" to "Status", "stand" to "Stand", "haki" to "Haki", "titan" to "Titan",
    )

    fun read(description: String?): Reading {
        if (description.isNullOrBlank()) return Reading()
        val text = link.replace(spoiler.replace(TrackerCatalog.plainText(description).orEmpty(), ""), "$1")
        val facts = mutableListOf<CharacterFact>()
        val powers = mutableListOf<CharacterFact>()
        val sentences = mutableListOf<String>()
        for (line in text.split('\n')) {
            val match = field.find(line)
            if (match == null) {
                sentences += sentences(clean(line))
                continue
            }
            val label = match.groupValues[1].trim()
            val value = clean(match.groupValues[2]).trimEnd('&', ',', ' ')
            if (value.isEmpty() || value.length > 160) continue
            (if (powerField.containsMatchIn(label)) powers else facts) += CharacterFact(labels[label.lowercase()] ?: label, value)
        }
        val (able, about) = sentences.partition { powerWord.containsMatchIn(it) }
        // Ohne einen Satz über Kräfte steht dort nichts. Erfinden darf die App nichts.
        val said = joined(powers.map { "${it.label}: ${it.value}" + if (it.value.last() in ".!?") "" else "." } + able)
        return Reading(facts.take(4), said, joined(about.ifEmpty { able }))
    }

    private val hidden = Regex("~!(.*?)(?:!~|$)", RegexOption.DOT_MATCHES_ALL)

    /** Der ganze Text ohne die kurzen Angaben. Was etwas verrät, steht in eigenen Teilen. */
    fun story(description: String?): List<StoryPart> = buildList {
        val text = link.replace(TrackerCatalog.plainText(description).orEmpty(), "$1")
        var start = 0
        var label = ""
        fun isText(line: String) = line.any { it.isLetterOrDigit() }
        fun tell(shown: String) {
            label = ""
            for (line in shown.split('\n')) {
                val clean = clean(line)
                val name = field.find(line)?.groupValues?.get(1)?.trim() ?: clean.takeIf { it.endsWith(':') }?.trimEnd(':', ' ')
                label = name?.let { "${labels[it.lowercase()] ?: it}: " }.orEmpty()
                if (name == null && isText(clean)) add(StoryPart(clean))
            }
        }
        for (match in hidden.findAll(text)) {
            tell(text.substring(start, match.range.first))
            val secret = match.groupValues[1].split('\n').map(::clean).filter(::isText).joinToString("\n")
            // „Combat Style: Water & ~!Sun!~": Der Name der Angabe gehört auch vor den verdeckten Teil.
            if (secret.isNotEmpty()) add(StoryPart(label + secret, true))
            start = match.range.last + 1
        }
        tell(text.substring(start))
    }

    private val languages = mapOf(
        "Japanese" to "Japanisch", "German" to "Deutsch", "English" to "Englisch", "Spanish" to "Spanisch", "French" to "Französisch", "Italian" to "Italienisch", "Portuguese" to "Portugiesisch",
        "Korean" to "Koreanisch", "Chinese" to "Chinesisch", "Hungarian" to "Ungarisch", "Hebrew" to "Hebräisch",
    )

    /** Je Sprache die erste Stimme. Japanisch, Deutsch und Englisch stehen vorn. */
    internal fun voices(all: List<CharacterVoice>): List<CharacterVoice> {
        val first = listOf("Japanisch", "Deutsch", "Englisch")
        return all.map { it.copy(language = languages[it.language] ?: it.language) }.distinctBy { it.language }.sortedBy { voice -> first.indexOf(voice.language).takeIf { it >= 0 } ?: first.size }
    }

    private val spaces = Regex("\\s+")
    private fun clean(text: String) = spaces.replace(marks.replace(text, ""), " ").trim()

    private fun sentences(line: String): List<String> = buildList {
        var waiting = ""
        for (part in line.split(sentenceEnd)) {
            waiting = if (waiting.isEmpty()) part else "$waiting $part"
            if (abbreviation.containsMatchIn(waiting)) continue
            if (waiting.isNotEmpty()) add(waiting)
            waiting = ""
        }
        if (waiting.isNotEmpty()) add(waiting)
    }

    /** So viele ganze Sätze, wie auf die Karte passen. */
    private fun joined(sentences: List<String>): String? {
        val text = StringBuilder()
        for (sentence in sentences) {
            if (text.isNotEmpty() && text.length + sentence.length + 1 > LONGEST) break
            if (text.isNotEmpty()) text.append(' ')
            text.append(sentence)
        }
        return when {
            text.isEmpty() -> null
            text.length <= LONGEST -> text.toString()
            else -> text.substring(0, LONGEST - 1).trimEnd() + "…"
        }
    }
}

private operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.get(name)
private fun JsonElement?.text(name: String): String? = (this[name] as? JsonPrimitive)?.takeIf { it.isString }?.content
private fun JsonElement?.number(name: String): Int? = (this[name] as? JsonPrimitive)?.doubleOrNull?.toInt()
private fun JsonElement?.list(name: String): List<JsonElement> = (this[name] as? JsonArray).orEmpty()

private fun parsed(json: String): JsonElement? = try {
    Json.parseToJsonElement(json)
} catch (_: SerializationException) {
    null
}

/** Holt die Figuren eines Anime bei AniList. Das geht ohne Anmeldung. */
class CharacterService(private val appVersion: String, http: OkHttpClient = SharedHttp) {
    private val http = http.newBuilder().callTimeout(20, TimeUnit.SECONDS).build()

    /**
     * @param ids Kennungen des Servers, Schlüssel klein geschrieben. „anilist" und „mal" führen sicher zum richtigen Anime.
     * @param isCertain Es ist bestimmt ein Anime. Sonst müssen auch Jahr und Art stimmen, denn auch andere Filme heißen so.
     * @return Leer, wenn der Anime nicht sicher zu finden ist.
     */
    suspend fun load(title: String, otherTitle: String?, year: Int?, isMovie: Boolean, ids: Map<String, String>, isCertain: Boolean = true): List<AnimeCharacter> {
        val mal = ids["mal"]?.toIntOrNull() ?: ids["myanimelist"]?.toIntOrNull()
        val id = ids["anilist"]?.toIntOrNull() ?: if (mal != null) null
        else {
            var first: List<JsonElement>? = null
            var match: Int? = null
            for (name in listOfNotNull(title, otherTitle).filter { it.isNotEmpty() }.distinct()) {
                val media = find(name)
                first = first ?: media
                match = best(name, year, isMovie, media, isCertain)
                if (match != null) break
            }
            // Deutsche Titel kennt AniList nicht immer genau. Steht fest, dass es ein Anime ist, reicht der beste Treffer aus demselben Jahr.
            match ?: first?.takeIf { isCertain }?.let { closest(year, isMovie, it) } ?: return emptyList()
        }
        val found = mutableListOf<AnimeCharacter>()
        for (page in 1..2) {
            val characters = ask("query(\$m:Int,\$p:Int){ Media(${if (id != null) "id" else "idMal"}:\$m,type:ANIME){ $FIELDS } }") {
                put("m", id ?: mal)
                put("p", page)
            }["Media"]["characters"]
            found += characters(characters)
            if ((characters["pageInfo"]["hasNextPage"] as? JsonPrimitive)?.booleanOrNull != true) break
        }
        return found.distinctBy { it.id }
    }

    private suspend fun find(title: String): List<JsonElement> =
        ask("query(\$t:String){ Page(perPage:10){ media(search:\$t,type:ANIME){ id format seasonYear startDate { year } title { romaji english native } synonyms } } }") { put("t", title) }["Page"].list("media")

    private suspend fun ask(query: String, variables: JsonObjectBuilder.() -> Unit): JsonElement? {
        val body = buildJsonObject {
            put("query", query)
            put("variables", buildJsonObject(variables))
        }.toString().toRequestBody("application/json".toMediaType())
        val request = Request.Builder().url("https://graphql.anilist.co").header("Accept", "application/json").header("User-Agent", "pluuu-player/$appVersion").post(body).build()
        val answer = http.newCall(request).await()
        val (status, text) = answer.code to answer.text()
        return when (status) {
            in 200..299 -> (parsed(text) ?: throw TrackerException(TrackerFailure.InvalidResponse))["data"]
            404 -> null
            429 -> throw TrackerException(TrackerFailure.Busy)
            else -> throw TrackerException(TrackerFailure.Http, status)
        }
    }

    companion object {
        private const val FIELDS = "characters(sort:[ROLE,RELEVANCE,ID],perPage:25,page:\$p){ pageInfo { hasNextPage } edges { role node { id name { full native } image { large medium } favourites " +
            "description(asHtml:false) } voiceActors(sort:[RELEVANCE,ID]) { name { full } languageV2 image { large } } } }"

        private fun year(entry: JsonElement) = entry.number("seasonYear") ?: entry["startDate"].number("year")

        internal fun closest(year: Int?, isMovie: Boolean, media: List<JsonElement>): Int? = if (year == null) null else media.firstOrNull { entry ->
            year(entry) == year && entry.text("format").let { if (isMovie) it == "MOVIE" else it in setOf("TV", "TV_SHORT", "ONA") }
        }?.number("id")

        /** Der Anime mit genau diesem Namen. Bei mehreren zählt das Jahr, sonst der älteste, denn der stellt die Figuren vor. */
        internal fun best(title: String, year: Int?, isMovie: Boolean, media: List<JsonElement>, isCertain: Boolean = true): Int? {
            val wanted = AnimeMatcher.normalized(title)
            fun names(entry: JsonElement) = listOf("romaji", "english", "native").mapNotNull { entry["title"].text(it) } + entry.list("synonyms").mapNotNull { (it as? JsonPrimitive)?.content }
            return media.filter { entry -> names(entry).any { AnimeMatcher.normalized(it) == wanted } }.filter { entry ->
                isCertain || (entry.text("format") == "MOVIE") == isMovie && year != null && year(entry)?.let { abs(it - year) <= 1 } == true
            }.sortedWith(
                compareBy({ if ((it.text("format") == "MOVIE") == isMovie) 0 else 1 }, { entry -> year(entry)?.let { other -> year?.let { abs(it - other) } } ?: 50 }, { year(it) ?: 9999 }),
            ).firstOrNull()?.number("id")
        }

        internal fun characters(characters: JsonElement?): List<AnimeCharacter> = characters.list("edges").mapNotNull { edge ->
            val node = edge["node"]
            val id = node.number("id") ?: return@mapNotNull null
            val name = node["name"].text("full")?.trim()?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val text = CharacterText.read(node.text("description"))
            // „default.jpg" ist bei AniList ein graues Fragezeichen.
            fun picture(entry: JsonElement?, size: String) = entry["image"].text(size)?.takeUnless { it.endsWith("default.jpg") }
            val voices = CharacterText.voices(edge.list("voiceActors").mapNotNull { voice ->
                voice["name"].text("full")?.trim()?.takeIf { it.isNotEmpty() }?.let { CharacterVoice(it, voice.text("languageV2") ?: "Japanese", picture(voice, "large")) }
            })
            AnimeCharacter(id, name, node["name"].text("native"), picture(node, "large") ?: picture(node, "medium"), edge.text("role") == "MAIN", voices.firstOrNull { it.language == "Japanisch" }?.name,
                text.facts, text.powers, text.about, node.number("favourites"), voices, CharacterText.story(node.text("description")))
        }
    }
}

/**
 * Übersetzt den kurzen Text einer Figur ins Deutsche, über den freien Dienst MyMemory. Er bekommt nur diesen öffentlichen Text zu sehen.
 * Ohne Anmeldung sind am Tag 5000 Zeichen frei, deshalb nur auf Wunsch und nie zweimal.
 */
class Translator(http: OkHttpClient = SharedHttp) {
    private val http = http.newBuilder().callTimeout(15, TimeUnit.SECONDS).build()

    /** @return null, wenn der Dienst gerade nicht kann. Dann bleibt es beim Englischen. */
    suspend fun german(text: String): String? {
        // Der Dienst nimmt höchstens 500 Bytes auf einmal.
        val parts = parts(text, 450).map { ask(it) ?: return null }
        return parts.takeIf { it.isNotEmpty() }?.joinToString(" ")
    }

    private suspend fun ask(text: String): String? = try {
        val answer = http.newCall(Request.Builder().url("https://api.mymemory.translated.net/get?q=${encoded(text)}&langpair=en%7Cde").build()).await()
        val status = answer.code
        val json = answer.text()
        if (status == 200) read(json) else null
    } catch (error: CancellationException) {
        throw error
    } catch (_: IOException) {
        null
    }

    companion object {
        internal fun parts(text: String, most: Int): List<String> = buildList {
            var part = ""
            for (word in text.split(' ').filter { it.isNotEmpty() }) {
                if (part.isNotEmpty() && part.toByteArray().size + word.toByteArray().size + 1 > most) {
                    add(part)
                    part = ""
                }
                part = if (part.isEmpty()) word else "$part $word"
            }
            if (part.isNotEmpty()) add(part)
        }

        internal fun read(json: String): String? {
            val answer = parsed(json)
            // Ist das Tageskontingent verbraucht, steht die Warnung dort, wo sonst die Übersetzung steht.
            if ((answer["quotaFinished"] as? JsonPrimitive)?.booleanOrNull == true) return null
            val german = answer["responseData"].text("translatedText")
            return german?.takeUnless { it.isBlank() || it.startsWith("MYMEMORY WARNING", ignoreCase = true) }?.let(::unescaped)
        }

        private val names = mapOf("amp" to "&", "quot" to "\"", "apos" to "'", "lt" to "<", "gt" to ">", "bdquo" to "„", "ldquo" to "“", "rdquo" to "”", "auml" to "ä", "ouml" to "ö", "uuml" to "ü", "Auml" to "Ä", "Ouml" to "Ö", "Uuml" to "Ü", "szlig" to "ß", "nbsp" to " ")
        private val entity = Regex("&(#\\d+|#x[0-9a-fA-F]+|\\w+);")
        private fun unescaped(text: String) = entity.replace(text) { match ->
            val name = match.groupValues[1]
            when {
                name.startsWith("#x") -> name.drop(2).toIntOrNull(16)?.toChar()?.toString()
                name.startsWith("#") -> name.drop(1).toIntOrNull()?.toChar()?.toString()
                else -> names[name]
            } ?: match.value
        }
    }
}
