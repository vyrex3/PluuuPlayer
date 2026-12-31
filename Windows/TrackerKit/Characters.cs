using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace PluuuPlayer.Trackers;

/// <summary>Eine Figur aus einem Anime.</summary>
/// <param name="Facts">Kurze Angaben wie „Grad: Special Grade Sorcerer".</param>
/// <param name="Powers">Was die Figur kann, auf Englisch. null, wenn der Text nichts dazu sagt.</param>
/// <param name="About">Wer die Figur ist, auf Englisch und ohne verratene Wendungen.</param>
public sealed record AnimeCharacter(
    int Id, string Name, string? NativeName, string? Image, bool IsMain, string? Voice, IReadOnlyList<CharacterFact> Facts, string? Powers, string? About)
{
    /// <summary>Wie viele Mitglieder von AniList die Figur zu ihren Lieblingen zählen.</summary>
    public int? Favourites { get; init; }
    /// <summary>Je Sprache eine Stimme, Japanisch und Deutsch zuerst.</summary>
    public IReadOnlyList<CharacterVoice> Voices { get; init; } = [];
    /// <summary>Der ganze Text auf Englisch, Absatz für Absatz. Verratene Wendungen sind gekennzeichnet.</summary>
    public IReadOnlyList<StoryPart> Story { get; init; } = [];
}

public sealed record CharacterVoice(string Name, string Language, string? Image);
public sealed record StoryPart(string Text, bool IsSpoiler);

public sealed record CharacterFact(string Label, string Value);

/// <summary>Liest aus dem Text einer Figur, was sie kann. AniList schreibt vorn Angaben wie „__Cursed Technique:__ Limitless" und danach Sätze.</summary>
public static partial class CharacterText
{
    [GeneratedRegex(@"~!.*?(!~|$)", RegexOptions.Singleline)] private static partial Regex Spoiler();
    [GeneratedRegex(@"\[([^\]]*)\]\([^)]*\)")] private static partial Regex Link();
    [GeneratedRegex(@"^\s*(?:__|\*\*)\s*([^:_*]{2,40}?)\s*:?\s*(?:__|\*\*)\s*:?\s*(.+?)\s*$")] private static partial Regex Field();
    [GeneratedRegex(@"__|\*\*|~~~|(?<!\w)[_*](?=\w)|(?<=\w)[_*](?!\w)")] private static partial Regex Marks();
    [GeneratedRegex(@"(?<=[.!?…][""”’)]?)\s+(?=[""“‘(]?[A-Z0-9])")] private static partial Regex SentenceEnd();
    [GeneratedRegex(@"\b(Mr|Mrs|Ms|Dr|St|Jr|Sr|No|vs)\.$")] private static partial Regex Abbreviation();

    /// <summary>Angaben, die eine Kraft nennen.</summary>
    [GeneratedRegex(@"technique|abilit|power|quirk|devil fruit|magic|nen\b|haki|stand\b|breathing|element|weapon|jutsu|kekkei|zanpakut|bankai|shikai|skill|spell|alchem|titan|noble phantasm|class\b|sacred gear|geass|curse|semblance|vision|affinity|talent|specialt|fighting style|ki\b", RegexOptions.IgnoreCase)]
    private static partial Regex PowerField();

    [GeneratedRegex(@"\b(abilit(y|ies)|powers?|powerful|quirk|devil fruit|techniques?|magic(al)?|spells?|nen|haki|jutsu|sharingan|chakra|cursed energy|cursed techniques?|domain expansion|breathing|zanpakut\w*|bankai|alchem\w+|titan|superhuman|strength|strongest|swords?(man|manship|woman)?|speed|reflexes|telepath\w*|telekine\w*|teleport\w*|regenerat\w*|immortal\w*|transform\w*|summon\w*|manipulat\w+|control(s|led)? (over|the)|skilled|skills?|martial arts?|fighter|fighting|combat|sniper|marksman\w*|genius|intellect|prodigy|weapons?|blades?|aura|energy|elemental|flames?|lightning|psychic|geass|mages?|mana|wizards?|witch(es)?|sorcer\w*|warriors?|knights?|archers?|assassins?|ninjas?|fights?|wield(s|ing)?)\b", RegexOptions.IgnoreCase)]
    private static partial Regex PowerWord();

