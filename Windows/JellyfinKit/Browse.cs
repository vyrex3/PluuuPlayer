using System.Globalization;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Ein Jahr oder ein ganzes Jahrzehnt.</summary>
public sealed record Era(int First, int Last)
{
    public Era(int year) : this(year, year) { }

    public string Title => First == Last ? $"{First}" : $"{First}er";
    public IEnumerable<int> Years => Enumerable.Range(First, Last - First + 1);

    /// <summary>Das laufende Jahrzehnt Jahr für Jahr, davor ganze Jahrzehnte. So bleibt die Auswahl kurz.</summary>
    public static List<Era> Choices(IEnumerable<int> years)
    {
        var known = years.Where(year => year > 1800).Distinct().OrderDescending().ToList();
        if (known.Count == 0) return [];
        var border = known[0] / 10 * 10;
        return [.. known.Where(year => year >= border).Select(year => new Era(year)),
            .. known.Where(year => year < border).Select(year => year / 10 * 10).Distinct().Select(decade => new Era(decade, decade + 9))];
    }
}

public enum WatchState { All, Unplayed, Started, Played }

/// <summary>Welche Titel einer Liste zu sehen sind.</summary>
/// <param name="Rating">Altersfreigabe, genau wie sie der Server nennt.</param>
public sealed record TitleFilter(WatchState Watched = WatchState.All, bool OnlyFavorites = false, Era? Era = null, string? Rating = null)
{
    public bool IsActive => this != new TitleFilter();

    /// <summary>Dieselbe Auswahl auf dem Gerät, für Ordner, die der Server nicht filtern kann.</summary>
    /// <param name="startedSeries">Serien, von denen schon etwas gesehen ist. Am Titel selbst steht das nicht.</param>
    public bool Includes(JellyfinItem item, IReadOnlySet<string>? startedSeries = null)
    {
        var isPlayed = item.UserData?.Played == true;
        var fits = Watched switch
        {
            WatchState.Unplayed => !isPlayed,
            WatchState.Played => isPlayed,
            WatchState.Started => item.Kind == ItemKind.Series ? startedSeries?.Contains(item.Id) == true : !isPlayed && item.ResumeSeconds > 0,
            _ => true,
        };
        return fits && (!OnlyFavorites || item.UserData?.IsFavorite == true)
            && (Era is null || item.ProductionYear is { } year && year >= Era.First && year <= Era.Last)
            && (Rating is null || Rating == item.OfficialRating);
    }

    internal IEnumerable<(string, string?)> Parameters(bool isStarted)
    {
        // Welche Serien angefangen sind, steht schon in den Kennungen.
        if (!isStarted && Watched switch { WatchState.Unplayed => "IsUnplayed", WatchState.Started => "IsResumable", WatchState.Played => "IsPlayed", _ => null } is { } name) yield return ("filters", name);
        if (OnlyFavorites) yield return ("filters", "IsFavorite");
        foreach (var year in Era?.Years ?? []) yield return ("years", $"{year}");
        if (Rating is not null) yield return ("officialRatings", Rating);
    }
}

public static class WatchStates
{
    public static readonly WatchState[] All = Enum.GetValues<WatchState>();

    public static string Title(this WatchState state) => state switch { WatchState.Unplayed => "Ungesehen", WatchState.Started => "Angefangen", WatchState.Played => "Gesehen", _ => "Alle" };
}

/// <summary>Was es in einer Liste zum Filtern gibt.</summary>
public sealed record FilterChoices(List<string> Genres, List<Era> Eras, List<string> Ratings)
{
    public static readonly FilterChoices None = new([], [], []);
}

public sealed partial class JellyfinClient
{
    private sealed record FoundFilters(List<string>? Genres, List<string>? OfficialRatings, List<int>? Years);

    /// <summary>Jahre, Altersfreigaben und Genres, die in dieser Liste vorkommen. Kann der Server das nicht, bleibt die Auswahl leer.</summary>
    public async Task<FilterChoices> FilterChoices(string? parentId, string[] types)
    {
        try
        {
            var found = await Send<FoundFilters>(HttpMethod.Get, "/Items/Filters", [.. UserQuery, .. Types(types), .. parentId is null ? Array.Empty<(string, string?)>() : [("parentId", parentId)]]);
            var order = StringComparer.Create(CultureInfo.CurrentCulture, CompareOptions.NumericOrdering | CompareOptions.IgnoreCase);
            List<string> Sorted(List<string>? values) => (values ?? []).Where(value => !string.IsNullOrEmpty(value)).Order(order).ToList();
            return new FilterChoices(Sorted(found.Genres), Era.Choices(found.Years ?? []), Sorted(found.OfficialRatings));
        }
        catch (Exception) { return JellyfinKit.FilterChoices.None; }
    }

    /// <summary>Serien, von denen schon etwas gesehen ist und noch etwas fehlt. Neueste zuerst.</summary>
    public async Task<List<string>> StartedSeries()
    {
        var next = NextUp(200);
        var open = await ResumeItems(["Episode"], 200);
        return open.Concat(await next).Select(episode => episode.SeriesId).OfType<string>().Distinct().ToList();
    }

    /// <summary>Macht aus Abfragen solche, die der Server versteht. Ob eine Serie gesehen ist, weiß er nur, wenn er nach nichts anderem gefragt wird.</summary>
    public async Task<List<TitleQuery>> Resolved(IEnumerable<TitleQuery> queries)
    {
        List<string>? started = null;
        List<TitleQuery> result = [];
        foreach (var query in queries)
        {
            if (query.Filter is null or { Watched: WatchState.All } || query.Types.Length == 0)
            {
                result.Add(query);
                continue;
            }
            foreach (var type in query.Types)
            {
                var single = query with { Types = [type] };
                if (type != "Series" || query.Filter.Watched != WatchState.Started) result.Add(single);
                // Die Kennungen stehen in der Adresse, deshalb höchstens hundert auf einmal.
                else result.AddRange((started ??= await StartedSeries()).Chunk(100).Select(ids => single with { Ids = ids }));
            }
        }
        return result;
    }

    /// <summary>Sammlungen und Wiedergabelisten, alle oder passend zu einem Suchwort. Listen mit Musik kann die App nicht abspielen.</summary>
    public async Task<List<JellyfinItem>> Lists(string type, string? term = null, int limit = 200) =>
        (await Items(types: [type], searchTerm: term, limit: limit)).Items.Where(item => item.MediaType != "Audio").ToList();

    /// <summary>Inhalt einer Wiedergabeliste in ihrer Reihenfolge, nur was die App abspielen kann.</summary>
    public async Task<List<JellyfinItem>> PlaylistItems(string playlistId)
    {
        List<JellyfinItem> found = [];
        HashSet<string> known = [];
        while (true)
        {
            var page = (await Page($"/Playlists/{playlistId}/Items", [("startIndex", $"{found.Count}"), ("limit", "200")])).Items;
            found.AddRange(page);
            var before = known.Count;
            known.UnionWith(page.Select(item => item.Id));
            if (page.Count < 200 || known.Count == before) break;
        }
        return found.Where(item => item.IsPlayable).DistinctBy(item => item.Id).ToList();
    }
}
