using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace PluuuPlayer.Trackers;

/// <summary>Wo ein gewünschter Titel gerade steht.</summary>
public enum WishState { None, Pending, Declined, Failed, Searching, Loading, Partly, Available }

/// <param name="Episodes">0, wenn der Dienst es noch nicht weiß.</param>
public sealed record WishSeason(int Number, int Episodes, WishState State)
{
    /// <summary>Lässt sich noch wünschen.</summary>
    public bool IsOpen => State is WishState.None or WishState.Declined or WishState.Partly;
}

/// <summary>Ein Film oder eine Serie aus Seerr, Radarr oder Sonarr. Erkannt wird er überall an seiner Nummer bei TMDB.</summary>
public sealed record WishItem
{
    /// <summary>0, wenn Sonarr zu einer Serie nur die Nummer bei TheTVDB kennt.</summary>
    public required int TmdbId { get; init; }
    /// <summary>Nur bei Serien. Danach sortiert Sonarr.</summary>
    public int? TvdbId { get; init; }
    public bool IsMovie { get; init; }
    public required string Title { get; init; }
    public string? OtherTitle { get; init; }
    public int? Year { get; init; }
    public string? Poster { get; init; }
    public string? Backdrop { get; init; }
    public string? Overview { get; init; }
    /// <summary>Von 0 bis 10.</summary>
    public double? Rating { get; init; }
    public WishState State { get; init; }
    /// <summary>Wie viel schon geladen ist, von 0 bis 1.</summary>
    public double? Progress { get; init; }
    /// <summary>Restzeit des Downloads in Minuten.</summary>
    public int? MinutesLeft { get; init; }
    public List<WishSeason> Seasons { get; init; } = [];
    /// <summary>Nummer der Anfrage bei Seerr, um sie zurückzunehmen.</summary>
    public int? RequestId { get; init; }
    /// <summary>Wer es sich gewünscht hat.</summary>
    public string? By { get; init; }

    public string Key => IsMovie ? $"film-{TmdbId}" : TmdbId > 0 ? $"serie-{TmdbId}" : $"serie-tvdb-{TvdbId}";
    /// <summary>Lässt sich noch wünschen. Bei Serien fehlen vielleicht nur einzelne Staffeln.</summary>
    public bool IsOpen => State is WishState.None or WishState.Declined || !IsMovie && (State == WishState.Partly || State != WishState.Available && Seasons.Any(season => season.IsOpen));

    /// <summary>Derselbe Titel, auch wenn einer der Dienste nur die Nummer bei TheTVDB kennt.</summary>
    public bool Matches(WishItem other) => Key == other.Key || !IsMovie && !other.IsMovie && TvdbId is > 0 && TvdbId == other.TvdbId;
}

public sealed record WishPage(List<WishItem> Items, bool HasMore);

/// <summary>Meldung, die der Nutzer so lesen kann.</summary>
public sealed class WishException(string message, bool needsLogin = false) : Exception(message)
{
    /// <summary>Die Anmeldung gilt nicht mehr.</summary>
    public bool NeedsLogin { get; } = needsLogin;
}