    private static readonly Dictionary<string, string> Labels = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Species"] = "Art", ["Race"] = "Art", ["Occupation"] = "Beruf", ["Occupations"] = "Beruf", ["Affiliation"] = "Zugehörigkeit", ["Affiliations"] = "Zugehörigkeit",
        ["Grade"] = "Grad", ["Rank"] = "Rang", ["Cursed Technique"] = "Fluchtechnik", ["Cursed Techniques"] = "Fluchtechnik", ["Quirk"] = "Macke", ["Devil Fruit"] = "Teufelsfrucht",
        ["Ability"] = "Fähigkeit", ["Abilities"] = "Fähigkeiten", ["Power"] = "Kraft", ["Powers"] = "Kräfte", ["Weapon"] = "Waffe", ["Weapons"] = "Waffen", ["Magic"] = "Magie",
        ["Element"] = "Element", ["Bounty"] = "Kopfgeld", ["Class"] = "Klasse", ["Position"] = "Position", ["Height"] = "Größe", ["Breathing Style"] = "Atemtechnik", ["Nen Type"] = "Nen-Art",
        ["Skill"] = "Können", ["Skills"] = "Können", ["Team"] = "Team", ["Clan"] = "Clan", ["Status"] = "Status", ["Stand"] = "Stand", ["Haki"] = "Haki", ["Titan"] = "Titan",
    };

    /// <summary>Längster Text auf einer Karte. Mehr liest dort niemand.</summary>
    public const int Longest = 320;

    public static (IReadOnlyList<CharacterFact> Facts, string? Powers, string? About) Read(string? description)
    {
        if (string.IsNullOrWhiteSpace(description)) return ([], null, null);
        var text = Spoiler().Replace(TrackerClient.PlainText(description) ?? "", "");
        text = Link().Replace(text, "$1");
        List<CharacterFact> facts = [], powers = [];
        List<string> sentences = [];
        foreach (var line in text.Split('\n'))
        {
            if (Field().Match(line) is { Success: true } field)
            {
                var (label, value) = (field.Groups[1].Value.Trim(), Clean(field.Groups[2].Value).TrimEnd('&', ',', ' '));
                if (value.Length is 0 or > 160) continue;
                var fact = new CharacterFact(Labels.GetValueOrDefault(label, label), value);
                (PowerField().IsMatch(label) ? powers : facts).Add(fact);
            }
            else sentences.AddRange(Sentences(Clean(line)));
        }
        var able = sentences.Where(sentence => PowerWord().IsMatch(sentence)).ToList();
        var about = sentences.Where(sentence => !able.Contains(sentence)).ToList();
        // Ohne einen Satz über Kräfte steht dort nichts. Erfinden darf die App nichts.
        var said = Joined([.. powers.Select(power => $"{power.Label}: {power.Value}{(".!?".Contains(power.Value[^1]) ? "" : ".")}"), .. able]);
        return ([.. facts.Take(4)], said, Joined(about.Count > 0 ? about : able));
    }

    [GeneratedRegex(@"~!(.*?)(?:!~|$)", RegexOptions.Singleline)] private static partial Regex Hidden();

    /// <summary>Der ganze Text ohne die kurzen Angaben. Was etwas verrät, steht in eigenen Teilen.</summary>
    public static IReadOnlyList<StoryPart> Story(string? description)
    {
        var text = Link().Replace(TrackerClient.PlainText(description) ?? "", "$1");
        List<StoryPart> parts = [];
        var (start, label) = (0, "");
        foreach (Match hidden in Hidden().Matches(text))
        {
            Tell(text[start..hidden.Index]);
            var secret = string.Join("\n", hidden.Groups[1].Value.Split('\n').Select(Clean).Where(IsText));
            // „Combat Style: Water & ~!Sun!~": Der Name der Angabe gehört auch vor den verdeckten Teil.
            if (secret.Length > 0) parts.Add(new StoryPart(label + secret, true));
            start = hidden.Index + hidden.Length;
        }
        Tell(text[start..]);
        return parts;

        void Tell(string shown)
        {
            label = "";
            foreach (var line in shown.Split('\n'))
            {
                var isField = Field().Match(line) is { Success: true } field ? field.Groups[1].Value.Trim() : null;
                var clean = Clean(line);
                if (isField is null && clean.EndsWith(':')) isField = clean.TrimEnd(':', ' ');
                label = isField is null ? "" : $"{Labels.GetValueOrDefault(isField, isField)}: ";
                if (isField is null && IsText(clean)) parts.Add(new StoryPart(clean, false));
            }
        }
        static bool IsText(string line) => line.Any(char.IsLetterOrDigit);
    }

    private static readonly Dictionary<string, string> Languages = new()
    {
        ["Japanese"] = "Japanisch", ["German"] = "Deutsch", ["English"] = "Englisch", ["Spanish"] = "Spanisch", ["French"] = "Französisch", ["Italian"] = "Italienisch", ["Portuguese"] = "Portugiesisch",
        ["Korean"] = "Koreanisch", ["Chinese"] = "Chinesisch", ["Hungarian"] = "Ungarisch", ["Hebrew"] = "Hebräisch",
    };

    /// <summary>Je Sprache die erste Stimme. Japanisch, Deutsch und Englisch stehen vorn.</summary>
    internal static IReadOnlyList<CharacterVoice> Voices(IEnumerable<CharacterVoice> all)
    {
        string[] first = ["Japanisch", "Deutsch", "Englisch"];
        return [.. all.Select(voice => voice with { Language = Languages.GetValueOrDefault(voice.Language, voice.Language) }).DistinctBy(voice => voice.Language)
            .OrderBy(voice => Array.IndexOf(first, voice.Language) is >= 0 and var place ? place : first.Length)];
    }

    private static string Clean(string text) => Regex.Replace(Marks().Replace(text, ""), @"\s+", " ").Trim();

    private static IEnumerable<string> Sentences(string line)
    {
        var waiting = "";
        foreach (var part in SentenceEnd().Split(line))
        {
            waiting = waiting.Length == 0 ? part : waiting + " " + part;
            if (Abbreviation().IsMatch(waiting)) continue;
            if (waiting.Length > 0) yield return waiting;
            waiting = "";
        }
        if (waiting.Length > 0) yield return waiting;
    }

    /// <summary>So viele ganze Sätze, wie auf die Karte passen.</summary>
    private static string? Joined(IReadOnlyList<string> sentences)
    {
        var text = new StringBuilder();
        foreach (var sentence in sentences)
        {
            if (text.Length > 0 && text.Length + sentence.Length + 1 > Longest) break;
            if (text.Length > 0) text.Append(' ');
            text.Append(sentence);
        }
        if (text.Length == 0) return null;
        return text.Length <= Longest ? text.ToString() : text.ToString(0, Longest - 1).TrimEnd() + "…";
    }
}

