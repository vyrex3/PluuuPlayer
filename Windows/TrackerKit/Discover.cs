using System.Globalization;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace PluuuPlayer.Trackers;

public enum DiscoverKind { Movie, Show, Anime }

/// <summary>Ein Titel aus dem Katalog eines Dienstes, für den Bereich „Erkunden".</summary>
public sealed record DiscoverItem
{
    public required TrackerService Service { get; init; }
    /// <summary>Nummer beim Dienst. Filme und Serien zählen dort getrennt.</summary>
    public required string Id { get; init; }
    public DiscoverKind Kind { get; init; }
    public required string Title { get; init; }
    public string? OtherTitle { get; init; }
    public int? Year { get; init; }
    public string? Poster { get; init; }
    public string? Backdrop { get; init; }
    /// <summary>Von 0 bis 10.</summary>
    public double? Rating { get; init; }
    public int? Minutes { get; init; }
    public int? Episodes { get; init; }
    public string? Overview { get; init; }
    public List<string> Genres { get; init; } = [];
    public string? Trailer { get; init; }
    public string? Link { get; init; }
    /// <summary>Was die Liste über den Titel sagt, etwa „2.172 schauen gerade".</summary>
    public string? Note { get; init; }
    /// <summary>Nächste Folge, etwa „S2 E3".</summary>
    public string? Episode { get; init; }
    public DateTimeOffset? Date { get; init; }
    /// <summary>Kennungen, Schlüssel klein geschrieben: "imdb", "tmdb", "tvdb", "anilist", "mal".</summary>
    public Dictionary<string, string> Ids { get; init; } = [];

    [JsonIgnore] public string Key => $"{Service}-{(Kind == DiscoverKind.Movie ? "film" : "serie")}-{Id}";
    [JsonIgnore] public bool IsMovie => Kind == DiscoverKind.Movie;
}

/// <summary>Eine Reihe im Bereich „Erkunden".</summary>
/// <param name="NeedsLogin">Gibt es nur mit Anmeldung, etwa die Merkliste.</param>
/// <param name="HasMore">Lässt sich über die erste Seite hinaus blättern.</param>
/// <param name="IsMovies">null: gemischt.</param>
public sealed record DiscoverRow(string Id, string Title, bool NeedsLogin = false, bool HasMore = true, bool? IsMovies = null)
{
    public const string Watchlist = "merkliste";
    public const string Upcoming = "demnaechst";
}

/// <param name="Total">Wie viele es insgesamt gibt, falls der Dienst es sagt.</param>
public sealed record DiscoverPage(List<DiscoverItem> Items, int? Total = null, bool HasMore = false);

public sealed record DiscoverDetails(DiscoverItem Item, List<DiscoverItem> Related);

/// <summary>Kataloge der Dienste: Merkliste, Empfehlungen, Angesagtes, Suche.</summary>
public sealed partial class TrackerClient
{
    public static readonly TrackerService[] DiscoverServices = [TrackerService.Trakt, TrackerService.Simkl, TrackerService.WeTrakr, TrackerService.AniList];
    private const int PageSize = 40;

    /// <summary>Simkl verlangt, dass seine Listen den Namen und das Wort „Trending" oder „Popular" im Titel tragen.</summary>
    public static IReadOnlyList<DiscoverRow> Rows(TrackerService service) => service switch
    {
        TrackerService.Trakt =>
        [
            new(DiscoverRow.Watchlist, "Merkliste", true, false), new(DiscoverRow.Upcoming, "Demnächst", true, false, false),
            new("empfohlen-filme", "Empfohlene Filme", true, false, true), new("empfohlen-serien", "Empfohlene Serien", true, false, false),
            new("angesagt-filme", "Angesagte Filme", IsMovies: true), new("angesagt-serien", "Angesagte Serien", IsMovies: false),
            new("beliebt-filme", "Beliebte Filme", IsMovies: true), new("beliebt-serien", "Beliebte Serien", IsMovies: false),
            new("erwartet-filme", "Heiß erwartete Filme", IsMovies: true), new("erwartet-serien", "Heiß erwartete Serien", IsMovies: false),
            new("kino", "An der Kinokasse", HasMore: false, IsMovies: true),
        ],
        TrackerService.Simkl =>
        [
            new(DiscoverRow.Watchlist, "Merkliste", true, false),
            new("heute-filme", "Simkl Trending: Filme", IsMovies: true), new("heute-serien", "Simkl Trending: Serien", IsMovies: false),
            new("heute-anime", "Simkl Trending: Anime", IsMovies: false),
            new("monat-filme", "Simkl Popular: Filme des Monats", IsMovies: true), new("monat-serien", "Simkl Popular: Serien des Monats", IsMovies: false),
            new("monat-anime", "Simkl Popular: Anime des Monats", IsMovies: false), new("heimkino", "Neu fürs Heimkino", IsMovies: true),
        ],
        TrackerService.WeTrakr =>
        [
            new(DiscoverRow.Watchlist, "Merkliste", true, false), new(DiscoverRow.Upcoming, "Demnächst", true, false, false),
            new("passend", "Passend zu deiner Merkliste", true, false),
            new("angesagt-filme", "Angesagte Filme", IsMovies: true), new("angesagt-serien", "Angesagte Serien", IsMovies: false),
            new("beliebt-filme", "Beliebte Filme", IsMovies: true), new("beliebt-serien", "Beliebte Serien", IsMovies: false),
            new("vorgemerkt-filme", "Oft vorgemerkte Filme", IsMovies: true), new("vorgemerkt-serien", "Oft vorgemerkte Serien", IsMovies: false),
        ],
        TrackerService.AniList =>
        [
            new(DiscoverRow.Watchlist, "Merkliste", true, false), new(DiscoverRow.Upcoming, "Demnächst", true, false),
            new("empfohlen", "Empfohlen für dich", true, false),
            new("angesagt", "Gerade angesagt"), new("season", "Beliebt in dieser Season"), new("naechste", "Nächste Season"),
            new("beste", "Bestbewertet"), new("filme", "Anime-Filme", IsMovies: true),
        ],
        _ => [],
    };

    /// <summary>Lädt eine Seite einer Reihe. Seiten beginnen bei 1.</summary>
    public async Task<DiscoverPage> Load(DiscoverRow row, int page = 1, TrackerToken? token = null, CancellationToken cancel = default) => service switch
    {
        TrackerService.Trakt => await LoadTrakt(row.Id, page, token, cancel),
        TrackerService.Simkl => await LoadSimkl(row.Id, page, token, cancel),
        TrackerService.WeTrakr => await LoadWeTrakr(row.Id, page, token, cancel),
        TrackerService.AniList => (await LoadAniList([row], page, token, cancel)).GetValueOrDefault(row.Id) ?? new DiscoverPage([]),
        _ => new DiscoverPage([]),
    };

