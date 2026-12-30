namespace PluuuPlayer.JellyfinKit;

/// <summary>Vorschaubilder zum Spulen: Der Server legt viele kleine Bilder als Kacheln in große Bilder.</summary>
/// <param name="Interval">Abstand zweier Bilder in Millisekunden.</param>
public sealed record TrickplayInfo(int Width, int Height, int TileWidth, int TileHeight, int ThumbnailCount, int Interval)
{
    /// <summary>In welchem großen Bild die Vorschau zu dieser Stelle liegt, und in welcher Spalte und Zeile. null: Es gibt keine.</summary>
    public (int Sheet, int Column, int Row)? At(double seconds)
    {
        if (Interval <= 0 || TileWidth <= 0 || TileHeight <= 0 || Width <= 0 || Height <= 0 || ThumbnailCount <= 0 || !(seconds >= 0)) return null;
        var number = (int)Math.Min(seconds * 1000 / Interval, ThumbnailCount - 1);
        var each = TileWidth * TileHeight;
        return (number / each, number % each % TileWidth, number % each / TileWidth);
    }

    /// <summary>Die passende Größe: scharf genug für eine kleine Vorschau, aber nicht unnötig groß.</summary>
    public static TrickplayInfo? Best(Dictionary<string, Dictionary<string, TrickplayInfo>>? all, string? sourceId)
    {
        if (all is null || all.Count == 0) return null;
        // Der Server schreibt Kennungen mal mit und mal ohne Striche.
        static string Plain(string? id) => (id ?? "").Replace("-", "").ToLowerInvariant();
        var sizes = all.FirstOrDefault(entry => Plain(entry.Key) == Plain(sourceId)).Value;
        // Gehören die Bilder zu einer anderen Fassung, passen die Stellen vielleicht nicht. Bei nur einer ist es dieselbe.
        if (sizes is null && all.Count == 1) sizes = all.Values.First();
        return sizes?.Values.Where(size => size.At(0) is not null).OrderBy(size => size.Width < 300 ? 10_000 - size.Width : size.Width).FirstOrDefault();
    }
}

/// <summary>Reihenfolge beim zufälligen Abspielen. Steht der laufende Titel nicht darin, gilt sie nicht mehr.</summary>
public sealed class Mix(IReadOnlyList<JellyfinItem> items)
{
    public IReadOnlyList<JellyfinItem> Items { get; } = items;

    public bool Contains(string? id) => Items.Any(item => item.Id == id);

    public JellyfinItem? After(string id)
    {
        for (var index = 0; index < Items.Count - 1; index++) if (Items[index].Id == id) return Items[index + 1];
        return null;
    }
}

/// <summary>Fragt nach einigen Folgen von selbst, ob noch jemand zuschaut.</summary>
/// <param name="limit">So viele Folgen laufen ohne Rückfrage hintereinander. 0: nie fragen.</param>
public sealed class StillThere(int limit)
{
    private int _alone;

    /// <summary>Jemand hat etwas bedient.</summary>
    public void Seen() => _alone = 0;

    /// <summary>Die nächste Folge soll von selbst starten.</summary>
    /// <returns>true: vorher fragen.</returns>
    public bool AsksBeforeNext()
    {
        if (limit <= 0) return false;
        if (_alone + 1 >= limit) return true;
        _alone++;
        return false;
    }
}

/// <summary>Hält den Film nach einer Weile an oder am Ende des Titels.</summary>
/// <param name="Until">null: am Ende des Titels.</param>
public sealed record SleepTimer(DateTimeOffset? Until)
{
    public static readonly int[] Minutes = [15, 30, 45, 60, 90, 120];

    public static SleepTimer In(int minutes, DateTimeOffset now) => new(now.AddMinutes(minutes));
    public bool IsOver(DateTimeOffset now) => Until is { } until && now >= until;

    public string Title(DateTimeOffset now) => Until is not { } until ? "Am Ende des Titels" : $"Noch {Math.Max((int)Math.Ceiling((until - now).TotalMinutes), 1)} Min.";
}

public sealed record RemoteTrailer(string? Url, string? Name);

/// <summary>Ein Untertitel, den der Server im Internet gefunden hat.</summary>
public sealed record RemoteSubtitle(string Id, string? Name, string? ProviderName, string? Format, float? CommunityRating, int? DownloadCount, bool? IsHashMatch, bool? Forced, bool? HearingImpaired, bool? AiTranslated, bool? MachineTranslated)
{
    public string Details => string.Join(" · ", new[]
    {
        IsHashMatch == true ? "passt genau zu dieser Datei" : null, ProviderName, Format?.ToUpperInvariant(), DownloadCount is > 0 ? $"{DownloadCount} Mal geladen" : null,
        Forced == true ? "Erzwungen" : null, HearingImpaired == true ? "Für Hörgeschädigte" : null, AiTranslated == true || MachineTranslated == true ? "maschinell übersetzt" : null,
    }.OfType<string>());
}

public sealed partial class JellyfinClient
{
    /// <summary>Eines der großen Bilder mit Vorschaubildern.</summary>
    public Task<byte[]> TrickplaySheet(string itemId, int width, int sheet, string? sourceId) =>
        Bytes($"/Videos/{itemId}/Trickplay/{width}/{sheet}.jpg", [("mediaSourceId", sourceId)]);

    /// <summary>Trailer und Extras, die als Datei auf dem Server liegen. Fehlt etwas, bleibt es einfach weg.</summary>
    public async Task<List<JellyfinItem>> Bonus(string itemId)
    {
        async Task<List<JellyfinItem>> Try(string path)
        {
            try { return await Send<List<JellyfinItem>>(HttpMethod.Get, $"/Items/{itemId}/{path}", UserQuery); }
            catch (JellyfinException) { return []; }
        }
        var (trailers, extras) = (Try("LocalTrailers"), Try("SpecialFeatures"));
        return [.. (await trailers).Concat(await extras).DistinctBy(item => item.Id)];
    }

    /// <summary>Titel in zufälliger Reihenfolge.</summary>
    /// <param name="parentId">Serie oder Mediathek. null: der ganze Server.</param>
    public async Task<List<JellyfinItem>> Shuffled(string? parentId, string[] types, int limit = 100) => (await Page("/Items",
    [
        .. Lean, ("parentId", parentId), ("recursive", "true"), .. Types(types), ("sortBy", "Random"), ("isMissing", "false"), ("excludeLocationTypes", "Virtual"),
        ("enableTotalRecordCount", "false"), ("limit", $"{limit}"),
    ])).Items.Where(item => item.IsPlayable).ToList();

    /// <summary>Sucht Untertitel im Internet. Der Server braucht dafür ein Plugin wie „Open Subtitles“, und der Benutzer das Recht dazu.</summary>
    /// <param name="language">Drei Buchstaben, zum Beispiel „ger“.</param>
    public Task<List<RemoteSubtitle>> SearchSubtitles(string itemId, string language) => Send<List<RemoteSubtitle>>(HttpMethod.Get, $"/Items/{itemId}/RemoteSearch/Subtitles/{language}", timeout: 60);

    /// <summary>Der Server lädt den Untertitel und legt ihn neben den Film.</summary>
    public Task AddSubtitle(string itemId, string subtitleId) => SendWithoutResult(HttpMethod.Post, $"/Items/{itemId}/RemoteSearch/Subtitles/{Uri.EscapeDataString(subtitleId)}");
}