/// <summary>Holt die Figuren eines Anime bei AniList. Das geht ohne Anmeldung.</summary>
public sealed class CharacterService(string appVersion, HttpClient? http = null, string address = "https://graphql.anilist.co")
{
    private static readonly HttpClient Shared = new() { Timeout = TimeSpan.FromSeconds(20) };
    private readonly HttpClient _http = http ?? Shared;

    private const string Fields = "characters(sort:[ROLE,RELEVANCE,ID],perPage:25,page:$p){ pageInfo { hasNextPage } edges { role node { id name { full native } image { large medium } favourites "
        + "description(asHtml:false) } voiceActors(sort:[RELEVANCE,ID]) { name { full } languageV2 image { large } } } }";

    /// <param name="ids">Kennungen des Servers, Schlüssel klein geschrieben. „anilist" und „mal" führen sicher zum richtigen Anime.</param>
    /// <param name="isCertain">Es ist bestimmt ein Anime. Sonst müssen auch Jahr und Art stimmen, denn auch andere Filme heißen so.</param>
    /// <returns>Leer, wenn der Anime nicht sicher zu finden ist.</returns>
    public async Task<List<AnimeCharacter>> Load(string title, string? otherTitle, int? year, bool isMovie, IReadOnlyDictionary<string, string> ids, CancellationToken cancel = default, bool isCertain = true)
    {
        try { return await LoadCore(title, otherTitle, year, isMovie, ids, isCertain, cancel); }
        catch (Exception error) when (error is InvalidOperationException or FormatException or OverflowException or ArgumentException)
        { throw new TrackerException(TrackerFailure.InvalidResponse); }
    }

    private async Task<List<AnimeCharacter>> LoadCore(string title, string? otherTitle, int? year, bool isMovie, IReadOnlyDictionary<string, string> ids, bool isCertain, CancellationToken cancel)
    {
        var id = Number(ids, "anilist");
        var mal = Number(ids, "mal") ?? Number(ids, "myanimelist");
        if (id is null && mal is null)
        {
            JsonArray? first = null;
            foreach (var name in new[] { title, otherTitle }.OfType<string>().Where(name => name.Length > 0).Distinct())
            {
                var media = await Find(name, cancel);
                first ??= media;
                if ((id = Best(name, year, isMovie, media, isCertain)) is not null) break;
            }
            // Deutsche Titel kennt AniList nicht immer genau. Steht fest, dass es ein Anime ist, reicht der beste Treffer aus demselben Jahr.
            if (id is null && isCertain && first is not null) id = Closest(year, isMovie, first);
            if (id is null) return [];
        }
        List<AnimeCharacter> found = [];
        for (var page = 1; page <= 2; page++)
        {
            var (name, value) = id is { } known ? ("id", known) : ("idMal", mal!.Value);
            var data = await Ask($"query($m:Int,$p:Int){{ Media({name}:$m,type:ANIME){{ {Fields} }} }}", new JsonObject { ["m"] = value, ["p"] = page }, cancel);
            var characters = data?["Media"]?["characters"];
            found.AddRange(Characters(characters));
            if (characters?["pageInfo"]?["hasNextPage"]?.GetValue<bool>() != true) break;
        }
        return [.. found.DistinctBy(character => character.Id)];
    }