/// <summary>Findet den Dienst hinter einer eingetippten Adresse und spricht mit ihm.</summary>
public sealed partial class WishServer(Uri address, string? key, string? cookie, HttpClient? http = null)
{
    // Zugangsdaten gehen nur an die geprüfte Adresse. Deshalb folgt der Player keiner Weiterleitung von selbst.
    internal static readonly HttpClient Shared = new(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, ConnectTimeout = TimeSpan.FromSeconds(8) }) { Timeout = TimeSpan.FromSeconds(30) };

    public Uri Address { get; } = address;
    public string? Key { get; } = key;
    public string? Cookie { get; internal set; } = cookie;
    private readonly HttpClient _http = http ?? Shared;

    [GeneratedRegex(@"/(login|setup|settings|requests|issues|users|discover|movies?|tv|series|profile|calendar|activity|wanted|system|add|queue)(/.*)?$", RegexOptions.IgnoreCase)]
    private static partial Regex BrowserPath();

    /// <summary>Macht aus einer Eingabe wie „192.168.1.5“ die Adressen, die der Reihe nach probiert werden.</summary>
    /// <param name="port">Üblicher Anschluss des Dienstes, falls keiner dabeisteht.</param>
    public static List<Uri> Candidates(string input, int port)
    {
        var text = input.Trim().Split('?', '#')[0].TrimEnd('/');
        var start = text.IndexOf("://", StringComparison.Ordinal);
        // Aus dem Browser kopierte Adressen enden oft auf einer Seite des Dienstes.
        var slash = text.IndexOf('/', start < 0 ? 0 : start + 3);
        if (slash > 0) text = text[..slash] + BrowserPath().Replace(text[slash..], "").TrimEnd('/');
        if (text.Length == 0 || text.Contains(' ')) return [];
        string[] addresses;
        if (start >= 0) addresses = [text];
        else
        {
            var (host, path) = text.Split('/', 2) is [var first, var rest] ? (first, "/" + rest) : (text, "");
            addresses = host.Contains(':') ? [$"http://{text}", $"https://{text}"]
                : IPAddress.TryParse(host, out _) || !host.Contains('.') || host.EndsWith(".local", StringComparison.OrdinalIgnoreCase) ? [$"http://{host}:{port}{path}", $"http://{text}", $"https://{text}"]
                : [$"https://{text}", $"http://{host}:{port}{path}", $"http://{text}"];
        }
        return addresses.Select(candidate => Uri.TryCreate(candidate, UriKind.Absolute, out var url) && url.Scheme is "http" or "https" ? url : null).OfType<Uri>().ToList();
    }

    /// <summary>Probiert die Adressen durch, noch ohne Schlüssel. Liefert die Adresse nach allen Weiterleitungen.</summary>
    internal static async Task<Uri> Find(string input, int port, string path, Func<JsonNode?, bool> isRight, string name, HttpClient? http, CancellationToken cancel)
    {
        var candidates = Candidates(input, port);
        if (candidates.Count == 0) throw new WishException("Das ist keine gültige Adresse.");
        var answered = false;
        foreach (var candidate in candidates)
        {
            var url = new Uri(candidate.AbsoluteUri.TrimEnd('/') + path);
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancel);
                timeout.CancelAfter(TimeSpan.FromSeconds(8));
                for (var step = 0; step < 4; step++)
                {
                    using var response = await (http ?? Shared).GetAsync(url, timeout.Token);
                    if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } next)
                    {
                        url = new Uri(url, next);
                        continue;
                    }
                    answered = true;
                    if (!response.IsSuccessStatusCode || !isRight(Parse(await response.Content.ReadAsStringAsync(timeout.Token)))) break;
                    var text = url.GetLeftPart(UriPartial.Path);
                    return new Uri(text.EndsWith(path, StringComparison.OrdinalIgnoreCase) ? text[..^path.Length] : candidate.AbsoluteUri);
                }
            }
            catch (Exception error) when (error is HttpRequestException or IOException or UriFormatException || error is OperationCanceledException && !cancel.IsCancellationRequested) { }
        }
        cancel.ThrowIfCancellationRequested();
        throw new WishException(answered ? $"Unter dieser Adresse antwortet etwas, aber nicht {name}." : $"Unter dieser Adresse antwortet kein {name}. Ist dein Gerät im selben Netz, oder ist {name} von außen erreichbar?");
    }

    private static JsonNode? Parse(string text)
    {
        // Steht ein Feld doppelt da, ist die Antwort kaputt. Sonst käme die Ausnahme erst beim Lesen.
        try { return JsonNode.Parse(text, documentOptions: new JsonDocumentOptions { AllowDuplicateProperties = false }); }
        catch (JsonException) { return null; }
    }

    internal async Task<(JsonNode? Json, int Status)> Send(HttpMethod method, string path, JsonNode? body = null, CancellationToken cancel = default)
    {
        if (Key?.Any(letter => letter is < '!' or > '~') == true) throw new WishException("Im Schlüssel steht ein Zeichen, das dort nicht hingehört. Kopiere ihn noch einmal.");
        using var request = new HttpRequestMessage(method, Address.AbsoluteUri.TrimEnd('/') + path);
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        if (Key is not null) request.Headers.TryAddWithoutValidation("X-Api-Key", Key);
        else if (Cookie is not null) request.Headers.TryAddWithoutValidation("Cookie", Cookie);
        if (body is not null) request.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
        try
        {
            using var response = await _http.SendAsync(request, cancel);
            if (Key is null && response.Headers.TryGetValues("Set-Cookie", out var cookies) && cookies.FirstOrDefault(entry => entry.StartsWith("connect.sid=", StringComparison.Ordinal)) is { } session)
                Cookie = session.Split(';')[0];
            return (Parse(await response.Content.ReadAsStringAsync(cancel)), (int)response.StatusCode);
        }
        catch (Exception error) when (error is HttpRequestException or IOException || error is OperationCanceledException && !cancel.IsCancellationRequested)
        {
            throw new WishException($"{Address.Host} antwortet gerade nicht.");
        }
    }

    // Lesen, ohne über unerwartete Antworten zu stolpern

    internal static string? Text(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<string>(out var text) && text.Length > 0 ? text : null;
    internal static double? Number(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<double>(out var number) ? number : null;
    internal static int? Whole(JsonNode? node, string name) => Number(node, name) is { } number && Math.Abs(number) < int.MaxValue ? (int)number : null;
    internal static bool Flag(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<bool>(out var flag) && flag;
    internal static IEnumerable<JsonNode> List(JsonNode? node, string name) => node is JsonObject && node[name] is JsonArray list ? list.OfType<JsonObject>() : [];
    internal static int? Year(string? date) => date?.Length >= 4 && int.TryParse(date[..4], NumberStyles.None, CultureInfo.InvariantCulture, out var year) && year > 1800 ? year : null;

    /// <summary>„1.02:03:04“ oder „02:03:04“ in Minuten.</summary>
    internal static int? Minutes(string? time) => TimeSpan.TryParse(time, CultureInfo.InvariantCulture, out var span) && span >= TimeSpan.Zero ? (int)Math.Ceiling(span.TotalMinutes) : null;
}

/// <summary>Seerr, auch Jellyseerr und Overseerr: Wünsche für Filme und Serien.</summary>
public sealed class SeerrClient(Uri address, string? key = null, string? cookie = null, HttpClient? http = null)
{
    private readonly WishServer _server = new(address, key, cookie, http);

    public Uri Address => _server.Address;
    public string? Key => _server.Key;
    /// <summary>Sitzung nach der Anmeldung über Jellyfin.</summary>
    public string? Cookie => _server.Cookie;

    public static async Task<SeerrClient> Find(string input, string? key = null, HttpClient? http = null, CancellationToken cancel = default) =>
        new(await WishServer.Find(input, 5055, "/api/v1/settings/public", json => json is JsonObject && json["initialized"] is not null, "Seerr", http, cancel), key, null, http);

    // Anmelden über Jellyfin. Die App bestätigt den Code selbst, denn sie ist dort schon angemeldet.

    public async Task<(string Code, string Secret)> StartQuickConnect(CancellationToken cancel = default)
    {
        var (json, status) = await _server.Send(HttpMethod.Post, "/api/v1/auth/jellyfin/quickconnect/initiate", cancel: cancel);
        return WishServer.Text(json, "code") is { } code && WishServer.Text(json, "secret") is { } secret ? (code, secret)
            : throw new WishException(status == 404 ? "Dieses Seerr ist zu alt für die Anmeldung über Jellyfin. Nimm den API-Schlüssel." : "Dieses Seerr nimmt keine Anmeldung über Jellyfin an. Nimm den API-Schlüssel.");
    }

    public async Task FinishQuickConnect(string secret, CancellationToken cancel = default)
    {
        var (_, status) = await _server.Send(HttpMethod.Post, "/api/v1/auth/jellyfin/quickconnect/authenticate", new JsonObject { ["secret"] = secret }, cancel);
        if (status != 200 || Cookie is null)
            throw new WishException(status == 403 ? "Seerr lässt dein Jellyfin-Konto nicht hinein. Der Verwalter muss dich dort erst eintragen." : "Die Anmeldung bei Seerr hat nicht geklappt.");
    }

    /// <summary>Name des Kontos. Zeigt zugleich, ob die Anmeldung noch gilt.</summary>
    public async Task<string> Account(CancellationToken cancel = default)
    {
        var json = Check(await _server.Send(HttpMethod.Get, "/api/v1/auth/me", cancel: cancel));
        return WishServer.Text(json, "displayName") ?? WishServer.Text(json, "jellyfinUsername") ?? WishServer.Text(json, "username") ?? "Seerr";
    }

    // Listen

    public Task<WishPage> Trending(int page = 1, CancellationToken cancel = default) => Page("/api/v1/discover/trending?", page, null, cancel);
    public Task<WishPage> Movies(int page = 1, CancellationToken cancel = default) => Page("/api/v1/discover/movies?", page, true, cancel);
    public Task<WishPage> Shows(int page = 1, CancellationToken cancel = default) => Page("/api/v1/discover/tv?", page, false, cancel);
    public Task<WishPage> Upcoming(int page = 1, CancellationToken cancel = default) => Page("/api/v1/discover/movies/upcoming?", page, true, cancel);
    public Task<WishPage> Search(string term, int page = 1, CancellationToken cancel = default) => Page($"/api/v1/search?query={Uri.EscapeDataString(term)}&", page, null, cancel);

    private async Task<WishPage> Page(string path, int page, bool? isMovie, CancellationToken cancel)
    {
        var json = Check(await _server.Send(HttpMethod.Get, $"{path}page={page}&language=de", cancel: cancel));
        return new WishPage(WishServer.List(json, "results").Select(entry => Read(entry, isMovie)).OfType<WishItem>().DistinctBy(item => item.Key).ToList(), page < (WishServer.Whole(json, "totalPages") ?? 1));
    }

    /// <summary>Alles zu einem Titel, bei Serien auch die Staffeln.</summary>
    public async Task<WishItem> Details(WishItem item, CancellationToken cancel = default) =>
        Read(Check(await _server.Send(HttpMethod.Get, $"/api/v1/{(item.IsMovie ? "movie" : "tv")}/{item.TmdbId}?language=de", cancel: cancel)), item.IsMovie) ?? item;

    /// <summary>Die letzten Wünsche. Seerr nennt nur Nummern, Titel und Bild kommen einzeln dazu.</summary>
    public async Task<List<WishItem>> Requests(int count = 20, IReadOnlyDictionary<string, WishItem>? known = null, CancellationToken cancel = default)
    {
        var json = Check(await _server.Send(HttpMethod.Get, $"/api/v1/request?take={count}&skip=0&sort=added", cancel: cancel));
        var found = await Task.WhenAll(WishServer.List(json, "results").Select(async entry =>
        {
            var media = entry["media"];
            if (WishServer.Whole(media, "tmdbId") is not { } id) return null;
            var isMovie = (WishServer.Text(entry, "type") ?? WishServer.Text(media, "mediaType")) == "movie";
            var item = new WishItem { TmdbId = id, IsMovie = isMovie, Title = "" };
            if (known?.GetValueOrDefault(item.Key) is { } same) item = same;
            else
            {
                try { item = await Details(item, cancel); }
                catch (WishException error) when (!error.NeedsLogin) { return null; }
            }
            return item with
            {
                State = StateOf(WishServer.Whole(media, "status"), WishServer.Whole(entry, "status"), media), Progress = Loaded(media).Progress, MinutesLeft = Loaded(media).Minutes,
                RequestId = WishServer.Whole(entry, "id"), By = WishServer.Text(entry["requestedBy"], "displayName"),
            };
        }));
        return found.OfType<WishItem>().Where(item => item.Title.Length > 0).DistinctBy(item => item.Key).ToList();
    }

    // Wünschen

    /// <param name="seasons">Nur bei Serien. null: alle, die noch fehlen.</param>
    /// <returns>Der neue Stand.</returns>
    public async Task<WishState> Request(WishItem item, IReadOnlyList<int>? seasons = null, CancellationToken cancel = default)
    {
        var body = new JsonObject { ["mediaType"] = item.IsMovie ? "movie" : "tv", ["mediaId"] = item.TmdbId };
        if (!item.IsMovie) body["seasons"] = seasons is null ? "all" : new JsonArray([.. seasons.Select(number => (JsonNode)number)]);
        var (json, status) = await _server.Send(HttpMethod.Post, "/api/v1/request", body, cancel);
        var reason = WishServer.Text(json, "message") ?? WishServer.Text(json, "error") ?? "";
        if (status == 202) throw new WishException("Davon ist schon alles da oder gewünscht.");
        if (status == 409) throw new WishException("Das ist schon gewünscht.");
        if (status == 403 && reason.Contains("quota", StringComparison.OrdinalIgnoreCase)) throw new WishException("Du hast dein Kontingent bei Seerr für diese Zeit aufgebraucht.");
        if (status == 403 && reason.Contains("csrf", StringComparison.OrdinalIgnoreCase)) throw new WishException("In deinem Seerr ist der CSRF-Schutz eingeschaltet. Damit können andere Apps nichts wünschen.");
        if (status == 403 && reason.Length > 0 && !reason.Contains("endpoint", StringComparison.Ordinal)) throw new WishException("Dein Konto darf sich bei Seerr nichts wünschen. Der Verwalter kann das dort freischalten.");
        var media = (Check((json, status)) as JsonObject)?["media"];
        return StateOf(WishServer.Whole(media, "status"), WishServer.Whole(json, "status"), media);
    }

    public async Task Withdraw(int requestId, CancellationToken cancel = default)
    {
        var (json, status) = await _server.Send(HttpMethod.Delete, $"/api/v1/request/{requestId}", cancel: cancel);
        if (status is not (204 or 200 or 404)) Check((json, status));
    }

    // Lesen

    private static JsonNode? Check((JsonNode? Json, int Status) answer) => answer.Status switch
    {
        >= 200 and < 300 => answer.Json,
        401 or 403 => throw new WishException("Seerr nimmt die Anmeldung nicht mehr an. Verbinde es neu.", needsLogin: true),
        _ => throw new WishException($"Seerr meldet einen Fehler ({answer.Status})."),
    };

    internal static WishItem? Read(JsonNode? json, bool? isMovie)
    {
        var kind = WishServer.Text(json, "mediaType");
        if (WishServer.Whole(json, "id") is not { } id || kind is "person" or "collection" || kind is null && isMovie is null) return null;
        var movie = kind is null ? isMovie == true : kind == "movie";
        var title = WishServer.Text(json, movie ? "title" : "name");
        if (title is null) return null;
        var original = WishServer.Text(json, movie ? "originalTitle" : "originalName");
        var info = json!["mediaInfo"];
        var (progress, minutes) = Loaded(info);
        // Was schon gewünscht ist, steht einmal am Titel und einmal an der Anfrage.
        Dictionary<int, WishState> known = [];
        var requests = WishServer.List(info, "requests").Where(request => WishServer.Whole(request, "status") != 3).ToList();
        foreach (var season in requests.SelectMany(request => WishServer.List(request, "seasons").Select(season => (season, request))))
            if (WishServer.Whole(season.season, "seasonNumber") is { } number) known[number] = StateOf(null, WishServer.Whole(season.request, "status"), null);
        foreach (var season in WishServer.List(info, "seasons"))
            if (WishServer.Whole(season, "seasonNumber") is { } number && StateOf(WishServer.Whole(season, "status"), null, null) is var state and not WishState.None) known[number] = state;
        return new WishItem
        {
            TmdbId = id, IsMovie = movie, Title = title, OtherTitle = original == title ? null : original,
            TvdbId = movie ? null : WishServer.Whole(json["externalIds"], "tvdbId") ?? WishServer.Whole(info, "tvdbId"),
            Year = WishServer.Year(WishServer.Text(json, movie ? "releaseDate" : "firstAirDate")),
            Poster = Picture(json, "posterPath", "w500"), Backdrop = Picture(json, "backdropPath", "w1280"), Overview = WishServer.Text(json, "overview"),
            Rating = WishServer.Number(json, "voteAverage") is > 0 and var rating ? rating : null,
            State = StateOf(WishServer.Whole(info, "status"), null, info), Progress = progress, MinutesLeft = minutes,
            RequestId = requests.Count == 1 ? WishServer.Whole(requests[0], "id") : null,
            Seasons = WishServer.List(json, "seasons").Where(season => WishServer.Whole(season, "seasonNumber") > 0)
                .Select(season => (Number: WishServer.Whole(season, "seasonNumber")!.Value, Count: WishServer.Whole(season, "episodeCount") ?? 0))
                .Select(season => new WishSeason(season.Number, season.Count, known.GetValueOrDefault(season.Number))).ToList(),
        };
    }

    private static string? Picture(JsonNode? json, string name, string size) => WishServer.Text(json, name) is { } path && path.StartsWith('/') ? $"https://image.tmdb.org/t/p/{size}{path}" : null;

    /// <summary>Titel: 2 wartet, 3 in Arbeit, 4 teilweise da, 5 da. Anfrage: 1 wartet, 2 angenommen, 3 abgelehnt, 4 fehlgeschlagen, 5 fertig.</summary>
    internal static WishState StateOf(int? media, int? request, JsonNode? info) => (media, request) switch
    {
        (5, _) => WishState.Available,
        (4, _) => WishState.Partly,
        (_, 3) => WishState.Declined,
        (_, 4) => WishState.Failed,
        (_, 1) => WishState.Pending,
        (3, _) or (_, 2) => Loaded(info).Progress is null ? WishState.Searching : WishState.Loading,
        (2, _) => WishState.Pending,
        _ => WishState.None,
    };

    private static (double? Progress, int? Minutes) Loaded(JsonNode? info)
    {
        var parts = WishServer.List(info, "downloadStatus").Where(part => WishServer.Number(part, "size") > 0).ToList();
        if (parts.Count == 0) return (null, null);
        var (size, left) = (parts.Sum(part => WishServer.Number(part, "size")!.Value), parts.Sum(part => WishServer.Number(part, "sizeLeft") ?? 0));
        return (Math.Clamp(1 - left / size, 0, 1), parts.Max(part => WishServer.Minutes(WishServer.Text(part, "timeLeft"))));
    }
}

public sealed record WishChoice(int Id, string Name);
/// <param name="FreeGigabytes">Freier Platz, falls der Dienst ihn kennt.</param>
public sealed record WishFolder(string Path, double? FreeGigabytes);

/// <summary>Was Radarr und Sonarr gemeinsam haben. Beide haben dieselbe Schnittstelle, nur für Filme und Serien.</summary>
public abstract class ArrClient(Uri address, string key, string name, HttpClient? http)
{
    private protected readonly WishServer Server = new(address, key, null, http);

    public Uri Address => Server.Address;
    public string Key => key;

    private protected static Task<Uri> Locate(string input, int port, string name, HttpClient? http, CancellationToken cancel) =>
        WishServer.Find(input, port, "/ping", json => WishServer.Text(json, "status") is not null, name, http, cancel);

    /// <summary>Prüft den Schlüssel und ob wirklich der richtige Dienst antwortet. Radarr und Sonarr sehen sonst gleich aus.</summary>
    public async Task<string> Version(CancellationToken cancel = default)
    {
        var json = await Get("/api/v3/system/status", cancel);
        if (WishServer.Text(json, "appName") is { } found && found != name) throw new WishException($"Unter dieser Adresse läuft {found}, nicht {name}.");
        return WishServer.Text(json, "version") ?? "";
    }

    public async Task<List<WishChoice>> Profiles(CancellationToken cancel = default) => (await All("/api/v3/qualityprofile", cancel))
        .Select(entry => WishServer.Whole(entry, "id") is { } id ? new WishChoice(id, WishServer.Text(entry, "name") ?? $"{id}") : null).OfType<WishChoice>().ToList();

    public async Task<List<WishFolder>> Folders(CancellationToken cancel = default) => (await All("/api/v3/rootfolder", cancel))
        .Select(entry => WishServer.Text(entry, "path") is { } path ? new WishFolder(path, WishServer.Number(entry, "freeSpace") / 1e9) : null).OfType<WishFolder>().ToList();

    private protected async Task<JsonNode?> Get(string path, CancellationToken cancel)
    {
        var (json, status) = await Server.Send(HttpMethod.Get, path, cancel: cancel);
        return status switch
        {
            >= 200 and < 300 => json,
            401 or 403 => throw new WishException($"Der Schlüssel stimmt nicht. Du findest ihn in {name} unter Settings, General, Security.", needsLogin: true),
            _ => throw new WishException($"{name} meldet einen Fehler ({status})."),
        };
    }

    private protected async Task<IEnumerable<JsonObject>> All(string path, CancellationToken cancel) => (await Get(path, cancel) as JsonArray ?? []).OfType<JsonObject>();

    /// <param name="what">„den Film“ oder „die Serie“.</param>
    private protected async Task Change(HttpMethod method, string path, JsonNode body, string what, CancellationToken cancel)
    {
        var (json, status) = await Server.Send(method, path, body, cancel);
        if (status is >= 200 and < 300) return;
        var reason = json is JsonArray list ? WishServer.Text(list.FirstOrDefault(), "errorMessage") : WishServer.Text(json, "message");
        if (status == 400 && reason?.Contains("already been added", StringComparison.OrdinalIgnoreCase) == true) throw new WishException($"Das steht schon in {name}.");
        throw new WishException(status is 401 or 403 ? $"{name} nimmt den Schlüssel nicht mehr an." : $"{name} wollte {what} nicht{(reason is null ? $" ({status})." : $": {reason}")}", status is 401 or 403);
    }

    private protected static string? Image(JsonNode? json, string kind) => Secure(WishServer.Text(WishServer.List(json, "images").FirstOrDefault(image => WishServer.Text(image, "coverType") == kind), "remoteUrl"));
    private protected static string? Secure(string? address) => address?.StartsWith("https://", StringComparison.Ordinal) == true ? address : null;
    private protected static bool IsStuck(JsonNode entry) => WishServer.Text(entry, "trackedDownloadStatus") == "error" || WishServer.Text(entry, "status") == "failed";
}

/// <summary>Radarr: Filme direkt hinzufügen und sehen, was gerade lädt.</summary>
public sealed class RadarrClient(Uri address, string key, HttpClient? http = null) : ArrClient(address, key, "Radarr", http)
{
    public static async Task<RadarrClient> Find(string input, string key, HttpClient? http = null, CancellationToken cancel = default) => new(await Locate(input, 7878, "Radarr", http, cancel), key.Trim(), http);

    public async Task<List<WishItem>> Search(string term, CancellationToken cancel = default) => (await All($"/api/v3/movie/lookup?term={Uri.EscapeDataString(term)}", cancel)).Select(Read).OfType<WishItem>().ToList();

    /// <summary>Wie Radarr einen Film kennt. null, wenn er dort nicht steht.</summary>
    public async Task<WishItem?> Movie(int tmdbId, CancellationToken cancel = default) => (await All($"/api/v3/movie?tmdbId={tmdbId}", cancel)).Select(Read).FirstOrDefault();

    /// <summary>Fügt den Film hinzu und lässt ihn sofort suchen.</summary>
    public async Task Add(int tmdbId, int profile, string folder, CancellationToken cancel = default)
    {
        if (await Get($"/api/v3/movie/lookup/tmdb?tmdbId={tmdbId}", cancel) is not JsonObject movie) throw new WishException("Radarr kennt diesen Film nicht.");
        if (WishServer.Whole(movie, "id") > 0) throw new WishException("Der Film steht schon in Radarr.");
        (movie["qualityProfileId"], movie["rootFolderPath"], movie["monitored"], movie["minimumAvailability"]) = (profile, folder, true, "released");
        movie["addOptions"] = new JsonObject { ["searchForMovie"] = true, ["monitor"] = "movieOnly" };
        await Change(HttpMethod.Post, "/api/v3/movie", movie, "den Film", cancel);
    }

    /// <summary>Was gerade lädt, mit Fortschritt.</summary>
    public async Task<List<WishItem>> Queue(CancellationToken cancel = default) => WishServer.List(await Get("/api/v3/queue?page=1&pageSize=50&includeMovie=true", cancel), "records").Select(entry =>
    {
        if (Read(entry["movie"]) is not { } movie) return null;
        var size = WishServer.Number(entry, "size") ?? 0;
        return movie with
        {
            State = IsStuck(entry) ? WishState.Failed : WishState.Loading, Progress = size > 0 ? Math.Clamp(1 - (WishServer.Number(entry, "sizeleft") ?? 0) / size, 0, 1) : null, MinutesLeft = WishServer.Minutes(WishServer.Text(entry, "timeleft")),
        };
    }).OfType<WishItem>().DistinctBy(item => item.Key).ToList();

    internal static WishItem? Read(JsonNode? json)
    {
        if (WishServer.Whole(json, "tmdbId") is not { } id || id <= 0 || WishServer.Text(json, "title") is not { } title) return null;
        var original = WishServer.Text(json, "originalTitle");
        return new WishItem
        {
            TmdbId = id, IsMovie = true, Title = title, OtherTitle = original == title ? null : original, Year = WishServer.Whole(json, "year") is > 0 and var year ? year : null,
            Poster = Secure(WishServer.Text(json, "remotePoster")) ?? Image(json, "poster"), Backdrop = Image(json, "fanart"), Overview = WishServer.Text(json, "overview"),
            Rating = WishServer.Number(json!["ratings"]?["tmdb"], "value") is > 0 and var rating ? rating : null,
            State = WishServer.Whole(json, "id") is not > 0 ? WishState.None : WishServer.Flag(json, "hasFile") ? WishState.Available : WishState.Searching,
        };
    }
}

/// <summary>Sonarr: Serien direkt hinzufügen, auch nur einzelne Staffeln, und sehen, was gerade lädt.</summary>
public sealed class SonarrClient(Uri address, string key, HttpClient? http = null) : ArrClient(address, key, "Sonarr", http)
{
    public static async Task<SonarrClient> Find(string input, string key, HttpClient? http = null, CancellationToken cancel = default) => new(await Locate(input, 8989, "Sonarr", http, cancel), key.Trim(), http);

    public async Task<List<WishItem>> Search(string term, CancellationToken cancel = default) =>
        (await Task.WhenAll((await All($"/api/v3/series/lookup?term={Uri.EscapeDataString(term)}", cancel)).Select(show => Whole(show, cancel)))).Select(Read).OfType<WishItem>().DistinctBy(item => item.Key).ToList();

    /// <summary>Alles zu einer Serie, auch die Staffeln. null, wenn Sonarr sie nicht findet.</summary>
    public async Task<WishItem?> Show(WishItem item, CancellationToken cancel = default) => Read(await Lookup(item, cancel));

    private async Task<JsonObject?> Lookup(WishItem item, CancellationToken cancel)
    {
        if (item.TvdbId is > 0 and var tvdb) return (await All($"/api/v3/series?tvdbId={tvdb}", cancel)).FirstOrDefault() ?? (await All($"/api/v3/series/lookup?term=tvdb:{tvdb}", cancel)).FirstOrDefault();
        var found = item.TmdbId > 0 ? (await All($"/api/v3/series/lookup?term=tmdb:{item.TmdbId}", cancel)).ToList() : [];
        // Findet Sonarr die Nummer nicht, hilft der Name. Dann muss aber die Nummer oder das Jahr stimmen.
        var show = found.FirstOrDefault(show => WishServer.Whole(show, "tmdbId") == item.TmdbId) ?? (found.Count == 1 ? found[0] : null);
        foreach (var name in new[] { item.OtherTitle, item.Title }.OfType<string>().Where(name => name.Length > 0))
        {
            if (show is not null) break;
            found = (await All($"/api/v3/series/lookup?term={Uri.EscapeDataString(name)}", cancel)).ToList();
            show = found.FirstOrDefault(show => item.TmdbId > 0 && WishServer.Whole(show, "tmdbId") == item.TmdbId)
                ?? found.FirstOrDefault(show => WishServer.Whole(show, "tmdbId") is null or 0 && string.Equals(WishServer.Text(show, "title"), name, StringComparison.OrdinalIgnoreCase) && item.Year is { } year && WishServer.Whole(show, "year") == year);
        }
        return show is null ? null : await Whole(show, cancel);
    }

    /// <summary>In der Suche fehlt bei Serien, die schon in Sonarr stehen, was davon da ist.</summary>
    private async Task<JsonObject> Whole(JsonObject show, CancellationToken cancel) => WishServer.Whole(show, "id") is > 0 and var id ? await Get($"/api/v3/series/{id}", cancel) as JsonObject ?? show : show;

    /// <summary>Fügt die Serie hinzu, oder die Staffeln zu einer, die schon in Sonarr steht. Danach sucht Sonarr sofort.</summary>
    /// <param name="seasons">null: alle, die noch fehlen.</param>
    /// <param name="animeFolder">Eigener Ordner für Anime. null: derselbe wie für alle.</param>
    public async Task Add(WishItem item, IReadOnlyList<int>? seasons, int profile, string folder, string? animeFolder = null, CancellationToken cancel = default)
    {
        if (await Lookup(item, cancel) is not { } show || Read(show) is not { } known) throw new WishException("Sonarr kennt diese Serie nicht.");
        var wanted = known.Seasons.Where(season => seasons?.Contains(season.Number) ?? season.IsOpen).Select(season => season.Number).ToHashSet();
        if (seasons is not null && wanted.Count == 0) throw new WishException("Sonarr zählt die Staffeln dieser Serie anders. Wünsch dir alle.");
        var id = WishServer.Whole(show, "id") ?? 0;
        if (id > 0 && wanted.Count == 0) throw new WishException("Davon ist schon alles da oder gewünscht.");
        // Was in Sonarr schon überwacht wird, bleibt so.
        foreach (var season in WishServer.List(show, "seasons").OfType<JsonObject>())
            season["monitored"] = WishServer.Whole(season, "seasonNumber") is { } number && wanted.Contains(number) || id > 0 && WishServer.Flag(season, "monitored");
        show["monitored"] = true;
        if (id > 0)
        {
            await Change(HttpMethod.Put, $"/api/v3/series/{id}", show, "die Serie", cancel);
            // Einzelne Folgen können abgeschaltet sein, etwa weil sie schon einmal da waren und gelöscht wurden.
            var episodes = (await All($"/api/v3/episode?seriesId={id}", cancel)).Where(episode => WishServer.Whole(episode, "seasonNumber") is { } number && wanted.Contains(number)
                && !WishServer.Flag(episode, "hasFile") && !WishServer.Flag(episode, "monitored")).Select(episode => WishServer.Whole(episode, "id")).OfType<int>().ToList();
            if (episodes.Count > 0) await Change(HttpMethod.Put, "/api/v3/episode/monitor", new JsonObject { ["episodeIds"] = new JsonArray([.. episodes.Select(number => (JsonNode)number)]), ["monitored"] = true }, "die Folgen", cancel);
            await Change(HttpMethod.Post, "/api/v3/command", new JsonObject { ["name"] = "MissingEpisodeSearch", ["seriesId"] = id }, "die Suche", cancel);
            return;
        }
        // Bei Anime zählt Sonarr die Folgen durch, sonst findet es viele nicht.
        var isAnime = (show["genres"] as JsonArray ?? []).Any(genre => string.Equals(genre?.ToString(), "Anime", StringComparison.OrdinalIgnoreCase));
        if (isAnime) show["seriesType"] = "anime";
        (show["qualityProfileId"], show["rootFolderPath"], show["seasonFolder"], show["monitorNewItems"]) = (profile, isAnime ? animeFolder ?? folder : folder, true, seasons is null ? "all" : "none");
        show["addOptions"] = new JsonObject { ["searchForMissingEpisodes"] = true };
        await Change(HttpMethod.Post, "/api/v3/series", show, "die Serie", cancel);
    }

    /// <summary>Was gerade lädt, je Serie zusammengezählt.</summary>
    public async Task<List<WishItem>> Queue(CancellationToken cancel = default) => WishServer.List(await Get("/api/v3/queue?page=1&pageSize=200&includeSeries=true", cancel), "records")
        .Select(entry => (Show: Read(entry["series"]), Entry: entry)).Where(part => part.Show is not null).GroupBy(part => part.Show!.Key).Select(group =>
        {
            // Eine ganze Staffel steht einmal je Folge da, jedes Mal mit der vollen Größe.
            var parts = group.Select(part => part.Entry).DistinctBy(entry => WishServer.Text(entry, "downloadId") ?? $"{WishServer.Whole(entry, "id")}").ToList();
            var running = parts.Where(entry => !IsStuck(entry)).ToList();
            var size = running.Sum(entry => WishServer.Number(entry, "size") ?? 0);
            return group.First().Show! with
            {
                State = running.Count == 0 ? WishState.Failed : WishState.Loading, Progress = size > 0 ? Math.Clamp(1 - running.Sum(entry => WishServer.Number(entry, "sizeleft") ?? 0) / size, 0, 1) : null,
                MinutesLeft = running.Max(entry => WishServer.Minutes(WishServer.Text(entry, "timeleft"))),
            };
        }).ToList();

    internal static WishItem? Read(JsonNode? json)
    {
        if (WishServer.Whole(json, "tvdbId") is not { } id || id <= 0 || WishServer.Text(json, "title") is not { } title) return null;
        var isKnown = WishServer.Whole(json, "id") > 0;
        var seasons = WishServer.List(json, "seasons").Where(season => WishServer.Whole(season, "seasonNumber") > 0).Select(season =>
        {
            var (files, total) = (WishServer.Whole(season["statistics"], "episodeFileCount") ?? 0, WishServer.Whole(season["statistics"], "totalEpisodeCount") ?? 0);
            return new WishSeason(WishServer.Whole(season, "seasonNumber")!.Value, total, !isKnown ? WishState.None : files > 0 ? files >= total ? WishState.Available : WishState.Partly
                : WishServer.Flag(season, "monitored") && WishServer.Flag(json, "monitored") ? WishState.Searching : WishState.None);
        }).OrderBy(season => season.Number).ToList();
        // Angekündigte Staffeln ohne Folgen zählen nicht mit.
        var states = seasons.Where(season => season.Episodes > 0).Select(season => season.State).ToHashSet();
        return new WishItem
        {
            TmdbId = WishServer.Whole(json, "tmdbId") ?? 0, TvdbId = id, Title = title, Year = WishServer.Whole(json, "year") is > 0 and var year ? year : null,
            Poster = Secure(WishServer.Text(json, "remotePoster")) ?? Image(json, "poster"), Backdrop = Image(json, "fanart"), Overview = WishServer.Text(json, "overview"),
            Rating = WishServer.Number(json!["ratings"], "value") is > 0 and var rating ? rating : null, Seasons = seasons,
            State = states is { Count: 1 } && states.Contains(WishState.Available) ? WishState.Available : states.Contains(WishState.Available) || states.Contains(WishState.Partly) ? WishState.Partly
                : seasons.Any(season => season.State == WishState.Searching) ? WishState.Searching : WishState.None,
        };
    }
}
