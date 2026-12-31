using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Ein Titel aus dem Katalog der Servererweiterung. Er muss noch nicht in Jellyfin stehen.</summary>
public sealed record CatalogItem
{
    public required string Type { get; init; }
    public required int TmdbId { get; init; }
    public int? TvdbId { get; init; }
    public required string Title { get; init; }
    public string? OriginalTitle { get; init; }
    public int? Year { get; init; }
    public string? Date { get; init; }
    public string? Poster { get; init; }
    public string? Backdrop { get; init; }
    public string? Overview { get; init; }
    public double? Rating { get; init; }
    public bool IsAnime { get; init; }
    /// <summary>„checked“: steht geprüft in Jellyfin. „unchecked“: steht dort nur als Vorschlag. null: noch gar nicht.</summary>
    public string? Library { get; init; }
    /// <summary>Kennung in Jellyfin, falls der Titel dort steht.</summary>
    public string? ItemId { get; init; }

    // Nur auf der Seite des Titels
    public int? Age { get; init; }
    /// <summary>Minuten.</summary>
    public int? Runtime { get; init; }
    public string? Trailer { get; init; }
    public List<string> Genres { get; init; } = [];
    public List<CatalogPerson> Cast { get; init; } = [];
    public List<CatalogSeason> Seasons { get; init; } = [];
    public List<CatalogItem> Similar { get; init; } = [];

    [JsonIgnore] public bool IsMovie => Type == "movie";
    [JsonIgnore] public string Key => $"{Type}-{TmdbId}";
}

public sealed record CatalogPerson(string? Name, string? Role, string? Picture);
public sealed record CatalogSeason(int Number, string? Name, int Episodes, string? Poster)
{
    [JsonIgnore] public string Title => Number == 0 ? "Extras" : $"Staffel {Number}";
}

public sealed record CatalogEpisode(int Season, int Episode, string? Title, string? Overview, string? Date, string? Picture, double? Rating)
{
    /// <summary>Noch nicht ausgestrahlt.</summary>
    public bool IsUpcoming(DateTime today) => DateTime.TryParse(Date, System.Globalization.CultureInfo.InvariantCulture, out var date) && date.Date > today.Date;
}

public sealed record CatalogRow(string Id, string Title);
public sealed record CatalogPlace(int Season, int Episode);
public sealed record CatalogPage(List<CatalogItem> Items, bool HasMore, CatalogPlace? Episode = null);

/// <summary>Was abgespielt werden soll. Bei Serien immer genau eine Folge.</summary>
public sealed record CatalogTarget(string Type, int TmdbId, int? TvdbId = null, int? Season = null, int? Episode = null);

/// <param name="Status">queued, searching, checking, ready oder failed.</param>
/// <param name="RetryAfter">So viele Sekunden bis zur nächsten Frage, nach einem Misserfolg bis zur nächsten Suche.</param>
public sealed record CatalogAnswer(string Status, string? RequestId = null, string? ItemId = null, bool IsChecked = false, string? Code = null, int? RetryAfter = null)
{
    /// <summary>Nur, was der Server wirklich meldet.</summary>
    public string Text => Status switch { "searching" => "Suche passende Quelle …", "checking" => "Prüfe verfügbare Dateien …", "ready" => "Bereite Wiedergabe vor …", _ => "Einen Moment …" };
}

/// <param name="code">Fester Name des Fehlers, wie ihn die Erweiterung nennt.</param>
public sealed class CatalogException(string code, int? retryAfter = null) : Exception(Describe(code, retryAfter))
{
    public string Code { get; } = code;
    public int? RetryAfter { get; } = retryAfter;

    public static string Describe(string code, int? retryAfter = null) => code switch
    {
        "login" => "Deine Anmeldung bei Jellyfin gilt nicht mehr. Melde dich bitte neu an.",
        "forbidden" => "Dein Benutzer darf diesen Titel auf dem Server nicht sehen.",
        "unknown" => "Zu diesem Titel ist nichts bekannt.",
        "noSource" => "Zurzeit gibt es keine passende deutsche Quelle." + Later(retryAfter),
        "timeout" => "Die Suche hat zu lange gedauert." + Later(retryAfter),
        "unavailable" => "Die Quelle ist gerade nicht verfügbar. Versuch es später noch einmal.",
        "notAired" => "Das ist noch nicht erschienen.",
        "mapping" => "Der Server konnte diese Folge nicht eindeutig zuordnen.",
        "limit" => "Zugriffslimit erreicht." + Later(retryAfter),
        "setup" => "In Radarr oder Sonarr fehlt noch ein Ordner oder ein Qualitätsprofil.",
        "offline" => "Die Servererweiterung antwortet nicht. Ist sie auf deinem Server installiert und gestartet?",
        "missing" => "Auf diesem Server läuft die Erweiterung „Pluuu Entdecken“ nicht.",
        "upstream" => "Der Katalog auf dem Server antwortet gerade nicht.",
        _ => "Auf dem Server ist etwas schiefgegangen.",
    };

    private static string Later(int? seconds) => seconds switch
    {
        null or <= 0 => " Versuch es später noch einmal.", < 90 => $" Versuch es in {seconds} Sekunden noch einmal.", < 5400 => $" Versuch es in etwa {(seconds + 59) / 60} Minuten noch einmal.",
        _ => $" Versuch es in etwa {(seconds + 3599) / 3600} Stunden noch einmal.",
    };
}