    /// <summary>
    /// Lädt mehrere Reihen und meldet jede, sobald sie da ist. AniList erlaubt nur 30 Anfragen in der Minute, dort holt eine Anfrage alle auf einmal.
    /// </summary>
    public async Task LoadAll(IEnumerable<DiscoverRow> rows, TrackerToken? token, Action<DiscoverRow, DiscoverPage?, Exception?> found, CancellationToken cancel = default)
    {
        var wanted = rows.Where(row => !row.NeedsLogin || token is not null).ToList();
        if (service == TrackerService.AniList)
        {
            foreach (var group in wanted.GroupBy(row => row.NeedsLogin))
            {
                try
                {
                    var pages = await Task.Run(() => LoadAniList([.. group], 1, token, cancel), cancel);
                    foreach (var row in group) found(row, pages.GetValueOrDefault(row.Id) ?? new DiscoverPage([]), null);
                }
                catch (Exception error) when (IsExpected(error, cancel)) { foreach (var row in group) found(row, null, error); }
            }
            return;
        }
        // Eigene Listen nacheinander, so verlangt es Simkl. Der Rest liegt fertig bereit und darf gleichzeitig kommen.
        // Gelesen wird abseits der Oberfläche, die Listen sind groß. Gemeldet wird dort, wo der Aufrufer wartet.
        async Task One(DiscoverRow row)
        {
            try { found(row, await Task.Run(() => Load(row, 1, token, cancel), cancel), null); }
            catch (Exception error) when (IsExpected(error, cancel)) { found(row, null, error); }
        }
        async Task Own() { foreach (var row in wanted.Where(row => row.NeedsLogin)) await One(row); }
        await Task.WhenAll([Own(), .. wanted.Where(row => !row.NeedsLogin).Select(One)]);
    }

    private static bool IsExpected(Exception error, CancellationToken cancel) =>
        error is TrackerException or HttpRequestException || error is OperationCanceledException && !cancel.IsCancellationRequested;

    /// <summary>Simkl sucht nur für angemeldete Benutzer.</summary>
    public static bool SearchNeedsLogin(TrackerService service) => service == TrackerService.Simkl;

    public async Task<DiscoverPage> SearchTitles(string term, int page = 1, TrackerToken? token = null, CancellationToken cancel = default)
    {
        switch (service)
        {
            case TrackerService.Trakt:
                return Pages(await GetTrakt($"/search/movie,show?query={Uri.EscapeDataString(term)}&extended=full,images&page={page}&limit={PageSize}", token, cancel), page, node => Trakt(node));
            case TrackerService.Simkl:
                return Pages(await GetSimkl("https://api.simkl.com/search/all", token, cancel, ("q", term), ("extended", "full"), ("page", $"{page}"), ("limit", $"{PageSize}")), page, node => Simkl(node, null));
            case TrackerService.WeTrakr:
                return Pages(await GetWeTrakr($"/search?q={Uri.EscapeDataString(term)}&filter_type=media&page={page}&limit={PageSize}", token, cancel), page, WeTrakr);
            default:
                var data = await GraphQL($"query($t:String,$p:Int){{ Page(page:$p,perPage:{PageSize}){{ pageInfo {{ hasNextPage }} media(search:$t,type:ANIME,isAdult:false,sort:SEARCH_MATCH){{ {MediaFields} }} }} }}",
                    new JsonObject { ["t"] = term, ["p"] = page });
                return AniListPage(data?["Page"]);
        }
    }

    /// <summary>Beschreibung, Trailer und ähnliche Titel. Was nicht zu bekommen ist, bleibt, wie es war.</summary>
    public async Task<DiscoverDetails> Details(DiscoverItem item, CancellationToken cancel = default)
    {
        try
        {
            switch (service)
            {
                case TrackerService.Trakt:
                {
                    var path = $"/{(item.IsMovie ? "movies" : "shows")}/{item.Id}";
                    var (full, german, related) = (GetTrakt(path + "?extended=full,images", null, cancel), Quiet(GetTrakt(path + "/translations/de", null, cancel)),
                        Quiet(GetTrakt(path + "/related?extended=full,images&limit=20", null, cancel)));
                    var found = Trakt((await full).Json, item.Kind) ?? item;
                    // Die Listen gibt es nur auf Englisch, zu jedem Titel aber fast immer auch eine deutsche Beschreibung.
                    var local = (await german)?.Json as JsonArray;
                    var (title, overview) = (local?.Select(node => Text(node, "title")).FirstOrDefault(Filled), local?.Select(node => Text(node, "overview")).FirstOrDefault(Filled));
                    return new DiscoverDetails(found with { Title = title ?? found.Title, OtherTitle = title is null || title == found.Title ? found.OtherTitle : found.Title,
                        Overview = overview ?? found.Overview, Note = item.Note, Date = item.Date, Episode = item.Episode }, Items((await related)?.Json, node => Trakt(node, item.Kind)));
                }
                case TrackerService.Simkl:
                {
                    var json = (await GetSimkl($"https://api.simkl.com/{item.Kind switch { DiscoverKind.Movie => "movies", DiscoverKind.Anime => "anime", _ => "tv" }}/{item.Id}", null, cancel, ("extended", "full"))).Json;
                    var found = Simkl(json, item.Kind) ?? item;
                    return new DiscoverDetails(found with { Note = item.Note }, Items(json?["users_recommendations"], node => Simkl(node, item.Kind)));
                }
                case TrackerService.WeTrakr:
                {
                    var (kind, level) = item.IsMovie ? ("movies", "movie") : ("shows", "show");
                    var (full, related) = (GetWeTrakr($"/{kind}/{item.Id}?append=videos&extended={level}_level_1,{level}_level_2", null, cancel),
                        Quiet(GetWeTrakr($"/{kind}/{item.Id}/similar?limit=20&extended={level}_level_1", null, cancel)));
                    var found = WeTrakr((await full).Json) ?? item;
                    return new DiscoverDetails(found with { Note = item.Note, Date = item.Date, Episode = item.Episode }, Items((await related)?.Json, WeTrakr));
                }
                default:
                {
                    var data = await GraphQL($"query($id:Int){{ Media(id:$id){{ {MediaFields} recommendations(sort:RATING_DESC,perPage:20){{ nodes {{ mediaRecommendation {{ type isAdult {MediaFields} }} }} }} }} }}",
                        new JsonObject { ["id"] = int.Parse(item.Id, CultureInfo.InvariantCulture) });
                    return new DiscoverDetails((AniList(data?["Media"]) ?? item) with { Note = item.Note, Date = item.Date, Episode = item.Episode },
                        Items(data?["Media"]?["recommendations"]?["nodes"], node => Recommendation(node?["mediaRecommendation"])));
                }
            }
        }
        catch (Exception error) when (IsExpected(error, cancel)) { return new DiscoverDetails(item, []); }
    }

