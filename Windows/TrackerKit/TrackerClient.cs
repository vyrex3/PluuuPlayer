using System.Text.RegularExpressions;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PluuuPlayer.Trackers;

/// <summary>Spricht mit Trakt, Simkl, WeTrakr, AniList und MyAnimeList. Hält selbst keine Anmeldung.</summary>
public sealed partial class TrackerClient(TrackerService service, string clientId, string appVersion, HttpClient? http = null)
{
    private static readonly HttpClient Shared = new() { Timeout = TimeSpan.FromSeconds(20) };
    private static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true };

    private readonly HttpClient _http = http ?? Shared;
    private readonly string _clientId = clientId.Trim();
    private readonly string _authAddress = service == TrackerService.Trakt ? "https://auth.trakt.tv" : "https://api.wetrakr.com";

    // Anmelden mit Code (Trakt, Simkl, WeTrakr)

    public async Task<DeviceCode> RequestDeviceCode(CancellationToken cancel = default)
    {
        var (json, status) = await Send(service == TrackerService.Simkl
            ? FormRequest("https://api.simkl.com/oauth2/device", ("client_id", _clientId), ("scope", "media:read media:write"))
            : JsonRequest(_authAddress + "/oauth/device/code", new JsonObject { ["client_id"] = _clientId }), cancel);
        if (status != 200) throw status is 400 or 401 or 403 or 404 ? new TrackerException(TrackerFailure.NotRegistered) : new TrackerException(TrackerFailure.Http, status);
        var response = Read(json);
        var address = Text(response, "verification_uri_complete") ?? Text(response, "verification_url") ?? Text(response, "verification_uri");
        if (!Uri.TryCreate(address, UriKind.Absolute, out var url) || url.Scheme != "https"
            || Text(response, "device_code") is not { } code || Text(response, "user_code") is not { } userCode)
            throw new TrackerException(TrackerFailure.InvalidResponse);
        return new DeviceCode(code, userCode, url, Number(response, "expires_in") ?? 600, Math.Max(Number(response, "interval") ?? 5, 1));
    }

    /// <summary>Fragt nach, bis der Code auf der Webseite bestätigt oder abgelaufen ist.</summary>
    public async Task<TrackerToken> WaitForApproval(DeviceCode code, CancellationToken cancel = default)
    {
        var deadline = DateTimeOffset.UtcNow.AddSeconds(code.ExpiresIn);
        var interval = code.Interval;
        while (DateTimeOffset.UtcNow < deadline)
        {
            await Task.Delay(TimeSpan.FromSeconds(interval), cancel);
            string json;
            int status;
            try
            {
                (json, status) = await Send(service == TrackerService.Simkl
                    ? FormRequest("https://api.simkl.com/oauth2/token",
                        ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"), ("client_id", _clientId), ("device_code", code.Code))
                    : JsonRequest(_authAddress + "/oauth/device/token", new JsonObject
                    {
                        [service == TrackerService.Trakt ? "code" : "device_code"] = code.Code, ["client_id"] = _clientId,
                    }), cancel);
            }
            // Ein kurzer Netzausfall beim Warten ist kein Grund aufzugeben.
            catch (Exception error) when (error is HttpRequestException || error is OperationCanceledException && !cancel.IsCancellationRequested) { continue; }
            if (status == 200) return ReadToken(json);
            switch (Approval(service, status, json))
            {
                case (ApprovalState.SlowDown, _): interval += 5; break;
                case (ApprovalState.Failed, { } failure): throw new TrackerException(failure, status);
            }
        }
        throw new TrackerException(TrackerFailure.Expired);
    }

    internal enum ApprovalState { Pending, SlowDown, Failed }

    internal static (ApprovalState State, TrackerFailure? Failure) Approval(TrackerService service, int status, string json)
    {
        static (ApprovalState, TrackerFailure?) Failed(TrackerFailure failure) => (ApprovalState.Failed, failure);
        string? error = null;
        try { error = Text(JsonNode.Parse(json), "error"); }
        catch (JsonException) { }
        if (service != TrackerService.Simkl)
        {
            return status switch
            {
                // Trakt antwortet beim Warten ohne Text, WeTrakr nennt den Grund.
                400 => service == TrackerService.Trakt || error == "authorization_pending" ? (ApprovalState.Pending, null) : Failed(TrackerFailure.Http),
                429 => (ApprovalState.SlowDown, null),
                418 => Failed(TrackerFailure.Denied),
                404 or 409 or 410 => Failed(TrackerFailure.Expired),
                >= 500 => (ApprovalState.Pending, null),
                _ => Failed(TrackerFailure.Http),
            };
        }
        return error switch
        {
            "authorization_pending" => (ApprovalState.Pending, null),
            "slow_down" => (ApprovalState.SlowDown, null),
            "access_denied" => Failed(TrackerFailure.Denied),
            "expired_token" => Failed(TrackerFailure.Expired),
            "invalid_client" or "unauthorized_client" => Failed(TrackerFailure.NotRegistered),
            _ => status >= 500 ? (ApprovalState.Pending, null) : Failed(TrackerFailure.Http),
        };
    }

    // Anmelden im Browser (AniList, MyAnimeList)

    public static string MakeVerifier() => RandomNumberGenerator.GetString("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", 96);

    // MyAnimeList unterstützt nur das Verfahren "plain".
    public Uri AuthorizationUrl(string verifier, string state) => new(service == TrackerService.AniList
        ? "https://anilist.co/api/v2/oauth/authorize?" + Form(("client_id", _clientId), ("response_type", "token"))
        : "https://myanimelist.net/v1/oauth2/authorize?" + Form(
            ("response_type", "code"), ("client_id", _clientId), ("state", state), ("redirect_uri", service.RedirectUrl()),
            ("code_challenge", verifier), ("code_challenge_method", "plain")));

    public async Task<TrackerToken> TokenFromCallback(string url, string verifier, string state, CancellationToken cancel = default)
    {
        var values = CallbackValues(url);
        if (values.GetValueOrDefault("error") == "access_denied") throw new TrackerException(TrackerFailure.Denied);
        if (service == TrackerService.AniList)
        {
            return values.TryGetValue("access_token", out var token)
                ? new TrackerToken(token, ExpiresAt: double.TryParse(values.GetValueOrDefault("expires_in"), CultureInfo.InvariantCulture, out var seconds)
                    ? DateTimeOffset.UtcNow.AddSeconds(seconds) : null)
                : throw new TrackerException(TrackerFailure.InvalidResponse);
        }
        if (!values.TryGetValue("code", out var code) || values.GetValueOrDefault("state") != state) throw new TrackerException(TrackerFailure.InvalidResponse);
        var (json, status) = await Send(FormRequest("https://myanimelist.net/v1/oauth2/token",
            ("client_id", _clientId), ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", service.RedirectUrl()), ("code_verifier", verifier)), cancel);
        if (status != 200) throw status == 401 ? new TrackerException(TrackerFailure.NotRegistered) : new TrackerException(TrackerFailure.Http, status);
        return ReadToken(json);
    }

    /// <summary>Liest die Antwort aus Abfrage und Fragment. AniList schickt das Token hinter dem "#".</summary>
    internal static Dictionary<string, string> CallbackValues(string url)
    {
        Dictionary<string, string> values = [];
        foreach (var pair in url.Split('?', '#').Skip(1).SelectMany(part => part.Split('&')))
            if (pair.Split('=', 2) is [var name, var value]) values.TryAdd(Uri.UnescapeDataString(name), Uri.UnescapeDataString(value.Replace('+', ' ')));
        return values;
    }

    // Token erneuern

    public async Task<TrackerToken> Refresh(TrackerToken token)
    {
        if (token.RefreshToken is not { } refresh || service == TrackerService.AniList) throw new TrackerException(TrackerFailure.SignedOut);
        var (json, status) = await Send(service switch
        {
            TrackerService.Trakt => JsonRequest("https://auth.trakt.tv/oauth/token", new JsonObject
            {
                ["refresh_token"] = refresh, ["client_id"] = _clientId, ["redirect_uri"] = service.RedirectUrl(), ["grant_type"] = "refresh_token",
            }),
            TrackerService.WeTrakr => JsonRequest(_authAddress + "/oauth/token/refresh", new JsonObject { ["refresh_token"] = refresh }),
            _ => FormRequest(service == TrackerService.Simkl ? "https://api.simkl.com/oauth2/token" : "https://myanimelist.net/v1/oauth2/token",
                ("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", _clientId)),
        });
        if (status != 200) throw status is >= 400 and < 500 ? new TrackerException(TrackerFailure.SignedOut) : new TrackerException(TrackerFailure.Http, status);
        var fresh = ReadToken(json);
        return fresh.RefreshToken is null ? fresh with { RefreshToken = refresh } : fresh;
    }

    private static TrackerToken ReadToken(string json)
    {
        var response = Read(json);
        return new TrackerToken(
            Text(response, "access_token") ?? throw new TrackerException(TrackerFailure.InvalidResponse), Text(response, "refresh_token"),
            Number(response, "expires_in") is { } seconds ? DateTimeOffset.UtcNow.AddSeconds(seconds) : null);
    }

    // Wiedergabe melden (Trakt, Simkl, WeTrakr)

    /// <summary>Einmal pro Aktion des Benutzers aufrufen, nie regelmäßig. Die Dienste rechnen selbst weiter.</summary>
    public async Task Scrobble(TrackingEvent action, TrackedItem item, double progress, TrackerToken token)
    {
        var (_, status) = await Send(ScrobbleRequest(action, item, progress, token));
        // 409: gerade eben schon eingetragen. 422: weniger als ein Prozent gesehen.
        if (status is >= 200 and < 300 or 409 or 422) return;
        throw status switch
        {
            401 => new TrackerException(TrackerFailure.SignedOut), 404 => new TrackerException(TrackerFailure.UnknownTitle),
            _ => new TrackerException(TrackerFailure.Http, status),
        };
    }

    internal HttpRequestMessage ScrobbleRequest(TrackingEvent action, TrackedItem item, double progress, TrackerToken token)
    {
        var body = new JsonObject { ["progress"] = Math.Round(Math.Clamp(progress, 0, 100) * 100, MidpointRounding.AwayFromZero) / 100 };
        var media = new JsonObject { ["title"] = item.Title, ["ids"] = JsonIds(item.Ids) };
        if (item.Year is { } year) media["year"] = year;
        if (item.Episode is { } episode)
        {
            body[service == TrackerService.Simkl && item.IsAnime ? "anime" : "show"] = media;
            var details = new JsonObject { ["season"] = episode.Season, ["number"] = episode.Number };
            if (service == TrackerService.Trakt && JsonIds(episode.Ids) is { Count: > 0 } ids) details["ids"] = ids;
            body["episode"] = details;
        }
        else body["movie"] = media;

        var name = action.ToString().ToLowerInvariant();
        var request = JsonRequest(service switch
        {
            TrackerService.Simkl => $"https://api.simkl.com/scrobble/{name}?" + Form(("client_id", _clientId), ("app-name", "pluuu-player"), ("app-version", appVersion)),
            TrackerService.Trakt => $"https://api.trakt.tv/scrobble/{name}",
            _ => $"https://api.wetrakr.com/scrobble/{name}",
        }, body);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token.AccessToken);
        return request;
    }

    /// <summary>Nur Kennungen, die alle Dienste verstehen. Zahlen müssen auch als Zahlen ankommen.</summary>
    private static JsonObject JsonIds(IReadOnlyDictionary<string, string> ids)
    {
        var result = new JsonObject();
        if (ids.TryGetValue("imdb", out var imdb) && imdb.StartsWith("tt", StringComparison.Ordinal)) result["imdb"] = imdb;
        foreach (var name in new[] { "tmdb", "tvdb" })
            if (ids.TryGetValue(name, out var text) && int.TryParse(text, out var number)) result[name] = number;
        return result;
    }

    // Gesehene Folgen eintragen (AniList, MyAnimeList)

    private const string EntryFields =
        "id idMal format episodes title { romaji english native } synonyms relations { edges { relationType node { id type format } } }";

    /// <summary>Trägt eine gesehene Folge oder einen Film ein.</summary>
    /// <returns>false, wenn sich der Titel nicht sicher zuordnen ließ oder schon weiter eingetragen ist.</returns>
    public async Task<bool> MarkWatched(TrackedItem item, TrackerToken token)
    {
        if (!item.IsAnime || await FindEntry(item) is not var (entry, number)) return false;
        return service == TrackerService.AniList ? await UpdateAniList(entry, number, token) : await UpdateMyAnimeList(entry, number, token);
    }

    /// <summary>Sucht den Eintrag zur richtigen Staffel. Die Suche bei AniList geht ohne Anmeldung.</summary>
    private async Task<(AnimeEntry Entry, int Number)?> FindEntry(TrackedItem item)
    {
        var entry = item.Ids.TryGetValue("anilist", out var text) && int.TryParse(text, out var id) ? await Entry(id) : null;
        entry ??= AnimeMatcher.ExactMatch(item.Title, item.Episode is null, await Search(item.Title));
        if (entry is null) return null;
        if (item.Episode is not { } episode) return (entry, 1);
        // Staffel 0 sind Extras, die gibt es dort nicht als Folge.
        if (episode.Season <= 0) return null;
        if (episode.Season > 1)
        {
            var isFound = false;
            for (var step = 0; step < 12 && !isFound; step++)
            {
                if (entry.SequelId is not { } next || await Entry(next) is not { } sequel) return null;
                entry = sequel;
                isFound = entry.AllNames.Any(name => AnimeMatcher.SeasonNumber(name) == episode.Season);
            }
            if (!isFound) return null;
        }
        // Zweigeteilte Staffeln sind bei AniList zwei Einträge.
        var number = episode.Number;
        while (entry.Episodes is { } count && number > count)
        {
            if (entry.SequelId is not { } next || await Entry(next) is not { } sequel) return null;
            number -= count;
            entry = sequel;
        }
        return (entry, number);
    }

    private async Task<List<AnimeEntry>> Search(string title) =>
        (await GraphQL($"query($t:String){{ Page(perPage:10){{ media(search:$t, type:ANIME){{ {EntryFields} }} }} }}", new JsonObject { ["t"] = title }))
        ?["Page"]?["media"]?.Deserialize<List<AnimeEntry>>(Options) ?? [];

    private async Task<AnimeEntry?> Entry(int id) =>
        (await GraphQL($"query($id:Int){{ Media(id:$id, type:ANIME){{ {EntryFields} }} }}", new JsonObject { ["id"] = id }))?["Media"]?.Deserialize<AnimeEntry>(Options);

    private async Task<bool> UpdateAniList(AnimeEntry entry, int episode, TrackerToken token)
    {
        var known = (await GraphQL("query($id:Int){ Media(id:$id){ mediaListEntry { progress status } } }", new JsonObject { ["id"] = entry.Id }, token))
            ?["Media"]?["mediaListEntry"];
        // Beim zweiten Ansehen nie einen fertigen oder weiteren Stand überschreiben.
        if (Text(known, "status") == "COMPLETED" || episode <= (Number(known, "progress") ?? 0)) return false;
        var saved = await GraphQL(
            "mutation($id:Int,$p:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$id, progress:$p, status:$s){ id } }",
            new JsonObject { ["id"] = entry.Id, ["p"] = episode, ["s"] = episode == entry.Episodes ? "COMPLETED" : "CURRENT" }, token);
        return saved?["SaveMediaListEntry"] is not null;
    }

    /// <summary>Das Token aus dem eingesetzten Text. Manche kopieren die ganze Adresse mit. null: Es ist nicht der ganze Text.</summary>
    public static string? TokenIn(string text)
    {
        var found = Regex.Match(text, @"access_token=([^&\s]+)") is { Success: true } match ? match.Groups[1].Value : text;
        found = Regex.Replace(found, @"\s", "");
        return Regex.IsMatch(found, @"^[A-Za-z0-9_.\-]{8,6000}$") ? found : null;
    }

    /// <summary>Ob der Dienst dieses Token annimmt. Nur für AniList, dort setzt es jemand von Hand ein.</summary>
    public async Task<bool> Accepts(TrackerToken token)
    {
        try { return (await GraphQL("{ Viewer { id } }", [], token))?["Viewer"] is JsonObject; }
        catch (TrackerException) { return false; }
    }

    private async Task<JsonNode?> GraphQL(string query, JsonObject variables, TrackerToken? token = null)
    {
        var request = JsonRequest("https://graphql.anilist.co", new JsonObject { ["query"] = query, ["variables"] = variables });
        if (token is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token.AccessToken);
        var (json, status) = await Send(request);
        return status switch
        {
            200 => Read(json)?["data"],
            404 => null,
            401 => throw new TrackerException(TrackerFailure.SignedOut),
            400 when token is not null => throw new TrackerException(TrackerFailure.SignedOut),
            _ => throw new TrackerException(TrackerFailure.Http, status),
        };
    }

    private async Task<bool> UpdateMyAnimeList(AnimeEntry entry, int episode, TrackerToken token)
    {
        if (entry.IdMal is not { } id) return false;
        var address = $"https://api.myanimelist.net/v2/anime/{id}";
        var bearer = new AuthenticationHeaderValue("Bearer", token.AccessToken);
        var read = new HttpRequestMessage(HttpMethod.Get, address + "?fields=my_list_status");
        read.Headers.Authorization = bearer;
        var (json, status) = await Send(read);
        if (status != 200) throw Failure(status);
        var known = Read(json)?["my_list_status"];
        if (Text(known, "status") == "completed" || episode <= (Number(known, "num_episodes_watched") ?? 0)) return false;

        var write = FormRequest(address + "/my_list_status",
            ("num_watched_episodes", $"{episode}"), ("status", episode == entry.Episodes ? "completed" : "watching"));
        write.Method = HttpMethod.Put;
        write.Headers.Authorization = bearer;
        var (_, written) = await Send(write);
        return written is >= 200 and < 300 ? true : throw Failure(written);

        static TrackerException Failure(int status) => new(status == 401 ? TrackerFailure.SignedOut : TrackerFailure.Http, status);
    }

    // Anfragen

    private HttpRequestMessage JsonRequest(string address, JsonObject body) =>
        Request(address, new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"));

    internal HttpRequestMessage FormRequest(string address, params (string, string)[] fields) =>
        Request(address, new StringContent(Form(fields), Encoding.UTF8, "application/x-www-form-urlencoded"));

    private static string Form(params (string Name, string Value)[] fields) =>
        string.Join("&", fields.Select(field => $"{Uri.EscapeDataString(field.Name)}={Uri.EscapeDataString(field.Value)}"));

    private HttpRequestMessage Request(string address, HttpContent content)
    {
        content.Headers.ContentType!.CharSet = null;
        return Prepare(new HttpRequestMessage(HttpMethod.Post, address) { Content = content });
    }

    private HttpRequestMessage Prepare(HttpRequestMessage request)
    {
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        request.Headers.TryAddWithoutValidation("User-Agent", $"pluuu-player/{appVersion}");
        if (service == TrackerService.Trakt)
        {
            request.Headers.Add("trakt-api-version", "2");
            request.Headers.Add("trakt-api-key", _clientId);
        }
        else if (service == TrackerService.WeTrakr)
        {
            request.Headers.Add("wetrakr-api-version", "1");
            request.Headers.Add("wetrakr-api-key", _clientId);
            request.Headers.Add("wetrakr-api-language", "de-DE");
            request.Headers.Add("wetrakr-api-country", "DE");
        }
        return request;
    }

    private async Task<(string Json, int Status)> Send(HttpRequestMessage request, CancellationToken cancel = default)
    {
        using (request)
        using (var response = await _http.SendAsync(request, cancel))
            return (await response.Content.ReadAsStringAsync(cancel), (int)response.StatusCode);
    }

    private static JsonNode? Read(string json)
    {
        try { return JsonNode.Parse(json); }
        catch (JsonException) { throw new TrackerException(TrackerFailure.InvalidResponse); }
    }

    private static string? Text(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<string>(out var text) ? text : null;
    private static int? Number(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<double>(out var number) ? (int)number : null;
}

internal static class AnimeMatcher
{
    public static string Normalized(string title) => string.Concat(title.Normalize(NormalizationForm.FormKD)
        .Where(letter => char.IsLetterOrDigit(letter)).Select(char.ToLowerInvariant));

    /// <summary>Nur eine genaue Übereinstimmung zählt. Lieber nichts eintragen als den falschen Anime.</summary>
    public static AnimeEntry? ExactMatch(string title, bool isMovie, IEnumerable<AnimeEntry> entries)
    {
        var wanted = Normalized(title);
        return entries.FirstOrDefault(entry => entry.Format == "MOVIE" == isMovie && entry.AllNames.Any(name => Normalized(name) == wanted));
    }

    /// <summary>Staffelnummer aus Titeln wie "… Season 2", "… 2nd Season", "… II" oder "… 3".</summary>
    public static int? SeasonNumber(string title)
    {
        var words = new string([.. title.ToLowerInvariant().Select(letter => char.IsLetterOrDigit(letter) ? letter : ' ')])
            .Split(' ', StringSplitOptions.RemoveEmptyEntries);
        for (var index = 0; index < words.Length; index++)
        {
            if (words[index] != "season") continue;
            if (index + 1 < words.Length && int.TryParse(words[index + 1], out var after)) return after;
            if (index > 0 && int.TryParse(string.Concat(words[index - 1].TakeWhile(char.IsAsciiDigit)), out var before)) return before;
        }
        if (words.Length < 2) return null;
        return words[^1] switch
        {
            "ii" => 2, "iii" => 3, "iv" => 4, "v" => 5,
            var last => int.TryParse(last, out var number) && number is >= 2 and <= 20 ? number : null,
        };
    }
}