    private static int? Number(IReadOnlyDictionary<string, string> ids, string name) => ids.TryGetValue(name, out var text) && int.TryParse(text, out var number) ? number : null;

    private async Task<JsonArray> Find(string title, CancellationToken cancel)
    {
        var data = await Ask("query($t:String){ Page(perPage:10){ media(search:$t,type:ANIME){ id format seasonYear startDate { year } title { romaji english native } synonyms } } }",
            new JsonObject { ["t"] = title }, cancel);
        return data?["Page"]?["media"] as JsonArray ?? [];
    }

    private static int? Year(JsonNode entry) => entry["seasonYear"]?.GetValue<int?>() ?? entry["startDate"]?["year"]?.GetValue<int?>();

    internal static int? Closest(int? year, bool isMovie, JsonArray media) => year is null ? null : media.OfType<JsonNode>().FirstOrDefault(entry =>
        Year(entry) == year && entry["format"]?.GetValue<string?>() is { } format && (isMovie ? format == "MOVIE" : format is "TV" or "TV_SHORT" or "ONA"))?["id"]?.GetValue<int>();

    /// <summary>Der Anime mit genau diesem Namen. Bei mehreren zählt das Jahr, sonst der älteste, denn der stellt die Figuren vor.</summary>
    internal static int? Best(string title, int? year, bool isMovie, JsonArray media, bool isCertain = true)
    {
        var wanted = AnimeMatcher.Normalized(title);
        var matches = media.OfType<JsonNode>().Where(entry => Names(entry).Any(name => AnimeMatcher.Normalized(name) == wanted)).ToList();
        bool IsMovie(JsonNode entry) => entry["format"]?.GetValue<string?>() == "MOVIE";
        if (!isCertain) matches.RemoveAll(entry => IsMovie(entry) != isMovie || year is not { } wantedYear || Year(entry) is not { } itsYear || Math.Abs(wantedYear - itsYear) > 1);
        return matches.OrderBy(entry => IsMovie(entry) == isMovie ? 0 : 1).ThenBy(entry => year is { } own && Year(entry) is { } other ? Math.Abs(own - other) : 50).ThenBy(entry => Year(entry) ?? 9999)
            .FirstOrDefault()?["id"]?.GetValue<int>();

        static IEnumerable<string> Names(JsonNode entry) => new[] { "romaji", "english", "native" }.Select(name => entry["title"]?[name]?.GetValue<string?>())
            .Concat((entry["synonyms"] as JsonArray ?? []).Select(name => name?.GetValue<string?>())).OfType<string>();
    }

    internal static IEnumerable<AnimeCharacter> Characters(JsonNode? characters)
    {
        foreach (var edge in characters?["edges"] as JsonArray ?? [])
        {
            if (edge?["node"] is not JsonObject node || node["id"]?.GetValue<int?>() is not { } id || node["name"]?["full"]?.GetValue<string?>() is not { Length: > 0 } name) continue;
            var (facts, powers, about) = CharacterText.Read(node["description"]?.GetValue<string?>());
            var image = Picture(node["image"]?["large"]) ?? Picture(node["image"]?["medium"]);
            var voices = CharacterText.Voices((edge["voiceActors"] as JsonArray ?? []).Select(voice => voice?["name"]?["full"]?.GetValue<string?>() is { Length: > 0 } actor
                ? new CharacterVoice(actor.Trim(), voice["languageV2"]?.GetValue<string?>() ?? "Japanese", Picture(voice["image"]?["large"])) : null).OfType<CharacterVoice>());
            yield return new AnimeCharacter(id, name.Trim(), node["name"]?["native"]?.GetValue<string?>(), image,
                edge["role"]?.GetValue<string?>() == "MAIN", voices.FirstOrDefault(voice => voice.Language == "Japanisch")?.Name, facts, powers, about)
            { Favourites = node["favourites"]?.GetValue<int?>(), Voices = voices, Story = CharacterText.Story(node["description"]?.GetValue<string?>()) };
        }

        // „default.jpg" ist bei AniList ein graues Fragezeichen.
        static string? Picture(JsonNode? address) => address?.GetValue<string?>() is { } found && !found.EndsWith("default.jpg", StringComparison.Ordinal) ? found : null;
    }