    /// <summary>Setzt einen Titel auf die Merkliste oder nimmt ihn herunter.</summary>
    public async Task SetWatchlist(DiscoverItem item, bool isOn, TrackerToken token)
    {
        if (service == TrackerService.AniList)
        {
            var id = int.Parse(item.Id, CultureInfo.InvariantCulture);
            var entry = (await GraphQL("query($id:Int){ Media(id:$id){ mediaListEntry { id status } } }", new JsonObject { ["id"] = id }, token))?["Media"]?["mediaListEntry"];
            var status = Text(entry, "status");
            if (isOn)
            {
                // Läuft oder fertig soll nie wieder zu „geplant" werden.
                if (status is not null and not "PLANNING") throw new TrackerException(TrackerFailure.AlreadyListed);
                if (status is null) await GraphQL("mutation($id:Int){ SaveMediaListEntry(mediaId:$id, status:PLANNING){ id } }", new JsonObject { ["id"] = id }, token);
            }
            else if (status == "PLANNING" && Number(entry, "id") is { } entryId)
                await GraphQL("mutation($id:Int){ DeleteMediaListEntry(id:$id){ deleted } }", new JsonObject { ["id"] = entryId }, token);
            return;
        }
        var (_, code) = await Send(WatchlistRequest(item, isOn, token));
        Check(code);
    }

    internal HttpRequestMessage WatchlistRequest(DiscoverItem item, bool isOn, TrackerToken token)
    {
        var entry = new JsonObject { ["ids"] = OwnIds(item) };
        if (service == TrackerService.Simkl && isOn) entry["to"] = "plantowatch";
        if (service == TrackerService.WeTrakr) entry["status"] = "planning";
        var address = service switch
        {
            TrackerService.Trakt => "https://api.trakt.tv/sync/watchlist" + (isOn ? "" : "/remove"),
            TrackerService.Simkl => SimklAddress(isOn ? "https://api.simkl.com/sync/add-to-list" : "https://api.simkl.com/sync/history/remove"),
            _ => "https://api.wetrakr.com/sync/tracking" + (isOn ? "" : "/remove"),
        };
        return Signed(JsonRequest(address, new JsonObject { [Group(item)] = new JsonArray(entry) }), token);
    }

    /// <summary>Bewertet mit 1 bis 10.</summary>
    public async Task Rate(DiscoverItem item, int stars, TrackerToken token)
    {
        stars = Math.Clamp(stars, 1, 10);
        if (service == TrackerService.AniList)
        {
            await GraphQL("mutation($id:Int,$s:Int){ SaveMediaListEntry(mediaId:$id, scoreRaw:$s){ id } }",
                new JsonObject { ["id"] = int.Parse(item.Id, CultureInfo.InvariantCulture), ["s"] = stars * 10 }, token);
            return;
        }
        var (_, code) = await Send(RateRequest(item, stars, token));
        Check(code);
    }

    internal HttpRequestMessage RateRequest(DiscoverItem item, int stars, TrackerToken token) => Signed(JsonRequest(service switch
    {
        TrackerService.Trakt => "https://api.trakt.tv/sync/ratings", TrackerService.Simkl => SimklAddress("https://api.simkl.com/sync/ratings"),
        _ => "https://api.wetrakr.com/sync/ratings",
    }, new JsonObject { [Group(item)] = new JsonArray(new JsonObject { ["ids"] = OwnIds(item), ["rating"] = stars }) }), token);

    private static string Group(DiscoverItem item) => item.Kind switch
    {
        DiscoverKind.Movie => "movies", DiscoverKind.Anime when item.Service == TrackerService.Simkl => "anime", _ => "shows",
    };

    /// <summary>Kennungen, an denen der Dienst seinen eigenen Titel sicher erkennt.</summary>
    private JsonObject OwnIds(DiscoverItem item)
    {
        var ids = JsonIds(item.Ids);
        var name = service switch { TrackerService.Trakt => "trakt", TrackerService.Simkl => "simkl", _ => null };
        if (name is not null && int.TryParse(item.Id, out var number)) return new JsonObject { [name] = number };
        return ids;
    }

    private static HttpRequestMessage Signed(HttpRequestMessage request, TrackerToken? token)
    {
        if (token is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token.AccessToken);
        return request;
    }

    /// <summary>Nimmt einen Titel in die eigene Sammlung auf oder wieder heraus. Das kennt nur Trakt.</summary>
    public async Task SetCollection(DiscoverItem item, bool isOn, TrackerToken token)
    {
        var (_, code) = await Send(CollectionRequest(item, isOn, token));
        Check(code);
    }

    internal HttpRequestMessage CollectionRequest(DiscoverItem item, bool isOn, TrackerToken token) =>
        Signed(JsonRequest("https://api.trakt.tv/sync/collection" + (isOn ? "" : "/remove"), new JsonObject { [Group(item)] = new JsonArray(new JsonObject { ["ids"] = OwnIds(item) }) }), token);

    /// <summary>Vorsilbe für selbst angelegte Listen.</summary>
    private const string OwnList = "eigene-";

    /// <summary>Reihen der eigenen Bibliothek. Selbst angelegte Listen kommen mit <see cref="OwnLists"/> dazu.</summary>
    public static IReadOnlyList<DiscoverRow> Library(TrackerService service) => service != TrackerService.Trakt ? [] :
    [
        new(DiscoverRow.Watchlist, "Merkliste", true, false), new("sammlung-filme", "Deine Filme", true, false, true), new("sammlung-serien", "Deine Serien", true, false, false),
        new("gesehen-filme", "Gesehene Filme", true, false, true), new("gesehen-serien", "Gesehene Serien", true, false, false),
        new("bewertet-filme", "Bewertete Filme", true, false, true), new("bewertet-serien", "Bewertete Serien", true, false, false),
    ];

    /// <summary>Eigene Listen, die jemand bei Trakt angelegt hat.</summary>
    public async Task<List<DiscoverRow>> OwnLists(TrackerToken token, CancellationToken cancel = default) => service != TrackerService.Trakt ? []
        : ((await GetTrakt("/users/me/lists?page=1&limit=50", token, cancel)).Json as JsonArray ?? []).Select(list =>
            IdText(Node(list, "ids"), "trakt") is { } id && Number(list, "item_count") > 0 ? new DiscoverRow(OwnList + id, Text(list, "name") ?? "Liste", true, false) : null).OfType<DiscoverRow>().ToList();

