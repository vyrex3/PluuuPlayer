using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Teile eines Titels, die man meistens nicht sehen will.</summary>
public enum SkipKind { Intro, Recap, Commercial, Preview, Outro }

/// <param name="Start">Anfang und Ende in Sekunden.</param>
public sealed record SkipPart(SkipKind Kind, double Start, double End);

/// <summary>Was der Player mit Intro und Abspann macht.</summary>
public enum SkipMode { Button, Automatic, Off }

/// <summary>Findet Intro, Rückblick und Abspann. Dieselbe Logik gibt es in Kotlin und Swift.</summary>
public static class SkipParts
{
    private static readonly (SkipKind Kind, Regex Name)[] Names =
    [
        (SkipKind.Recap, Whole(@"recap|rückblick|rueckblick|was bisher geschah|previously( on)?.*")),
        (SkipKind.Preview, Whole(@"preview|vorschau|next (episode|time).*|nächste folge")),
        (SkipKind.Intro, Whole(@"(the )?intro(duction)?|opening( credits| theme| song)?|op ?\d*|vorspann|titelsong|title sequence|main titles?")),
        (SkipKind.Outro, Whole(@"outro|ending( credits| theme| song)?|ed ?\d*|abspann|(end |closing )?credits|end titles?")),
    ];

    private static Regex Whole(string names) => new($"^(?:{names})$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    public static string Label(this SkipKind kind) => kind switch
    {
        SkipKind.Intro => "Intro überspringen", SkipKind.Recap => "Rückblick überspringen", SkipKind.Commercial => "Werbung überspringen", SkipKind.Preview => "Vorschau überspringen", _ => "Abspann überspringen",
    };

    public static string Title(this SkipMode mode) => mode switch { SkipMode.Button => "Knopf zeigen", SkipMode.Automatic => "Automatisch überspringen", _ => "Nichts" };

    /// <summary>Der Teil, der gerade läuft. Kurz vor seinem Ende lohnt sich das Überspringen nicht mehr.</summary>
    public static SkipPart? Current(IEnumerable<SkipPart> parts, double position) => parts.FirstOrDefault(part => position >= part.Start && position < part.End - 2);

    /// <summary>Kennt der Server die Teile nicht, verraten sie oft die Namen der Kapitel.</summary>
    public static List<SkipPart> FromChapters(IReadOnlyList<Chapter> chapters, double duration) => chapters.Select((chapter, index) =>
        Names.Where(entry => entry.Name.IsMatch(chapter.Title.Trim())).Select(entry => Tidy(entry.Kind, chapter.Start, index + 1 < chapters.Count ? chapters[index + 1].Start : duration)).FirstOrDefault()).OfType<SkipPart>().ToList();

    private static SkipPart? Tidy(SkipKind kind, double start, double end) => start >= 0 && end - start is >= 5 and <= 900 ? new SkipPart(kind, start, end) : null;

    /// <summary>Antwort des Servers oder eines seiner Plugins.</summary>
    internal static List<SkipPart> Read(JsonNode? json)
    {
        static double? Number(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<double>(out var number) ? number : null;
        if (json is not JsonObject whole) return [];
        if (whole["Items"] is JsonArray items)
            return [.. items.OfType<JsonObject>().Select(item =>
                item["Type"] is JsonValue type && type.TryGetValue<string>(out var name) && Enum.TryParse<SkipKind>(name, true, out var kind) && Number(item, "StartTicks") is { } start && Number(item, "EndTicks") is { } end
                    ? Tidy(kind, start / 1e7, end / 1e7) : null).OfType<SkipPart>().OrderBy(part => part.Start)];
        // Älteres Plugin „Intro Skipper“
        return [.. new[] { ("Introduction", SkipKind.Intro), ("Recap", SkipKind.Recap), ("Commercial", SkipKind.Commercial), ("Preview", SkipKind.Preview), ("Credits", SkipKind.Outro) }.Select(entry =>
        {
            var part = whole[entry.Item1];
            return (Number(part, "Start") ?? Number(part, "IntroStart")) is { } start && (Number(part, "End") ?? Number(part, "IntroEnd")) is { } end ? Tidy(entry.Item2, start, end) : null;
        }).OfType<SkipPart>().OrderBy(part => part.Start)];
    }
}

public sealed partial class JellyfinClient
{
    /// <summary>Intro und Abspann, wie der Server sie kennt. Ab Jellyfin 10.10 mit einem passenden Plugin, davor nur mit „Intro Skipper“. Leer, wenn er nichts weiß.</summary>
    public async Task<List<SkipPart>> SkipParts(JellyfinItem item)
    {
        foreach (var path in new[] { $"/MediaSegments/{item.Id}", item.Kind == ItemKind.Episode ? $"/Episode/{item.Id}/IntroSkipperSegments" : null }.OfType<string>())
        {
            try
            {
                if (JellyfinKit.SkipParts.Read(await Send<JsonNode>(HttpMethod.Get, path)) is { Count: > 0 } found) return found;
            }
            catch (JellyfinException) { }
        }
        return [];
    }

    /// <summary>Auf die Liste der Favoriten in Jellyfin, oder wieder herunter.</summary>
    public Task SetFavorite(bool isFavorite, string itemId) => SendWithoutResult(isFavorite ? HttpMethod.Post : HttpMethod.Delete, $"/UserFavoriteItems/{itemId}", UserQuery);

    /// <summary>Kopf einer Nachricht zwischen zwei Pluuu Playern. Eigene Befehle lässt der Server nicht durch, eine Nachricht schon.</summary>
    public const string PluuuOrder = "pluuu-befehl";

    /// <summary>Bittet ein anderes Gerät um eine andere Tonausgabe.</summary>
    public Task SetAudioLayout(RemoteDevice device, AudioLayout layout) => Command(device, "DisplayMessage", ("Header", PluuuOrder), ("Text", $"ton={layout}"), ("TimeoutMs", "1000"));
}