/// <summary>Spricht mit der Servererweiterung „Pluuu Entdecken“, mit derselben Anmeldung wie bei Jellyfin.</summary>
public sealed class CatalogClient
{
    public const int Port = 8790;

    // Das Token darf nur an den eigenen Server. Deshalb keine Weiterleitungen.
    private static readonly HttpClient Shared = new(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, ConnectTimeout = TimeSpan.FromSeconds(8), AutomaticDecompression = DecompressionMethods.All }) { Timeout = TimeSpan.FromSeconds(40) };
    private static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web);
    private readonly HttpClient _http;
    private readonly string _authorization;

    public Uri Address { get; }

    /// <param name="address">Leer: derselbe Rechner wie Jellyfin mit dem üblichen Anschluss.</param>
    /// <exception cref="CatalogException">Die Adresse gehört nicht zum Jellyfin-Server.</exception>
    public CatalogClient(JellyfinClient client, string? address = null, HttpClient? http = null)
    {
        Address = Locate(client.BaseUrl, address) ?? throw new CatalogException("missing");
        (_http, _authorization) = (http ?? Shared, client.AuthorizationHeader);
    }

    /// <summary>Nur derselbe Rechner wie Jellyfin, und nie unverschlüsselt, wenn Jellyfin verschlüsselt ist. Sonst käme das Token zu Fremden.</summary>
    public static Uri? Locate(Uri server, string? address)
    {
        var text = address?.Trim().TrimEnd('/') ?? "";
        if (text.Length == 0) return new UriBuilder(server.Scheme, server.Host, Port).Uri;
        if (!text.Contains("://")) text = $"{server.Scheme}://{text}";
        return Uri.TryCreate(text, UriKind.Absolute, out var url) && url.Scheme is "http" or "https" && url.UserInfo.Length == 0 && string.Equals(url.IdnHost, server.IdnHost, StringComparison.OrdinalIgnoreCase)
            && (url.Scheme == "https" || server.Scheme == "http") ? url : null;
    }

    private sealed record Capabilities(string? Name, int Version);
    private sealed record RowList(List<CatalogRow>? Rows);
    private sealed record EpisodeList(List<CatalogEpisode>? Episodes);
    private sealed record Failure(string? Code);

    public async Task Check(CancellationToken cancel = default)
    {
        if ((await Send<Capabilities>(HttpMethod.Get, "capabilities", null, cancel)).Name != "pluuu-entdecken") throw new CatalogException("missing");
    }

    public async Task<List<CatalogRow>> AllRows(CancellationToken cancel = default) => (await Send<RowList>(HttpMethod.Get, "discover", null, cancel)).Rows ?? [];
    public Task<CatalogPage> Row(string id, int page = 1, CancellationToken cancel = default) => Send<CatalogPage>(HttpMethod.Get, $"discover/{Uri.EscapeDataString(id)}?page={page}", null, cancel);
    public Task<CatalogPage> Search(string term, int page = 1, CancellationToken cancel = default) => Send<CatalogPage>(HttpMethod.Get, $"search?query={Uri.EscapeDataString(term)}&page={page}", null, cancel);
    public Task<CatalogItem> Details(CatalogItem item, CancellationToken cancel = default) => Send<CatalogItem>(HttpMethod.Get, $"{(item.IsMovie ? "movie" : "tv")}/{item.TmdbId}", null, cancel);
    public async Task<List<CatalogEpisode>> Episodes(int tmdbId, int season, CancellationToken cancel = default) => (await Send<EpisodeList>(HttpMethod.Get, $"tv/{tmdbId}/season/{season}", null, cancel)).Episodes ?? [];

    public Task<CatalogAnswer> Resolve(CatalogTarget target, CancellationToken cancel = default) => Send<CatalogAnswer>(HttpMethod.Post, "resolve", target, cancel);
    public Task<CatalogAnswer> Status(string requestId, CancellationToken cancel = default) => Send<CatalogAnswer>(HttpMethod.Get, $"resolve/{Uri.EscapeDataString(requestId)}", null, cancel);
    public Task Cancel(string requestId) => Send<JsonElement>(HttpMethod.Delete, $"resolve/{Uri.EscapeDataString(requestId)}", null, default);

    private async Task<T> Send<T>(HttpMethod method, string path, object? body, CancellationToken cancel)
    {
        using var request = new HttpRequestMessage(method, $"{Address.AbsoluteUri.TrimEnd('/')}/api/v1/{path}");
        request.Headers.TryAddWithoutValidation("Authorization", _authorization);
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        if (body is not null) request.Content = new StringContent(JsonSerializer.Serialize(body, Options), Encoding.UTF8, "application/json");
        try
        {
            using var response = await _http.SendAsync(request, cancel);
            var text = await response.Content.ReadAsStringAsync(cancel);
            if (response.IsSuccessStatusCode) return JsonSerializer.Deserialize<T>(text, Options) ?? throw new CatalogException("missing");
            string? code = null;
            try { code = JsonSerializer.Deserialize<Failure>(text, Options)?.Code; }
            catch (JsonException) { }
            throw new CatalogException(code ?? "missing", (int?)response.Headers.RetryAfter?.Delta?.TotalSeconds);
        }
        catch (JsonException) { throw new CatalogException("missing"); }
        catch (Exception error) when (error is HttpRequestException or IOException || error is OperationCanceledException && !cancel.IsCancellationRequested) { throw new CatalogException("offline"); }
    }
}