    // Trakt

    /// <summary>Sammlung, Gesehenes und Bewertungen.</summary>
    private async Task<DiscoverPage> LoadLibrary(string row, TrackerToken? token, CancellationToken cancel)
    {
        var isMovie = row.EndsWith("filme", StringComparison.Ordinal);
        var type = isMovie ? "movies" : "shows";
        var (path, moment) = row.Split('-')[0] switch
        {
            "sammlung" => ($"/sync/collection/{type}", isMovie ? "collected_at" : "last_collected_at"), "gesehen" => ($"/sync/watched/{type}", "last_watched_at"),
            "bewertet" => ($"/sync/ratings/{type}", "rated_at"), _ => ($"/users/me/lists/{row[OwnList.Length..]}/items", "listed_at"),
        };
        // Bei Serien kämen sonst alle Folgen mit.
        var extended = !isMovie && !row.StartsWith("bewertet", StringComparison.Ordinal) ? "full,images,noseasons" : "full,images";
        var found = Items((await GetTrakt($"{path}?extended={extended}&page=1&limit=1000", token, cancel)).Json, entry => Trakt(entry, isMovie ? DiscoverKind.Movie : DiscoverKind.Show) is not { } item ? null : item with
        {
            Date = Moment(entry, moment),
            Note = row.StartsWith("bewertet", StringComparison.Ordinal) && Number(entry, "rating") is { } rating ? $"Deine Wertung: {rating}"
                : row == "gesehen-filme" && Number(entry, "plays") is > 1 and var plays ? $"{plays}-mal gesehen" : null,
        });
        found = [.. found.OrderByDescending(item => item.Date).Select(item => item with { Date = null })];
        return new DiscoverPage(found, found.Count);
    }

    private async Task<DiscoverPage> LoadTrakt(string row, int page, TrackerToken? token, CancellationToken cancel)
    {
        if (row.Split('-')[0] is "sammlung" or "gesehen" or "bewertet" or "eigene") return await LoadLibrary(row, token, cancel);
        const string Full = "extended=full,images";
        var kind = row.EndsWith("filme", StringComparison.Ordinal) || row == "kino" ? DiscoverKind.Movie : DiscoverKind.Show;
        var type = kind == DiscoverKind.Movie ? "movies" : "shows";
        switch (row)
        {
            case DiscoverRow.Watchlist:
                var saved = Items((await GetTrakt($"/sync/watchlist?{Full}&page=1&limit=250", token, cancel)).Json, node => Trakt(node) is { } item ? item with { Date = Moment(node, "listed_at") } : null);
                saved = [.. saved.OrderByDescending(item => item.Date).Select(item => item with { Date = null })];
                return new DiscoverPage(saved, saved.Count);
            case DiscoverRow.Upcoming:
                return new DiscoverPage(OnePerShow(Items((await GetTrakt($"/calendars/my/shows/{DateTime.Today:yyyy-MM-dd}/14?{Full}", token, cancel)).Json, node =>
                    Trakt(node) is { } item ? item with { Date = Moment(node, "first_aired"), Episode = EpisodeName(node?["episode"], "season", "number") } : null)));
            case "empfohlen-filme" or "empfohlen-serien":
                return new DiscoverPage(Items((await GetTrakt($"/recommendations/{type}?{Full}&limit={PageSize}&ignore_collected=true&ignore_watchlisted=true", token, cancel)).Json, node => Trakt(node, kind)));
            case "kino":
                return new DiscoverPage(Items((await GetTrakt($"/movies/boxoffice?{Full}", null, cancel)).Json, node =>
                    Trakt(node) is { } item ? item with { Note = Number(node, "revenue") is { } dollars ? $"{dollars / 1e6:0.0} Mio. $ am Wochenende" : null } : null));
            default:
                var list = row.Split('-')[0] switch { "angesagt" => "trending", "beliebt" => "popular", _ => "anticipated" };
                return Pages(await GetTrakt($"/{type}/{list}?{Full}&page={page}&limit={PageSize}", null, cancel), page, node => Trakt(node, kind));
        }
    }

    private Task<Answer> GetTrakt(string path, TrackerToken? token, CancellationToken cancel) => Get("https://api.trakt.tv" + path, token, cancel);

    /// <param name="node">Der Titel selbst oder ein Eintrag, der ihn unter "movie" oder "show" enthält.</param>
    internal static DiscoverItem? Trakt(JsonNode? node, DiscoverKind kind = DiscoverKind.Movie)
    {
        var (media, type) = Node(node, "movie") is { } movie ? (movie, DiscoverKind.Movie) : Node(node, "show") is { } show ? (show, DiscoverKind.Show) : (node, kind);
        if (IdText(Node(media, "ids"), "trakt") is not { } id || Text(media, "title") is not { } title) return null;
        var ids = Node(media, "ids");
        return new DiscoverItem
        {
            Service = TrackerService.Trakt, Id = id, Kind = type, Title = title, OtherTitle = Other(Text(media, "original_title"), title), Year = Number(media, "year"),
            Poster = Image(media, "poster"), Backdrop = Image(media, "fanart"), Rating = Score(Decimal(media, "rating")), Minutes = Positive(Number(media, "runtime")),
            Episodes = Positive(Number(media, "aired_episodes")), Overview = Text(media, "overview"), Genres = GenreNames(media), Trailer = Text(media, "trailer"),
            Link = $"https://trakt.tv/{(type == DiscoverKind.Movie ? "movies" : "shows")}/{Text(ids, "slug") ?? id}", Ids = KnownIds(ids),
            Note = Number(node, "watchers") is { } watching ? $"{watching:N0} schauen gerade" : Number(node, "list_count") is { } lists ? $"Auf {lists:N0} Listen" : null,
        };

        static string? Image(JsonNode? media, string name) => (Node(media, "images")?[name] as JsonArray)?.FirstOrDefault() is JsonValue value && value.TryGetValue<string>(out var path) && path.Length > 0
            ? path.StartsWith("http", StringComparison.Ordinal) ? path : "https://" + path : null;
    }

    // Simkl

