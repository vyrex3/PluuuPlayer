using System.Text.Json.Nodes;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Figuren im Anime. Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class CharacterTests
{
    [Fact]
    public void ReadsPowersFromFields()
    {
        var (facts, powers, about) = CharacterText.Read(
            "__Occupation:__ Jujutsu Sorcerer, Teacher\n__Grade:__ Special Grade\n__Cursed Technique:__ Six Eyes, Limitless\n\nMika Sato is one of the main characters. He is widely recognized as the strongest in the world. He likes cake.\n~!He dies at the end.!~");
        Assert.Equal([new("Beruf", "Jujutsu Sorcerer, Teacher"), new("Grad", "Special Grade")], facts);
        Assert.Equal("Fluchtechnik: Six Eyes, Limitless. He is widely recognized as the strongest in the world.", powers);
        Assert.Equal("Mika Sato is one of the main characters. He likes cake.", about);
    }

    [Fact]
    public void HidesSpoilersAndMarkup()
    {
        var (facts, powers, about) = CharacterText.Read("**Species:** Human\nShe is the sister of [Mai](https://anilist.co/character/1). She can control the _wind_. ~!Her powers were stolen by Dr. Kuro.");
        Assert.Equal([new("Art", "Human")], facts);
        Assert.Equal("She can control the wind.", powers);
        Assert.Equal("She is the sister of Mai.", about);
    }

    [Fact]
    public void NeverInventsPowers()
    {
        var (_, powers, about) = CharacterText.Read("A cheerful student. She works in a bakery with Mr. Tanaka.");
        Assert.Equal("Fern is the young mage apprentice of Frieren.", CharacterText.Read("Fern is the young mage apprentice of Frieren. She is an orphan.").Powers);
        Assert.Null(powers);
        Assert.Equal("A cheerful student. She works in a bakery with Mr. Tanaka.", about);
        Assert.Equal((0, null, null), (CharacterText.Read(null).Facts.Count, CharacterText.Read("").Powers, CharacterText.Read("  ").About));
    }

    [Fact]
    public void TheStoryKeepsSpoilersApart()
    {
        const string text = "__Combat Style:__ Water Breathing & ~!Sun Breathing!~\n\nTanjirou is kind. He wants to cure [Nezuko](https://anilist.co/character/127518).\n__Race:__ ~!Demon!~\nHe never gives up.\n\n~!Eventually he __wins__.\nEveryone cheers.!~";
        Assert.Equal([new("Combat Style: Sun Breathing", true), new("Tanjirou is kind. He wants to cure Nezuko.", false), new("Art: Demon", true), new("He never gives up.", false), new("Eventually he wins.\nEveryone cheers.", true)], CharacterText.Story(text));
        Assert.Equal("Water Breathing", Assert.Single(CharacterText.Read(text).Facts).Value);
        Assert.Equal([new("Ohne Ende", true)], CharacterText.Story("~!Ohne Ende"));
        Assert.Empty(CharacterText.Story(null));
    }

    [Fact]
    public void OneVoiceForEachLanguage()
    {
        var found = CharacterService.Characters(JsonNode.Parse("""
            {"edges":[{"role":"MAIN","node":{"id":5,"name":{"full":"Mika"},"favourites":16614},"voiceActors":[{"name":{"full":"E"},"languageV2":"English"},{"name":{"full":"I"},"languageV2":"Italian"},
             {"name":{"full":"J"},"languageV2":"Japanese","image":{"large":"https://s4.anilist.co/j.png"}},{"name":{"full":"J2"},"languageV2":"Japanese"},{"name":{"full":"D"},"languageV2":"German","image":{"large":"https://s4.anilist.co/default.jpg"}}]}]}
            """)).Single();
        Assert.Equal([new("J", "Japanisch", "https://s4.anilist.co/j.png"), new("D", "Deutsch", null), new("E", "Englisch", null), new("I", "Italienisch", null)], found.Voices);
        Assert.Equal((16614, "J"), (found.Favourites, found.Voice));
    }

    [Fact]
    public void KeepsWholeSentences()
    {
        var (_, powers, _) = CharacterText.Read(string.Join(" ", Enumerable.Range(1, 20).Select(number => $"Sword technique number {number} is strong.")));
        Assert.InRange(powers!.Length, 200, CharacterText.Longest);
        Assert.EndsWith("is strong.", powers);
        Assert.Equal(CharacterText.Longest, CharacterText.Read("Magic " + new string('a', 900)).Powers!.TrimEnd('…').Length + 1);
    }

    [Fact]
    public void ReadsCharacters()
    {
        var found = CharacterService.Characters(JsonNode.Parse("""
            {"edges":[{"role":"MAIN","node":{"id":5,"name":{"full":"Mika Sato","native":"佐藤"},"image":{"large":"https://s4.anilist.co/a.png"},"description":null},"voiceActors":[{"name":{"full":"A B"}}]},
             {"role":"SUPPORTING","node":{"id":6,"name":{"full":"Ren","native":null},"image":{"large":"https://s4.anilist.co/default.jpg"},"description":"Ren wields a sword."},"voiceActors":[]},
             {"role":"MAIN","node":{"id":7,"name":{"full":null}}}]}
            """)).ToList();
        Assert.Equal(2, found.Count);
        Assert.Equal(("Mika Sato", "佐藤", true, "A B", "https://s4.anilist.co/a.png"), (found[0].Name, found[0].NativeName, found[0].IsMain, found[0].Voice, found[0].Image));
        Assert.Equal((false, null, "Ren wields a sword."), (found[1].IsMain, found[1].Image, found[1].Powers));
    }

    [Fact]
    public void FindsTheRightAnime()
    {
        var media = (JsonArray)JsonNode.Parse("""
            [{"id":3,"format":"MOVIE","seasonYear":2021,"title":{"romaji":"Fuchsfeuer","english":null,"native":null},"synonyms":[]},
             {"id":1,"format":"TV","seasonYear":2020,"title":{"romaji":"Kitsunebi","english":"Fuchsfeuer","native":null},"synonyms":[]},
             {"id":2,"format":"TV","seasonYear":null,"startDate":{"year":1999},"title":{"romaji":"Alt","english":null,"native":null},"synonyms":["Fuchs-Feuer"]},
             {"id":4,"format":"TV","seasonYear":2020,"title":{"romaji":"Fuchsfeuer 2","english":null,"native":null},"synonyms":null}]
            """)!;
        Assert.Equal(1, CharacterService.Best("Fuchsfeuer", 2020, false, media));
        Assert.Equal(2, CharacterService.Best("Fuchsfeuer", null, false, media));
        Assert.Equal(3, CharacterService.Best("Fuchsfeuer", 2021, true, media));
        Assert.Null(CharacterService.Best("Etwas anderes", null, false, media));
    }

    [Fact]
    public void WithoutAGenreNameYearAndKindMustFit()
    {
        var media = (JsonArray)JsonNode.Parse("""
            [{"id":1,"format":"TV","seasonYear":2018,"title":{"romaji":"Tensei Shitara","english":"Reincarnated","native":null},"synonyms":[]},
             {"id":2,"format":"MOVIE","seasonYear":2018,"title":{"romaji":"Kino","english":null,"native":null},"synonyms":[]},
             {"id":3,"format":"SPECIAL","seasonYear":2016,"title":{"romaji":"Kleeblatt","english":null,"native":null},"synonyms":[]},
             {"id":4,"format":"TV","seasonYear":2017,"title":{"romaji":"Kleeblatt","english":null,"native":null},"synonyms":[]}]
            """)!;
        Assert.Equal(4, CharacterService.Best("Kleeblatt", 2017, false, media, isCertain: false));
        Assert.Equal(4, CharacterService.Best("Kleeblatt", 2018, false, media, isCertain: false));
        Assert.Null(CharacterService.Best("Kleeblatt", 2003, false, media, isCertain: false));
        Assert.Null(CharacterService.Best("Kleeblatt", null, false, media, isCertain: false));
        Assert.Null(CharacterService.Best("Kleeblatt", 2017, true, media, isCertain: false));
        // Steht fest, dass es ein Anime ist, reicht der beste Treffer aus demselben Jahr.
        Assert.Equal((1, 2, null, null), (CharacterService.Closest(2018, false, media), CharacterService.Closest(2018, true, media), CharacterService.Closest(2016, false, media), CharacterService.Closest(null, false, media)));
    }

    [Theory]
    [InlineData("""{"Id":"1","Type":"Series"}""", true)]
    [InlineData("""{"Id":"1","Type":"Series","Genres":["Animation","Komödie"]}""", true)]
    [InlineData("""{"Id":"1","Type":"Movie","Genres":["Zeichentrick"]}""", true)]
    [InlineData("""{"Id":"1","Type":"Series","Genres":["Krimi"]}""", false)]
    [InlineData("""{"Id":"1","Type":"Episode"}""", false)]
    public void OnlyTitlesWithoutAClearGenreNeedAQuestion(string json, bool couldBe)
    {
        var item = System.Text.Json.JsonSerializer.Deserialize<PluuuPlayer.JellyfinKit.JellyfinItem>(json, PluuuPlayer.JellyfinKit.JellyfinJson.Options)!;
        Assert.Equal((couldBe, false, true), (item.CouldBeAnime, item.IsAnime, item.AsAnime().IsAnime));
    }

    private sealed class WrongAnswer : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel) =>
            Task.FromResult(new HttpResponseMessage { Content = new StringContent("""{"data":[]}"""), RequestMessage = request });
    }

    [Fact]
    public async Task WrongAniListShapeIsReportedAsInvalidResponse()
    {
        using var http = new HttpClient(new WrongAnswer());
        await Assert.ThrowsAsync<TrackerException>(() => new CharacterService("1", http).Load("Probe", null, null, false, new Dictionary<string, string> { ["anilist"] = "1" }, TestContext.Current.CancellationToken));
    }

    [Theory]
    [InlineData(" eyJ0.ab-c_\n1234 ", "eyJ0.ab-c_1234")]
    [InlineData("https://anilist.co/api/v2/oauth/pin#access_token=eyJ0.abc123&token_type=Bearer", "eyJ0.abc123")]
    [InlineData("kurz", null)]
    [InlineData("Das ist kein Token!", null)]
    public void FindsTheTokenInPastedText(string text, string? token) => Assert.Equal(token, TrackerClient.TokenIn(text));

    [Fact]
    public void ReadsTranslations()
    {
        Assert.Equal("Er ist „stark“.", Translator.Read("""{"responseData":{"translatedText":"Er ist &bdquo;stark&ldquo;."},"quotaFinished":false}"""));
        Assert.Null(Translator.Read("""{"responseData":{"translatedText":"Er"},"quotaFinished":true}"""));
        Assert.Null(Translator.Read("""{"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY."}}"""));
        Assert.Null(Translator.Read("<html>"));
        Assert.Equal(["aa bb", "cc"], Translator.Parts("aa bb cc", 5));
        var longWord = string.Concat(Enumerable.Repeat("😀", 200));
        var parts = Translator.Parts(longWord, 450).ToList();
        Assert.Equal(longWord, string.Concat(parts));
        Assert.All(parts, part => Assert.InRange(System.Text.Encoding.UTF8.GetByteCount(part), 1, 450));
    }
}
