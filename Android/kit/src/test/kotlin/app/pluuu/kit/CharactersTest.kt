package app.pluuu.kit

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Figuren im Anime. Dieselben Prüfungen gibt es in C# und Swift. */
class CharactersTest {
    @Test
    fun readsPowersFromFields() {
        val read = CharacterText.read(
            "__Occupation:__ Jujutsu Sorcerer, Teacher\n__Grade:__ Special Grade\n__Cursed Technique:__ Six Eyes, Limitless\n\nMika Sato is one of the main characters. " +
                "He is widely recognized as the strongest in the world. He likes cake.\n~!He dies at the end.!~",
        )
        assertEquals(listOf(CharacterFact("Beruf", "Jujutsu Sorcerer, Teacher"), CharacterFact("Grad", "Special Grade")), read.facts)
        assertEquals("Fluchtechnik: Six Eyes, Limitless. He is widely recognized as the strongest in the world.", read.powers)
        assertEquals("Mika Sato is one of the main characters. He likes cake.", read.about)
    }

    @Test
    fun hidesSpoilersAndMarkup() {
        val read = CharacterText.read("**Species:** Human\nShe is the sister of [Mai](https://anilist.co/character/1). She can control the _wind_. ~!Her powers were stolen by Dr. Kuro.")
        assertEquals(listOf(CharacterFact("Art", "Human")), read.facts)
        assertEquals("She can control the wind.", read.powers)
        assertEquals("She is the sister of Mai.", read.about)
    }

    @Test
    fun neverInventsPowers() {
        val read = CharacterText.read("A cheerful student. She works in a bakery with Mr. Tanaka.")
        assertNull(read.powers)
        assertEquals("Fern is the young mage apprentice of Frieren.", CharacterText.read("Fern is the young mage apprentice of Frieren. She is an orphan.").powers)
        assertEquals("A cheerful student. She works in a bakery with Mr. Tanaka.", read.about)
        assertEquals(CharacterText.Reading(), CharacterText.read(null))
        assertEquals(CharacterText.Reading(), CharacterText.read("  "))
    }

    @Test
    fun theStoryKeepsSpoilersApart() {
        val text = "__Combat Style:__ Water Breathing & ~!Sun Breathing!~\n\nTanjirou is kind. He wants to cure [Nezuko](https://anilist.co/character/127518).\n__Race:__ ~!Demon!~\nHe never gives up.\n\n~!Eventually he __wins__.\nEveryone cheers.!~"
        assertEquals(
            listOf(StoryPart("Combat Style: Sun Breathing", true), StoryPart("Tanjirou is kind. He wants to cure Nezuko."), StoryPart("Art: Demon", true), StoryPart("He never gives up."), StoryPart("Eventually he wins.\nEveryone cheers.", true)),
            CharacterText.story(text),
        )
        assertEquals("Water Breathing", CharacterText.read(text).facts.single().value)
        assertEquals(listOf(StoryPart("Ohne Ende", true)), CharacterText.story("~!Ohne Ende"))
        assertEquals(emptyList<StoryPart>(), CharacterText.story(null))
    }

    @Test
    fun oneVoiceForEachLanguage() {
        val found = CharacterService.characters(
            Json.parseToJsonElement(
                """{"edges":[{"role":"MAIN","node":{"id":5,"name":{"full":"Mika"},"favourites":16614},"voiceActors":[{"name":{"full":"E"},"languageV2":"English"},{"name":{"full":"I"},"languageV2":"Italian"},
                {"name":{"full":"J"},"languageV2":"Japanese","image":{"large":"https://s4.anilist.co/j.png"}},{"name":{"full":"J2"},"languageV2":"Japanese"},{"name":{"full":"D"},"languageV2":"German","image":{"large":"https://s4.anilist.co/default.jpg"}}]}]}""",
            ),
        ).single()
        assertEquals(listOf(CharacterVoice("J", "Japanisch", "https://s4.anilist.co/j.png"), CharacterVoice("D", "Deutsch"), CharacterVoice("E", "Englisch"), CharacterVoice("I", "Italienisch")), found.voices)
        assertEquals(16614 to "J", found.favourites to found.voice)
    }

    @Test
    fun keepsWholeSentences() {
        val powers = CharacterText.read((1..20).joinToString(" ") { "Sword technique number $it is strong." }).powers!!
        assertTrue(powers.length in 200..CharacterText.LONGEST)
        assertTrue(powers.endsWith("is strong."))
        assertEquals(CharacterText.LONGEST, CharacterText.read("Magic " + "a".repeat(900)).powers!!.length)
    }