    private async Task<JsonNode?> Ask(string query, JsonObject variables, CancellationToken cancel)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, address);
        request.Content = new StringContent(new JsonObject { ["query"] = query, ["variables"] = variables }.ToJsonString(), Encoding.UTF8, new MediaTypeHeaderValue("application/json"));
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        request.Headers.TryAddWithoutValidation("User-Agent", $"pluuu-player/{appVersion}");
        using var response = await _http.SendAsync(request, cancel);
        if ((int)response.StatusCode == 404) return null;
        if (!response.IsSuccessStatusCode)
            throw new TrackerException((int)response.StatusCode == 429 ? TrackerFailure.Busy : TrackerFailure.Http, (int)response.StatusCode);
        try { return JsonNode.Parse(await response.Content.ReadAsStringAsync(cancel))?["data"]; }
        catch (JsonException) { throw new TrackerException(TrackerFailure.InvalidResponse); }
    }
}

/// <summary>
/// Übersetzt den kurzen Text einer Figur ins Deutsche, über den freien Dienst MyMemory. Er bekommt nur diesen öffentlichen Text zu sehen.
/// Ohne Anmeldung sind am Tag 5000 Zeichen frei, deshalb nur auf Wunsch und nie zweimal.
/// </summary>
public sealed class Translator(HttpClient? http = null, string address = "https://api.mymemory.translated.net/get")
{
    private static readonly HttpClient Shared = new() { Timeout = TimeSpan.FromSeconds(15) };
    private readonly HttpClient _http = http ?? Shared;

    /// <returns>null, wenn der Dienst gerade nicht kann. Dann bleibt es beim Englischen.</returns>
    public async Task<string?> German(string text, CancellationToken cancel = default)
    {
        List<string> parts = [];
        // Der Dienst nimmt höchstens 500 Bytes auf einmal.
        foreach (var part in Parts(text, 450))
        {
            if (await Ask(part, cancel) is not { } german) return null;
            parts.Add(german);
        }
        return parts.Count == 0 ? null : string.Join(" ", parts);
    }

    internal static IEnumerable<string> Parts(string text, int most)
    {
        var part = new StringBuilder();
        foreach (var word in text.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            if (part.Length > 0 && Encoding.UTF8.GetByteCount(part.ToString()) + Encoding.UTF8.GetByteCount(word) + 1 > most)
            {
                yield return part.ToString();
                part.Clear();
            }
            if (part.Length > 0) part.Append(' ');
            // Auch ungewöhnlich lange Wörter müssen in das Byte-Limit passen.
            foreach (var rune in word.EnumerateRunes())
            {
                if (Encoding.UTF8.GetByteCount(part.ToString()) + rune.Utf8SequenceLength > most && part.Length > 0)
                {
                    yield return part.ToString();
                    part.Clear();
                }
                part.Append(rune.ToString());
            }
        }
        if (part.Length > 0) yield return part.ToString();
    }

    private async Task<string?> Ask(string text, CancellationToken cancel)
    {
        try
        {
            using var response = await _http.GetAsync($"{address}?q={Uri.EscapeDataString(text)}&langpair=en%7Cde", cancel);
            if (!response.IsSuccessStatusCode) return null;
            return Read(await response.Content.ReadAsStringAsync(cancel));
        }
        catch (Exception error) when (error is HttpRequestException or OperationCanceledException && !cancel.IsCancellationRequested) { return null; }
    }

    internal static string? Read(string json)
    {
        try
        {
            var answer = JsonNode.Parse(json);
            // Ist das Tageskontingent verbraucht, steht die Warnung dort, wo sonst die Übersetzung steht.
            if (answer?["quotaFinished"] is JsonValue finished && finished.TryGetValue<bool>(out var isFinished) && isFinished) return null;
            var german = answer?["responseData"]?["translatedText"]?.GetValue<string?>();
            return string.IsNullOrWhiteSpace(german) || german.StartsWith("MYMEMORY WARNING", StringComparison.OrdinalIgnoreCase) ? null : System.Net.WebUtility.HtmlDecode(german);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException) { return null; }
    }
}
