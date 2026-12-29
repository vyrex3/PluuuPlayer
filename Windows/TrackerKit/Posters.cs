using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PluuuPlayer.Trackers;

/// <summary>
/// Sucht zu einem Titel ein Poster, das jeder im Internet laden kann. Discord braucht so eine Adresse, denn an den eigenen Server kommt es nicht heran.
/// Gefragt wird nur mit den öffentlichen Kennungen des Titels, bei Anime auch mit seinem Namen.
/// </summary>
public sealed class PosterFinder(string appVersion, string? traktId = null, HttpClient? http = null)
{
    private static readonly HttpClient Shared = new() { Timeout = TimeSpan.FromSeconds(10) };
    private readonly HttpClient _http = http ?? Shared;

    /// <param name="ids">Kennungen des Films oder der Serie, Schlüssel klein geschrieben.</param>
    public async Task<string?> Find(string title, bool isMovie, bool isAnime, IReadOnlyDictionary<string, string> ids, CancellationToken cancel = default)
    {
        foreach (var way in Ways(isMovie, isAnime, ids))
        {
            try
            {
                var found = way switch
                {
                    "anilist" => await AniList(title, isMovie, ids, cancel),
                    "trakt" => await Trakt(isMovie, ids, cancel),
                    "tvmaze" => await TvMaze(ids, cancel),
                    _ => await Metahub(ids["imdb"], cancel),
                };
                if (IsUsable(found)) return found;
            }
            // Antwortet ein Dienst nicht, hilft vielleicht der nächste.
            catch (Exception error) when (error is HttpRequestException or JsonException or InvalidOperationException or OperationCanceledException && !cancel.IsCancellationRequested) { }
        }
        return null;
    }

    /// <summary>In welcher Reihenfolge gefragt wird. Jeder Dienst nur, wenn er mit den Kennungen etwas anfangen kann.</summary>
    internal IEnumerable<string> Ways(bool isMovie, bool isAnime, IReadOnlyDictionary<string, string> ids)
    {
        var hasImdb = ids.TryGetValue("imdb", out var imdb) && imdb.StartsWith("tt", StringComparison.Ordinal);
        if (isAnime || ids.ContainsKey("anilist")) yield return "anilist";
        if (traktId is not null && (hasImdb || ids.ContainsKey("tmdb") || !isMovie && ids.ContainsKey("tvdb"))) yield return "trakt";
        if (!isMovie && (hasImdb || ids.ContainsKey("tvdb"))) yield return "tvmaze";
        if (hasImdb) yield return "metahub";
    }

    /// <summary>Discord nimmt höchstens 256 Zeichen an, und nur verschlüsselte Adressen.</summary>
    internal static bool IsUsable(string? url) => url is { Length: > 0 and <= 256 } && Uri.TryCreate(url, UriKind.Absolute, out var address) && address.Scheme == Uri.UriSchemeHttps;

    private async Task<string?> AniList(string title, bool isMovie, IReadOnlyDictionary<string, string> ids, CancellationToken cancel)
    {
        int? Number(string name) => ids.TryGetValue(name, out var text) && int.TryParse(text, out var number) ? number : null;
        const string fields = "id format seasonYear startDate { year } title { romaji english native } synonyms coverImage { extraLarge large }";
        var (query, variables) = Number("anilist") is { } id ? ($"query($i:Int){{ Media(id:$i,type:ANIME){{ {fields} }} }}", new JsonObject { ["i"] = id })
            : (Number("mal") ?? Number("myanimelist")) is { } mal ? ($"query($i:Int){{ Media(idMal:$i,type:ANIME){{ {fields} }} }}", new JsonObject { ["i"] = mal })
            : ($"query($t:String){{ Page(perPage:10){{ media(search:$t,type:ANIME){{ {fields} }} }} }}", new JsonObject { ["t"] = title });
        using var request = new HttpRequestMessage(HttpMethod.Post, "https://graphql.anilist.co")
        {
            Content = new StringContent(new JsonObject { ["query"] = query, ["variables"] = variables }.ToJsonString(), Encoding.UTF8, new MediaTypeHeaderValue("application/json")),
        };
        if (await Ask(request, cancel) is not { } answer) return null;
        var media = answer["data"]?["Media"];
        if (media is null && answer["data"]?["Page"]?["media"] is JsonArray found && CharacterService.Best(title, null, isMovie, found) is { } best)
            media = found.FirstOrDefault(entry => entry?["id"]?.GetValue<int>() == best);
        return media?["coverImage"]?["extraLarge"]?.GetValue<string?>() ?? media?["coverImage"]?["large"]?.GetValue<string?>();
    }

    private async Task<string?> Trakt(bool isMovie, IReadOnlyDictionary<string, string> ids, CancellationToken cancel)
    {
        var kind = isMovie ? "movie" : "show";
        var (source, id) = new[] { "tmdb", "imdb", "tvdb" }.Where(ids.ContainsKey).Select(name => (name, ids[name])).First();
        using var request = new HttpRequestMessage(HttpMethod.Get, $"https://api.trakt.tv/search/{source}/{Uri.EscapeDataString(id)}?type={kind}&extended=images");
        request.Headers.Add("trakt-api-version", "2");
        request.Headers.Add("trakt-api-key", traktId);
        return (await Ask(request, cancel) as JsonArray)?.FirstOrDefault()?[kind]?["images"]?["poster"] is JsonArray { Count: > 0 } posters && posters[0]?.GetValue<string?>() is { } poster
            ? poster.StartsWith("https", StringComparison.Ordinal) ? poster : "https://" + poster : null;
    }

    private async Task<string?> TvMaze(IReadOnlyDictionary<string, string> ids, CancellationToken cancel)
    {
        var way = ids.TryGetValue("tvdb", out var tvdb) ? $"thetvdb={Uri.EscapeDataString(tvdb)}" : $"imdb={Uri.EscapeDataString(ids["imdb"])}";
        using var request = new HttpRequestMessage(HttpMethod.Get, $"https://api.tvmaze.com/lookup/shows?{way}");
        return (await Ask(request, cancel))?["image"]?["medium"]?.GetValue<string?>();
    }

    private async Task<string?> Metahub(string imdb, CancellationToken cancel)
    {
        var address = $"https://images.metahub.space/poster/medium/{Uri.EscapeDataString(imdb)}/img";
        using var request = Prepared(new HttpRequestMessage(HttpMethod.Get, address));
        using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancel);
        return response.IsSuccessStatusCode && response.Content.Headers.ContentType?.MediaType?.StartsWith("image/", StringComparison.Ordinal) == true ? address : null;
    }

    private HttpRequestMessage Prepared(HttpRequestMessage request)
    {
        request.Headers.TryAddWithoutValidation("User-Agent", $"pluuu-player/{appVersion}");
        return request;
    }

    private async Task<JsonNode?> Ask(HttpRequestMessage request, CancellationToken cancel)
    {
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        using var response = await _http.SendAsync(Prepared(request), cancel);
        return response.IsSuccessStatusCode ? JsonNode.Parse(await response.Content.ReadAsStringAsync(cancel)) : null;
    }
}