    @Test
    fun readsCharacters() {
        val found = CharacterService.characters(
            Json.parseToJsonElement(
                """{"edges":[{"role":"MAIN","node":{"id":5,"name":{"full":"Mika Sato","native":"佐藤"},"image":{"large":"https://s4.anilist.co/a.png"},"description":null},"voiceActors":[{"name":{"full":"A B"}}]},
                {"role":"SUPPORTING","node":{"id":6,"name":{"full":"Ren","native":null},"image":{"large":"https://s4.anilist.co/default.jpg"},"description":"Ren wields a sword."},"voiceActors":[]},
                {"role":"MAIN","node":{"id":7,"name":{"full":null}}}]}""",
            ),
        )
        assertEquals(2, found.size)
        assertEquals(AnimeCharacter(5, "Mika Sato", "佐藤", "https://s4.anilist.co/a.png", true, "A B", voices = listOf(CharacterVoice("A B", "Japanisch"))), found[0])
        assertEquals(Triple(false, null, "Ren wields a sword."), Triple(found[1].isMain, found[1].image, found[1].powers))
    }

    @Test
    fun findsTheRightAnime() {
        val media = Json.parseToJsonElement(
            """[{"id":3,"format":"MOVIE","seasonYear":2021,"title":{"romaji":"Fuchsfeuer","english":null,"native":null},"synonyms":[]},
            {"id":1,"format":"TV","seasonYear":2020,"title":{"romaji":"Kitsunebi","english":"Fuchsfeuer","native":null},"synonyms":[]},
            {"id":2,"format":"TV","seasonYear":null,"startDate":{"year":1999},"title":{"romaji":"Alt","english":null,"native":null},"synonyms":["Fuchs-Feuer"]},
            {"id":4,"format":"TV","seasonYear":2020,"title":{"romaji":"Fuchsfeuer 2","english":null,"native":null},"synonyms":null}]""",
        ) as JsonArray
        assertEquals(1, CharacterService.best("Fuchsfeuer", 2020, false, media))
        assertEquals(2, CharacterService.best("Fuchsfeuer", null, false, media))
        assertEquals(3, CharacterService.best("Fuchsfeuer", 2021, true, media))
        assertNull(CharacterService.best("Etwas anderes", null, false, media))
    }

    @Test
    fun withoutAGenreNameYearAndKindMustFit() {
        val media = Json.parseToJsonElement(
            """[{"id":1,"format":"TV","seasonYear":2018,"title":{"romaji":"Tensei Shitara","english":"Reincarnated","native":null},"synonyms":[]},
             {"id":2,"format":"MOVIE","seasonYear":2018,"title":{"romaji":"Kino","english":null,"native":null},"synonyms":[]},
             {"id":3,"format":"SPECIAL","seasonYear":2016,"title":{"romaji":"Kleeblatt","english":null,"native":null},"synonyms":[]},
             {"id":4,"format":"TV","seasonYear":2017,"title":{"romaji":"Kleeblatt","english":null,"native":null},"synonyms":[]}]""",
        ) as JsonArray
        assertEquals(4, CharacterService.best("Kleeblatt", 2017, false, media, isCertain = false))
        assertEquals(4, CharacterService.best("Kleeblatt", 2018, false, media, isCertain = false))
        assertNull(CharacterService.best("Kleeblatt", 2003, false, media, isCertain = false))
        assertNull(CharacterService.best("Kleeblatt", null, false, media, isCertain = false))
        assertNull(CharacterService.best("Kleeblatt", 2017, true, media, isCertain = false))
        // Steht fest, dass es ein Anime ist, reicht der beste Treffer aus demselben Jahr.
        assertEquals(listOf(1, 2, null, null), listOf(CharacterService.closest(2018, false, media), CharacterService.closest(2018, true, media), CharacterService.closest(2016, false, media), CharacterService.closest(null, false, media)))
    }

    @Test
    fun onlyTitlesWithoutAClearGenreNeedAQuestion() {
        for ((json, couldBe) in listOf(
            """{"Id":"1","Type":"Series"}""" to true, """{"Id":"1","Type":"Series","Genres":["Animation","Komödie"]}""" to true, """{"Id":"1","Type":"Movie","Genres":["Zeichentrick"]}""" to true,
            """{"Id":"1","Type":"Series","Genres":["Krimi"]}""" to false, """{"Id":"1","Type":"Episode"}""" to false,
        )) {
            val item = JellyfinJson.decodeFromString<JellyfinItem>(json)
            assertEquals(json, Triple(couldBe, false, true), Triple(item.couldBeAnime, item.isAnime, item.asAnime().isAnime))
        }
    }

    @Test
    fun readsTranslations() {
        assertEquals("Er ist „stark“.", Translator.read("""{"responseData":{"translatedText":"Er ist &bdquo;stark&ldquo;."},"quotaFinished":false}"""))
        assertNull(Translator.read("""{"responseData":{"translatedText":"Er"},"quotaFinished":true}"""))
        assertNull(Translator.read("""{"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY."}}"""))
        assertNull(Translator.read("<html>"))
        assertEquals(listOf("aa bb", "cc"), Translator.parts("aa bb cc", 5))
    }
}