    private async Task<DiscoverPage> LoadSimkl(string row, int page, TrackerToken? token, CancellationToken cancel)
    {
        if (row == DiscoverRow.Watchlist)
        {
            List<(DiscoverItem Item, DateTimeOffset? Added)> all = [];
            foreach (var (path, kind) in new[] { ("movies", DiscoverKind.Movie), ("shows", DiscoverKind.Show), ("anime", DiscoverKind.Anime) })
            {
                var json = (await GetSimkl($"https://api.simkl.com/sync/all-items/{path}/plantowatch", token, cancel, ("extended", "ids_only"))).Json;
                foreach (var entry in new[] { "movies", "shows", "anime" }.SelectMany(name => json is JsonObject ? json[name] as JsonArray ?? [] : []))
                    if (Simkl(Node(entry, "movie") ?? Node(entry, "show") ?? Node(entry, "anime"), kind) is { } item) all.Add((item, Moment(entry, "added_to_watchlist_at")));
            }
            var items = all.OrderByDescending(entry => entry.Added).Select(entry => entry.Item).DistinctBy(item => item.Key).ToList();
            return new DiscoverPage(items, items.Count);
        }
        var type = row.EndsWith("serien", StringComparison.Ordinal) ? DiscoverKind.Show : row.EndsWith("anime", StringComparison.Ordinal) ? DiscoverKind.Anime : DiscoverKind.Movie;
        var folder = type switch { DiscoverKind.Movie => "movies", DiscoverKind.Show => "tv", _ => "anime" };
        // Die erste Seite kommt aus der kleinen Datei. Erst wer weiterblättert, braucht die große mit 500 Titeln.
        var size = page == 1 ? 100 : 500;
        var address = row == "heimkino" ? $"https://data.simkl.in/discover/dvd/releases_{size}.json"
            : $"https://data.simkl.in/discover/trending/{folder}/{(row.StartsWith("heute", StringComparison.Ordinal) ? "today" : "month")}_{size}.json";
        var found = Items((await GetSimkl(address, null, cancel)).Json, node => Simkl(node, type) is { } item
            ? item with { Note = Positive(Number(node, "watched")) is { } count && row != "heimkino" ? $"{count:N0} Zuschauer" : null } : null);
        return new DiscoverPage([.. found.Skip((page - 1) * PageSize).Take(PageSize)], page == 1 ? null : found.Count, page * PageSize < 500 && (page == 1 || found.Count > page * PageSize));
    }

    private string SimklAddress(string address, params (string, string)[] fields) =>
        address + "?" + Form([.. fields, ("client_id", _clientId), ("app-name", "pluuu-player"), ("app-version", appVersion)]);

    private Task<Answer> GetSimkl(string address, TrackerToken? token, CancellationToken cancel, params (string, string)[] fields) => Get(SimklAddress(address, fields), token, cancel);

    /// <param name="kind">null: steht beim Eintrag selbst.</param>
    internal static DiscoverItem? Simkl(JsonNode? node, DiscoverKind? kind)
    {
        var ids = Node(node, "ids");
        if ((IdText(ids, "simkl_id") ?? IdText(ids, "simkl")) is not { } id || Text(node, "title") is not { } title) return null;
        var genres = (node?["genres"] as JsonArray ?? []).Select(genre => genre?.ToString() ?? "").ToList();
        // Titel für Erwachsene haben in Vorschlägen nichts verloren.
        if (genres.Any(genre => genre is "Hentai" or "Erotica")) return null;
        var type = kind ?? (Text(node, "endpoint_type") ?? Text(node, "type")) switch { "movies" or "movie" => DiscoverKind.Movie, "anime" => DiscoverKind.Anime, _ => DiscoverKind.Show };
        var release = Text(node, "release_date");
        var ratings = Node(node, "ratings");
        var folder = type switch { DiscoverKind.Movie => "movies", DiscoverKind.Anime => "anime", _ => "tv" };
        var trailer = Text(node, "trailer") ?? (node?["trailers"] as JsonArray)?.Select(video => Text(video, "youtube")).FirstOrDefault(Filled);
        return new DiscoverItem
        {
            Service = TrackerService.Simkl, Id = id, Kind = type, Title = Text(node, "title_en") is { Length: > 0 } english ? english : title, OtherTitle = Other(Text(node, "title_romaji"), title),
            Year = Number(node, "year") ?? (release is { Length: >= 4 } && int.TryParse(release.Contains('/') ? release[^4..] : release[..4], out var year) ? year : null),
            Poster = Text(node, "poster") is { Length: > 0 } poster ? $"https://wsrv.nl/?url=https://simkl.in/posters/{poster}_m.webp&q=90" : null,
            Backdrop = Text(node, "fanart") is { Length: > 0 } fanart ? $"https://wsrv.nl/?url=https://simkl.in/fanart/{fanart}_medium.webp&q=90" : null,
            Rating = new[] { "imdb", "simkl", "mal" }.Select(name => Score(Decimal(Node(ratings, name), "rating"))).FirstOrDefault(score => score is not null),
            Minutes = Positive(Number(node, "runtime")) ?? Minutes(Text(node, "runtime")), Episodes = type == DiscoverKind.Movie ? null : Positive(Number(node, "total_episodes") ?? Number(node, "ep_count")),
            Overview = Text(node, "overview"), Genres = [.. genres.Select(GenreName)], Trailer = trailer is null ? null : $"https://www.youtube.com/watch?v={trailer}",
            Link = $"https://simkl.com/{folder}/{id}/{Text(ids, "slug")}".TrimEnd('/'), Ids = KnownIds(ids),
        };
    }

    /// <summary>„1h 45m" oder „55m" in Minuten.</summary>
    internal static int? Minutes(string? text) => text is null ? null : Positive(
        (Regex.Match(text, @"(\d+)\s*h") is { Success: true } hours ? int.Parse(hours.Groups[1].Value, CultureInfo.InvariantCulture) * 60 : 0)
        + (Regex.Match(text, @"(\d+)\s*m") is { Success: true } minutes ? int.Parse(minutes.Groups[1].Value, CultureInfo.InvariantCulture) : 0));

    // WeTrakr

