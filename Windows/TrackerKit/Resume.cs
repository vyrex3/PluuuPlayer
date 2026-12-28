using System.Text.Json.Nodes;

namespace PluuuPlayer.Trackers;

/// <summary>Ein angefangener Titel und die Stelle, die sich ein Dienst gemerkt hat.</summary>
/// <param name="Item">Film oder Serie.</param>
/// <param name="Season">Nur bei Folgen.</param>
/// <param name="Progress">In Prozent. Eine Zeit in Sekunden kennen die Dienste nicht.</param>
public sealed record PausedTitle(DiscoverItem Item, int? Season, int? Number, double Progress, DateTimeOffset At)
{
    /// <summary>Stelle in Sekunden bei einer Laufzeit. Ganz am Anfang oder am Ende lohnt sich das Weiterschauen nicht.</summary>
    public static double? Seconds(double progress, double? runtime) =>
        runtime is > 0 and var length && progress is >= 0.5 and <= 97 ? length * progress / 100 : null;
}

/// <summary>Weiterschauen: die gemerkten Stellen bei Trakt, Simkl und WeTrakr.</summary>
public sealed partial class TrackerClient
{
    public static bool KeepsPosition(TrackerService service) => service is TrackerService.Trakt or TrackerService.Simkl or TrackerService.WeTrakr;

    /// <summary>Angefangene Filme und Folgen, der zuletzt geschaute zuerst.</summary>
    public async Task<List<PausedTitle>> Paused(TrackerToken token, int limit = 30, CancellationToken cancel = default)
    {
        List<PausedTitle?> found;
        switch (service)
        {
            case TrackerService.Trakt:
                found = [.. List((await GetTrakt($"/sync/playback?extended=full,images&page=1&limit={limit}", token, cancel)).Json).Select(PausedTrakt)];
                break;
            case TrackerService.Simkl:
                found = [.. List((await GetSimkl("https://api.simkl.com/sync/playback", token, cancel, ("limit", $"{limit}"))).Json).Select(PausedSimkl)];
                break;
            case TrackerService.WeTrakr:
                var movies = GetWeTrakr($"/sync/tracking/playing/movies?limit={limit}&extended=movie_level_1", token, cancel);
                var episodes = GetWeTrakr($"/sync/tracking/playing/episodes?limit={limit}&extended=show_level_1", token, cancel);
                await Task.WhenAll(movies, episodes);
                found = [.. List((await movies).Json).Concat(List((await episodes).Json)).Select(PausedWeTrakr)];
                break;
            default: return [];
        }
        return [.. found.OfType<PausedTitle>().OrderByDescending(title => title.At).Take(limit)];

        static IEnumerable<JsonNode?> List(JsonNode? json) => json as JsonArray ?? [];
    }

    internal static PausedTitle? PausedTrakt(JsonNode? node) => Trakt(node) is { } item ? Read(item, Node(node, "episode"), "season", "number", node, "progress", "paused_at") : null;

    internal static PausedTitle? PausedSimkl(JsonNode? node)
    {
        var (media, kind) = Node(node, "movie") is { } movie ? (movie, DiscoverKind.Movie) : Node(node, "anime") is { } anime ? (anime, DiscoverKind.Anime) : (Node(node, "show"), DiscoverKind.Show);
        if (Simkl(media, kind) is not { } item) return null;
        var episode = Node(node, "episode");
        // Simkl zählt Anime ohne Staffeln. Jellyfin zählt wie TVDB, und diese Nummern nennt Simkl daneben.
        return Number(episode, "tvdb_number") is not null ? Read(item, episode, "tvdb_season", "tvdb_number", node, "progress", "paused_at")
            : Read(item, episode, "season", "number", node, "progress", "paused_at");
    }

    internal static PausedTitle? PausedWeTrakr(JsonNode? node)
    {
        var playback = Node(node, "playback");
        if (Node(node, "show")?.DeepClone() is JsonObject show)
        {
            // Bei Folgen steht die Serie nur mit Titel und Kennungen dabei, ohne zu sagen, dass es eine ist.
            show["type"] = "show";
            return WeTrakr(show) is { } series ? Read(series, node, "season_number", "number", playback, "progress_percent", "tracked_at") : null;
        }
        return WeTrakr(node) is { IsMovie: true } film ? Read(film, null, "", "", playback, "progress_percent", "tracked_at") : null;
    }

    private static PausedTitle? Read(DiscoverItem item, JsonNode? episode, string season, string number, JsonNode? state, string progress, string moment)
    {
        if (Decimal(state, progress) is not { } percent || Moment(state, moment) is not { } at) return null;
        if (item.IsMovie) return new PausedTitle(item, null, null, percent, at);
        return Number(episode, number) is { } count ? new PausedTitle(item, Number(episode, season) ?? 1, count, percent, at) : null;
    }
}
