using System.Text.RegularExpressions;

namespace PluuuPlayer.JellyfinKit;

/// <summary>So nennt der Server ein Kapitel.</summary>
public sealed record JellyfinChapter(long? StartPositionTicks, string? Name, string? ImageTag);

/// <param name="Start">Anfang in Sekunden.</param>
/// <param name="Image">Adresse des Vorschaubildes, falls der Server eines hat.</param>
public sealed record Chapter(double Start, string Title, string? Image = null);

/// <summary>Räumt Kapitel auf. Dieselbe Logik gibt es in Kotlin und Swift.</summary>
public static partial class Chapters
{
    /// <summary>Kapitel, denen jemand nur eine Nummer oder ihre Uhrzeit gegeben hat.</summary>
    [GeneratedRegex(@"^\s*((chapter|kapitel|chapitre|cap[ií]tulo|capitolo|scene|szene)?\s*#?\s*\d{0,3}|\d{1,2}:\d{2}(:\d{2})?([.,]\d+)?)\s*$", RegexOptions.IgnoreCase)]
    private static partial Regex Nameless();

    /// <returns>Leer, wenn es nichts zum Auswählen gibt. Ein einzelnes Kapitel ist nur der ganze Film.</returns>
    public static List<Chapter> Tidy(IEnumerable<(double Start, string? Name, string? Image)> found, double duration)
    {
        List<Chapter> chapters = [];
        foreach (var (start, name, image) in found.Where(entry => entry.Start >= 0 && (duration <= 0 || entry.Start < duration - 1)).OrderBy(entry => entry.Start))
        {
            if (chapters.Count > 0 && start - chapters[^1].Start < 1) continue;
            chapters.Add(new Chapter(start, name is null || Nameless().IsMatch(name) ? $"Kapitel {chapters.Count + 1}" : name.Trim(), image));
        }
        return chapters.Count < 2 ? [] : chapters;
    }

    /// <summary>Gibt es keine Kapitel, helfen feste Schritte beim Springen.</summary>
    public static List<Chapter> Sections(double duration)
    {
        if (duration < 600) return [];
        var step = duration <= 45 * 60 ? 300 : 600;
        return Enumerable.Range(0, (int)Math.Ceiling((duration - 60) / step)).Select(number => new Chapter(number * step, $"Abschnitt {number + 1}")).ToList();
    }

    /// <summary>Nummer des Kapitels an dieser Stelle, -1 vor dem ersten.</summary>
    public static int Current(IReadOnlyList<Chapter> chapters, double position)
    {
        for (var number = chapters.Count - 1; number >= 0; number--)
            if (chapters[number].Start <= position + 0.5) return number;
        return -1;
    }

    /// <summary>Anfang des nächsten oder vorigen Kapitels. Zurück geht es erst an den Anfang des laufenden, wie bei einer DVD.</summary>
    public static double? Step(IReadOnlyList<Chapter> chapters, double position, int direction)
    {
        if (chapters.Count == 0) return null;
        var current = Current(chapters, position);
        if (direction > 0) return current + 1 < chapters.Count ? chapters[current + 1].Start : null;
        if (current < 0) return 0;
        return position - chapters[current].Start > 4 ? chapters[current].Start : current > 0 ? chapters[current - 1].Start : 0;
    }
}

public sealed partial class JellyfinClient
{
    /// <summary>Kapitel, wie der Server sie kennt, mit Vorschaubildern.</summary>
    public List<Chapter> Chapters(JellyfinItem item, double duration, int width = 320) => JellyfinKit.Chapters.Tidy((item.Chapters ?? []).Select((chapter, number) =>
        (Ticks.Seconds(chapter.StartPositionTicks ?? 0), chapter.Name, chapter.ImageTag is { } tag ? ImageUrl(item.Id, $"Chapter/{number}", tag, width) : null)), duration);

    /// <summary>Bestätigt eine Anmeldung per Quick Connect mit dem Konto dieser App, zum Beispiel für Seerr.</summary>
    public Task ApproveQuickConnect(string code) =>
        SendWithoutResult(HttpMethod.Post, "/QuickConnect/Authorize", [("code", code), .. UserQuery]);
}