    private async Task<DiscoverPage> LoadWeTrakr(string row, int page, TrackerToken? token, CancellationToken cancel)
    {
        switch (row)
        {
            case DiscoverRow.Watchlist:
                var saved = new List<DiscoverItem>();
                foreach (var (type, level) in new[] { ("movies", "movie"), ("shows", "show") })
                    saved.AddRange(Items((await GetWeTrakr($"/sync/tracking/planning/{type}?limit=100&extended={level}_level_1", token, cancel)).Json, WeTrakr));
                return new DiscoverPage(saved, saved.Count);
            case DiscoverRow.Upcoming:
                var days = (await GetWeTrakr($"/calendar/shows?start={DateTime.Today:yyyy-MM-dd}&end={DateTime.Today.AddDays(14):yyyy-MM-dd}&tz=Europe/Berlin&mode=following", token, cancel)).Json?["days"] as JsonObject;
                return new DiscoverPage(OnePerShow([.. (days ?? []).SelectMany(day => day.Value as JsonArray ?? []).Select(node =>
                {
                    // Die Folge kennt die Nummer der Serie nur neben den Angaben zur Serie.
                    if (Node(node, "show")?.DeepClone() is not JsonObject show || IdText(node, "media_id") is not { } id) return null;
                    (show["id"], show["type"]) = (id, "show");
                    return WeTrakr(show) is { } item ? item with { Date = Moment(node, "air_datetime") ?? Moment(node, "air_date"), Episode = EpisodeName(node, "season_number", "number") } : null;
                }).OfType<DiscoverItem>()]));
            case "passend":
                // Eigene Empfehlungen gibt der Dienst nicht heraus. Ähnliches zu dem, was zuletzt auf die Merkliste kam, trifft es aber gut.
                List<DiscoverItem> similar = [];
                foreach (var (type, level) in new[] { ("movies", "movie"), ("shows", "show") })
                    if (Items((await GetWeTrakr($"/sync/tracking/planning/{type}?limit=1", token, cancel)).Json, WeTrakr).FirstOrDefault() is { } newest)
                        similar.AddRange(Items((await GetWeTrakr($"/{type}/{newest.Id}/similar?limit=12&extended={level}_level_1", null, cancel)).Json, WeTrakr));
                return new DiscoverPage(similar);
            default:
                var (list, kind) = row.Split('-') is [var first, var second] ? (first, second == "filme" ? "movie" : "show") : ("", "");
                var path = list switch { "angesagt" => "trending", "beliebt" => "popular", _ => "planning" };
                return Pages(await GetWeTrakr($"/discover/{path}?filter_type={kind}&page={page}&limit={PageSize}&extended={kind}_level_1", null, cancel), page, node => WeTrakr(node) is { } item ? item with
                {
                    Note = list == "vorgemerkt" && Positive(Number(node, "people_planning")) is { } planning ? $"{planning:N0}-mal vorgemerkt"
                        : list == "angesagt" && Positive(Number(node, "people_watched")) is { } watched ? $"{watched:N0} Zuschauer" : null,
                } : null) with { Total = null };
        }
    }

    private Task<Answer> GetWeTrakr(string path, TrackerToken? token, CancellationToken cancel) => Get("https://api.wetrakr.com" + path, token, cancel);

    internal static DiscoverItem? WeTrakr(JsonNode? node)
    {
        var media = Node(node, "movie") ?? Node(node, "show") ?? Node(node, "media") ?? node;
        if (IdText(media, "id") is not { } id || Text(media, "title") is not { } title || media?["adult"] is JsonValue adult && adult.TryGetValue<bool>(out var isAdult) && isAdult) return null;
        var kind = Text(media, "type") == "movie" || Text(media, "type") is null && Text(media, "release_date") is not null ? DiscoverKind.Movie : DiscoverKind.Show;
        var trailer = (media?["videos"] as JsonArray ?? []).Where(video => Text(video, "site") == "YouTube" && Text(video, "type") == "Trailer")
            .OrderByDescending(video => Text(video, "iso_639_1") == "de").Select(video => Text(video, "key")).FirstOrDefault(Filled);
        return new DiscoverItem
        {
            Service = TrackerService.WeTrakr, Id = id, Kind = kind, Title = title, OtherTitle = Other(Text(media, "original_title"), title),
            Year = Moment(media, "release_date")?.Year ?? Moment(media, "first_air_date")?.Year,
            Poster = Text(media, "poster_path") is { Length: > 0 } poster ? "https://image.tmdb.org/t/p/w342" + poster : null,
            Backdrop = Text(media, "backdrop_path") is { Length: > 0 } backdrop ? "https://image.tmdb.org/t/p/w1280" + backdrop : null,
            Rating = Score(Decimal(media, "rating")), Minutes = Positive(Number(media, "runtime")) ?? Positive((media?["episode_run_time"] as JsonArray)?.FirstOrDefault() is JsonValue run && run.TryGetValue<int>(out var length) ? length : null),
            Episodes = Positive(Number(media, "number_of_episodes")), Overview = Text(media, "overview"), Genres = GenreNames(media),
            Trailer = trailer is null ? null : $"https://www.youtube.com/watch?v={trailer}", Link = $"https://wetrakr.com/{(kind == DiscoverKind.Movie ? "movie" : "show")}/{id}", Ids = KnownIds(Node(media, "ids")),
        };
    }

    // AniList

    private const string MediaFields =
        "id idMal title { romaji english } coverImage { extraLarge large } bannerImage averageScore episodes duration seasonYear startDate { year } format genres description(asHtml:false) trailer { id site } siteUrl nextAiringEpisode { airingAt episode }";

    private async Task<Dictionary<string, DiscoverPage>> LoadAniList(IReadOnlyList<DiscoverRow> rows, int page, TrackerToken? token, CancellationToken cancel)
    {
        Dictionary<string, DiscoverPage> result = [];
        if (rows.Any(row => row.Id is DiscoverRow.Watchlist or DiscoverRow.Upcoming) && token is not null)
        {
            var viewer = Number((await GraphQL("{ Viewer { id } }", [], token))?["Viewer"], "id") ?? throw new TrackerException(TrackerFailure.InvalidResponse);
            var lists = (await GraphQL($"query($u:Int){{ MediaListCollection(userId:$u,type:ANIME,status_in:[PLANNING,CURRENT,REPEATING],sort:ADDED_TIME_DESC){{ lists {{ entries {{ status media {{ {MediaFields} }} }} }} }} }}",
                new JsonObject { ["u"] = viewer }, token))?["MediaListCollection"]?["lists"] as JsonArray ?? [];
            var entries = lists.SelectMany(list => list?["entries"] as JsonArray ?? []).ToList();
            var planned = entries.Where(entry => Text(entry, "status") == "PLANNING").Select(entry => AniList(entry?["media"])).OfType<DiscoverItem>().DistinctBy(item => item.Key).ToList();
            result[DiscoverRow.Watchlist] = new DiscoverPage(planned, planned.Count);
            result[DiscoverRow.Upcoming] = new DiscoverPage(OnePerShow([.. entries.Where(entry => Text(entry, "status") != "PLANNING").Select(entry => Next(entry?["media"])).OfType<DiscoverItem>()]));
        }
        if (rows.Any(row => row.Id == "empfohlen") && token is not null)
        {
            var found = (await GraphQL($"{{ Page(perPage:50){{ recommendations(onList:true,sort:RATING_DESC){{ media {{ title {{ romaji english }} }} mediaRecommendation {{ type isAdult mediaListEntry {{ status }} {MediaFields} }} }} }} }}", [], token))
                ?["Page"]?["recommendations"];
            // Was schon auf einer Liste steht, muss niemand mehr empfehlen.
            result["empfohlen"] = new DiscoverPage([.. Items(found, node => node?["mediaRecommendation"]?["mediaListEntry"] is JsonObject ? null : Recommendation(node?["mediaRecommendation"]) is { } item
                ? item with { Note = AniListTitle(node?["media"]) is { } source ? $"Wegen {source}" : null } : null).DistinctBy(item => item.Key)]);
        }
        var open = rows.Where(row => !row.NeedsLogin).ToList();
        if (open.Count == 0) return result;
        var (season, year, next, nextYear) = Seasons(DateTime.Today);
        var parts = open.Select(row => $"{row.Id}: Page(page:$p,perPage:{PageSize}){{ pageInfo {{ hasNextPage }} media(type:ANIME,isAdult:false,{row.Id switch
        {
            "season" => $"season:{season},seasonYear:{year},sort:POPULARITY_DESC", "naechste" => $"season:{next},seasonYear:{nextYear},sort:POPULARITY_DESC",
            "beste" => "sort:SCORE_DESC", "filme" => "format:MOVIE,sort:POPULARITY_DESC", _ => "sort:TRENDING_DESC",
        }}){{ {MediaFields} }} }}");
        var data = await GraphQL($"query($p:Int){{ {string.Join(" ", parts)} }}", new JsonObject { ["p"] = page });
        foreach (var row in open) result[row.Id] = AniListPage(data?[row.Id]);
        return result;

        static DiscoverItem? Next(JsonNode? media) => Node(media, "nextAiringEpisode") is { } airing && Number(airing, "airingAt") is { } seconds && AniList(media) is { } item
            ? item with { Date = DateTimeOffset.FromUnixTimeSeconds(seconds), Episode = $"Folge {Number(airing, "episode")}" } : null;
    }

    /// <summary>Diese und die nächste Season. Der Winter gehört bei AniList zum neuen Jahr.</summary>
    internal static (string Season, int Year, string Next, int NextYear) Seasons(DateTime today)
    {
        string[] names = ["WINTER", "SPRING", "SUMMER", "FALL"];
        // Der Dezember zählt schon zum Winter.
        var index = today.Month == 12 ? 4 : (today.Month - 1) / 3;
        return (names[index % 4], today.Year + index / 4, names[(index + 1) % 4], today.Year + (index + 1) / 4);
    }

    /// <summary>Die Gesamtzahl stimmt bei AniList nicht, das sagt der Dienst selbst.</summary>
    private static DiscoverPage AniListPage(JsonNode? page) =>
        new(Items(page?["media"], AniList), null, page?["pageInfo"]?["hasNextPage"] is JsonValue more && more.TryGetValue<bool>(out var hasMore) && hasMore);

    private static DiscoverItem? Recommendation(JsonNode? media) =>
        Text(media, "type") != "ANIME" || media?["isAdult"] is JsonValue adult && adult.TryGetValue<bool>(out var isAdult) && isAdult ? null : AniList(media);

    private static string? AniListTitle(JsonNode? media) => new[] { Text(Node(media, "title"), "english"), Text(Node(media, "title"), "romaji") }.FirstOrDefault(Filled);

    internal static DiscoverItem? AniList(JsonNode? media)
    {
        if (IdText(media, "id") is not { } id || AniListTitle(media) is not { } title) return null;
        var video = Node(media, "trailer");
        var ids = new Dictionary<string, string> { ["anilist"] = id };
        if (IdText(media, "idMal") is { } mal) ids["mal"] = mal;
        return new DiscoverItem
        {
            Service = TrackerService.AniList, Id = id, Kind = Text(media, "format") == "MOVIE" ? DiscoverKind.Movie : DiscoverKind.Anime, Title = title, OtherTitle = Other(Text(Node(media, "title"), "romaji"), title),
            Year = Number(media, "seasonYear") ?? Number(Node(media, "startDate"), "year"), Poster = Text(Node(media, "coverImage"), "extraLarge") ?? Text(Node(media, "coverImage"), "large"), Backdrop = Text(media, "bannerImage"),
            Rating = Score(Decimal(media, "averageScore") / 10), Minutes = Positive(Number(media, "duration")), Episodes = Text(media, "format") == "MOVIE" ? null : Positive(Number(media, "episodes")),
            Overview = PlainText(Text(media, "description")), Genres = GenreNames(media), Link = Text(media, "siteUrl"), Ids = ids,
            Trailer = Text(video, "id") is { } key ? Text(video, "site") switch { "youtube" => $"https://www.youtube.com/watch?v={key}", "dailymotion" => $"https://www.dailymotion.com/video/{key}", _ => null } : null,
        };
    }

    /// <summary>AniList mischt trotz Bitte um reinen Text einzelne HTML-Zeichen in die Beschreibung.</summary>
    internal static string? PlainText(string? text) => text is null ? null
        : Regex.Replace(System.Net.WebUtility.HtmlDecode(Regex.Replace(Regex.Replace(text, @"\s*<br\s*/?>\s*", "\n"), "<[^>]+>", "")), @"\n{3,}", "\n\n").Trim();

    // Gemeinsames

    private sealed record Answer(JsonNode? Json, int? Total, int? PageCount);

    private async Task<Answer> Get(string address, TrackerToken? token, CancellationToken cancel)
    {
        using var request = Signed(Prepare(new HttpRequestMessage(HttpMethod.Get, address)), token);
        using var response = await _http.SendAsync(request, cancel);
        Check((int)response.StatusCode);
        var json = Read(await response.Content.ReadAsStringAsync(cancel));
        return new Answer(json, Header("X-Pagination-Item-Count"), Header("X-Pagination-Page-Count"));
        int? Header(string name) => response.Headers.TryGetValues(name, out var values) && int.TryParse(values.FirstOrDefault(), out var number) ? number : null;
    }

    private static void Check(int status)
    {
        if (status is >= 200 and < 300 or 409) return;
        throw status switch
        {
            401 => new TrackerException(TrackerFailure.SignedOut), 404 => new TrackerException(TrackerFailure.UnknownTitle), 420 or 426 => new TrackerException(TrackerFailure.ListFull),
            429 => new TrackerException(TrackerFailure.Busy), _ => new TrackerException(TrackerFailure.Http, status),
        };
    }

    /// <summary>Für Zugaben, ohne die es auch geht.</summary>
    private static async Task<Answer?> Quiet(Task<Answer> request)
    {
        try { return await request; }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { return null; }
    }

    private static List<DiscoverItem> Items(JsonNode? list, Func<JsonNode?, DiscoverItem?> read) =>
        (list as JsonArray ?? []).Select(read).OfType<DiscoverItem>().DistinctBy(item => item.Key).ToList();

    private static DiscoverPage Pages(Answer answer, int page, Func<JsonNode?, DiscoverItem?> read) => new(Items(answer.Json, read), answer.Total, answer.PageCount is { } count && page < count);

    /// <summary>Im Kalender steht jede Serie nur mit ihrer nächsten Folge.</summary>
    private static List<DiscoverItem> OnePerShow(List<DiscoverItem> items) => [.. items.Where(item => item.Date is not null).OrderBy(item => item.Date).DistinctBy(item => item.Key)];

    private static string? EpisodeName(JsonNode? node, string season, string number) => Number(node, number) is { } episode ? $"S{Number(node, season) ?? 1} E{episode}" : null;

    private static JsonNode? Node(JsonNode? node, string name) => node is JsonObject ? node[name] as JsonObject : null;
    private static double? Decimal(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<double>(out var number) ? number : null;
    private static DateTimeOffset? Moment(JsonNode? node, string name) =>
        DateTimeOffset.TryParse(Text(node, name), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var date) ? date : null;

    /// <summary>Kennungen kommen je nach Dienst als Zahl oder als Text.</summary>
    private static string? IdText(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.ToString() is { Length: > 0 } text ? text : null;

    private static Dictionary<string, string> KnownIds(JsonNode? ids)
    {
        Dictionary<string, string> result = [];
        foreach (var name in new[] { "imdb", "tmdb", "tvdb", "anilist", "mal" })
            if (IdText(ids, name) is { } id) result[name] = id;
        return result;
    }

    private static bool Filled(string? text) => !string.IsNullOrWhiteSpace(text);
    private static int? Positive(int? number) => number > 0 ? number : null;
    private static double? Score(double? rating) => rating > 0 ? Math.Round(rating.Value, 1) : null;
    private static string? Other(string? other, string title) => Filled(other) && other != title ? other : null;

    private static List<string> GenreNames(JsonNode? media) => [.. (media?["genres"] as JsonArray ?? []).Select(genre => GenreName(genre?.ToString() ?? "")).Where(Filled).Distinct()];

    private static readonly Dictionary<string, string> German = new()
    {
        ["action"] = "Action", ["adventure"] = "Abenteuer", ["animation"] = "Animation", ["children"] = "Kinder", ["comedy"] = "Komödie", ["crime"] = "Krimi", ["documentary"] = "Dokumentation",
        ["family"] = "Familie", ["fantasy"] = "Fantasy", ["history"] = "Historie", ["holiday"] = "Feiertage", ["music"] = "Musik", ["mystery"] = "Mystery", ["romance"] = "Romantik",
        ["science-fiction"] = "Science-Fiction", ["sci-fi"] = "Science-Fiction", ["sci-fi-fantasy"] = "Sci-Fi & Fantasy", ["action-adventure"] = "Action & Abenteuer", ["war-politics"] = "Krieg & Politik",
        ["slice-of-life"] = "Alltag", ["sports"] = "Sport", ["supernatural"] = "Übernatürliches", ["superhero"] = "Superhelden", ["suspense"] = "Spannung", ["psychological"] = "Psychologisch",
        ["war"] = "Krieg", ["biography"] = "Biografie", ["short"] = "Kurzfilm", ["special-interest"] = "Spezialthema", ["news"] = "Nachrichten", ["talk-show"] = "Talkshow", ["game-show"] = "Spielshow",
    };

    /// <summary>Deutscher Name eines Genres, sonst der des Dienstes mit großem Anfangsbuchstaben.</summary>
    internal static string GenreName(string genre)
    {
        var slug = Regex.Replace(genre.ToLowerInvariant(), "[^a-z0-9]+", "-").Trim('-');
        return German.GetValueOrDefault(slug) ?? (genre.Length == 0 ? "" : char.ToUpperInvariant(genre[0]) + genre[1..].Replace('-', ' '));
    }
}

/// <summary>Erkennt Titel eines Dienstes auf dem eigenen Server wieder, erst an den Kennungen, sonst an Name und Jahr.</summary>
/// <typeparam name="T">Titel des Servers.</typeparam>
public sealed class TitleMatcher<T> where T : class
{
    private readonly Dictionary<string, T> _ids = [];
    private readonly Dictionary<string, List<(T Item, int? Year)>> _names = [];

    public void Add(T item, string title, int? year, bool isMovie, IEnumerable<KeyValuePair<string, string?>>? ids)
    {
        foreach (var (name, id) in ids ?? [])
            if (Database(name) is { } database && !string.IsNullOrEmpty(id)) _ids.TryAdd($"{database}-{isMovie}-{id}", item);
        var key = $"{isMovie}-{AnimeMatcher.Normalized(title)}";
        if (_names.TryGetValue(key, out var known)) known.Add((item, year));
        else _names[key] = [(item, year)];
    }

    public T? Find(DiscoverItem item)
    {
        foreach (var (name, id) in item.Ids)
            if (_ids.TryGetValue($"{name}-{item.IsMovie}-{id}", out var found)) return found;
        foreach (var title in new[] { item.Title, item.OtherTitle }.OfType<string>())
        {
            var series = item.IsMovie ? title : SeriesTitle(title);
            if (!_names.TryGetValue($"{item.IsMovie}-{AnimeMatcher.Normalized(series)}", out var named)) continue;
            // Spätere Staffeln sind bei Anime-Diensten eigene Einträge mit eigenem Jahr, auf dem Server gehören sie zur selben Serie.
            var isLaterSeason = series != title;
            foreach (var (candidate, year) in named)
                if (isLaterSeason || year is null || item.Year is null || Math.Abs(year.Value - item.Year.Value) <= 1) return candidate;
        }
        return null;
    }

    private static string? Database(string name) => name.ToLowerInvariant() switch
    {
        "imdb" => "imdb", "tmdb" => "tmdb", "tvdb" => "tvdb", "anilist" => "anilist", "myanimelist" or "mal" => "mal", _ => null,
    };

    /// <summary>Name der Serie ohne Angaben wie „Season 2", „2nd Season", „Part 2" oder „II".</summary>
    public static string SeriesTitle(string title)
    {
        var plain = Regex.Replace(title, @"[\s:,\-–]*\b(the\s+)?(final\s+season|season\s+\d+|\d+(st|nd|rd|th)\s+season|(first|second|third|fourth|fifth)\s+season|part\s+\d+|cour\s+\d+)\b.*$", "", RegexOptions.IgnoreCase);
        plain = Regex.Replace(plain, @"\s+(II|III|IV|V|VI)$", "").Trim();
        return plain.Length == 0 ? title : plain;
    }
}
