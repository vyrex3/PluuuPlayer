using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

/// <summary>Eine Reihe auf der Seite „Wünsche“.</summary>
/// <param name="More">Lädt weitere Seiten. null: Das ist schon alles.</param>
public sealed record WishRow(string Id, string Title, List<WishItem> Items, Func<int, Task<WishPage>>? More = null);

/// <summary>Verbindet die App mit Seerr, Radarr und Sonarr. Ist Seerr da, laufen Wünsche darüber, sonst gehen Filme gleich an Radarr und Serien an Sonarr.</summary>
public sealed class WishCenter
{
    /// <summary>Liegt verschlüsselt auf dem PC, wie alle Anmeldungen.</summary>
    public sealed record Connection
    {
        public string? Seerr { get; init; }
        public string? SeerrKey { get; init; }
        public string? SeerrCookie { get; init; }
        public string? Account { get; init; }
        public string? Radarr { get; init; }
        public string? RadarrKey { get; init; }
        public int? Profile { get; init; }
        public string? Folder { get; init; }
        public string? Sonarr { get; init; }
        public string? SonarrKey { get; init; }
        public int? SonarrProfile { get; init; }
        public string? SonarrFolder { get; init; }
        /// <summary>null: derselbe Ordner wie für andere Serien.</summary>
        public string? AnimeFolder { get; init; }
    }

    private readonly Func<JellyfinClient?> _client;
    private readonly Dictionary<string, WishItem> _changed = [];
    private SeerrClient? _seerr;
    private RadarrClient? _radarr;
    private SonarrClient? _sonarr;
    private List<WishItem> _movies = [], _shows = [];
    private DateTime _loadedAt;
    private int _run;
    /// <summary>Zählt die Abfragen von Wünschen und Downloads, damit eine späte alte Antwort keine neuere überschreibt.</summary>
    private int _asked, _answered;

    public WishCenter(Func<JellyfinClient?> client)
    {
        _client = client;
        Saved = Vault.Load<Connection>("wuensche") ?? new Connection();
        Open();
    }

    public Connection Saved { get; private set; }
    public bool HasSeerr => _seerr is not null;
    public bool HasRadarr => _radarr is not null;
    public bool HasSonarr => _sonarr is not null;
    public bool IsConnected => HasSeerr || HasRadarr || HasSonarr;
    /// <summary>Seerr kennt Titel nur mit ihrer Nummer bei TMDB.</summary>
    public bool UsesSeerr(WishItem item) => HasSeerr && item.TmdbId > 0;
    /// <summary>Geht auch ohne Seerr, gleich zu Radarr oder Sonarr.</summary>
    public bool GoesDirect(WishItem item) => item.IsMovie ? HasRadarr : HasSonarr;

    public List<WishRow> Rows { get; private set; } = [];
    public List<WishItem> Requests { get; private set; } = [];
    public List<WishItem> Queue { get; private set; } = [];
    public string? Failure { get; private set; }
    public bool IsLoading { get; private set; }
    public event Action? Changed;

    private void Open()
    {
        _seerr = Saved is { Seerr: { } seerr } && (Saved.SeerrKey ?? Saved.SeerrCookie) is not null ? new SeerrClient(new Uri(seerr), Saved.SeerrKey, Saved.SeerrCookie) : null;
        _radarr = Saved is { Radarr: { } radarr, RadarrKey: { } key } ? new RadarrClient(new Uri(radarr), key) : null;
        _sonarr = Saved is { Sonarr: { } sonarr, SonarrKey: { } other } ? new SonarrClient(new Uri(sonarr), other) : null;
    }

    private void Save(Connection connection)
    {
        Saved = connection;
        if (connection == new Connection()) Vault.Delete("wuensche");
        else Vault.Save("wuensche", connection);
    }

    private void Restart(Connection connection)
    {
        _run++;
        Save(connection);
        Open();
        _changed.Clear();
        (Rows, Requests, Queue, _movies, _shows, Failure, IsLoading, _loadedAt) = ([], [], [], [], [], null, false, default);
        Changed?.Invoke();
    }

    // Verbinden

    /// <param name="key">null: Die App meldet sich mit dem Jellyfin-Konto an, das hier schon angemeldet ist.</param>
    public async Task ConnectSeerr(string address, string? key)
    {
        var found = await SeerrClient.Find(address, key);
        if (key is null)
        {
            var client = _client() ?? throw new WishException("Melde dich erst bei Jellyfin an.");
            var (code, secret) = await found.StartQuickConnect();
            try { await client.ApproveQuickConnect(code); }
            catch (JellyfinException) { throw new WishException("Dein Jellyfin erlaubt kein Quick Connect, oder Seerr gehört zu einem anderen Jellyfin. Nimm den API-Schlüssel."); }
            await found.FinishQuickConnect(secret);
        }
        string account;
        try { account = await found.Account(); }
        catch (WishException error) when (error.NeedsLogin) { throw new WishException(key is null ? "Die Anmeldung bei Seerr hat nicht geklappt." : "Der Schlüssel stimmt nicht. Du findest ihn in Seerr unter Einstellungen, Allgemein."); }
        Restart(Saved with { Seerr = found.Address.AbsoluteUri, SeerrKey = key, SeerrCookie = found.Cookie, Account = account });
    }

    public async Task ConnectRadarr(string address, string key)
    {
        var found = await RadarrClient.Find(address, key);
        var (profiles, folders) = await Choices(found, "Radarr");
        Restart(Saved with { Radarr = found.Address.AbsoluteUri, RadarrKey = found.Key, Profile = profiles[0].Id, Folder = folders[0].Path });
    }

    public async Task ConnectSonarr(string address, string key)
    {
        var found = await SonarrClient.Find(address, key);
        var (profiles, folders) = await Choices(found, "Sonarr");
        // Ein eigener Ordner für Anime heißt meistens auch so.
        var anime = folders.FirstOrDefault(folder => folder.Path.Contains("anime", StringComparison.OrdinalIgnoreCase));
        Restart(Saved with { Sonarr = found.Address.AbsoluteUri, SonarrKey = found.Key, SonarrProfile = profiles[0].Id, SonarrFolder = (folders.FirstOrDefault(folder => folder != anime) ?? folders[0]).Path, AnimeFolder = anime?.Path });
    }

    private static async Task<(List<WishChoice>, List<WishFolder>)> Choices(ArrClient found, string name)
    {
        await found.Version();
        var (profiles, folders) = (await found.Profiles(), await found.Folders());
        return profiles.Count > 0 && folders.Count > 0 ? (profiles, folders) : throw new WishException($"In {name} fehlt noch ein Ordner oder ein Qualitätsprofil. Richte es dort erst fertig ein.");
    }

    public void DisconnectSeerr() => Restart(Saved with { Seerr = null, SeerrKey = null, SeerrCookie = null, Account = null });
    public void DisconnectRadarr() => Restart(Saved with { Radarr = null, RadarrKey = null, Profile = null, Folder = null });
    public void DisconnectSonarr() => Restart(Saved with { Sonarr = null, SonarrKey = null, SonarrProfile = null, SonarrFolder = null, AnimeFolder = null });
    /// <summary>Beim Abmelden von Jellyfin. Die Wünsche gehören zu dieser Person.</summary>
    public void Forget() => Restart(new Connection());

    public Task<(List<WishChoice> Profiles, List<WishFolder> Folders)> RadarrChoices() => Choices(_radarr);
    public Task<(List<WishChoice> Profiles, List<WishFolder> Folders)> SonarrChoices() => Choices(_sonarr);
    private static async Task<(List<WishChoice> Profiles, List<WishFolder> Folders)> Choices(ArrClient? service) => service is null ? ([], []) : (await service.Profiles(), await service.Folders());

    public void SetRadarr(int? profile = null, string? folder = null) => Save(Saved with { Profile = profile ?? Saved.Profile, Folder = folder ?? Saved.Folder });
    public void SetSonarr(int? profile = null, string? folder = null, string? anime = null) =>
        Save(Saved with { SonarrProfile = profile ?? Saved.SonarrProfile, SonarrFolder = folder ?? Saved.SonarrFolder, AnimeFolder = anime ?? Saved.AnimeFolder });

    // Laden

    /// <summary>Lädt alle Reihen. Nach fünf Minuten oder auf Wunsch neu.</summary>
    public async Task Load(bool isForced = false)
    {
        if (!IsConnected || IsLoading || !isForced && DateTime.UtcNow - _loadedAt < TimeSpan.FromMinutes(5)) return;
        var run = _run;
        (IsLoading, Failure) = (true, null);
        Changed?.Invoke();
        var states = LoadStates(run);
        List<WishRow> rows = [];
        string? failure = null;
        if (_seerr is { } seerr)
        {
            var wanted = new (string Id, string Title, Func<int, Task<WishPage>> Load)[]
            {
                ("angesagt", "Gerade angesagt", page => seerr.Trending(page)), ("filme", "Beliebte Filme", page => seerr.Movies(page)),
                ("serien", "Beliebte Serien", page => seerr.Shows(page)), ("bald", "Bald im Kino", page => seerr.Upcoming(page)),
            };
            foreach (var (row, load) in wanted.Select(row => (row, row.Load(1))).ToList())
            {
                try { if ((await load).Items is { Count: > 0 } items) rows.Add(new WishRow(row.Id, row.Title, items, row.Load)); }
                catch (WishException error) { failure = error.Message; }
            }
        }
        await states;
        if (run != _run) return;
        (Rows, IsLoading) = (rows, false);
        Failure = rows.Count == 0 ? failure ?? Failure : Failure;
        if (Failure is null)
        {
            _loadedAt = DateTime.UtcNow;
            // Die Listen sind frisch vom Server, eigene Notizen wären jetzt älter.
            _changed.Clear();
        }
        KeepSession();
        Changed?.Invoke();
    }

    /// <summary>Nur was sich dauernd ändert: Wünsche und laufende Downloads.</summary>
    public async Task Refresh()
    {
        var run = _run;
        if (IsLoading || !IsConnected) return;
        await LoadStates(run);
        if (run == _run) Changed?.Invoke();
    }

    private async Task LoadStates(int run)
    {
        var known = Requests.ToDictionary(item => item.Key);
        var order = ++_asked;
        var (movieQueue, showQueue, requests) = (_radarr?.Queue(), _sonarr?.Queue(), _seerr?.Requests(known: known));
        string? failure = null;
        List<WishItem>? movies = null, shows = null, found = null;
        try { if (movieQueue is not null) movies = await movieQueue; }
        catch (WishException error) { failure = error.Message; }
        try { if (showQueue is not null) shows = await showQueue; }
        catch (WishException error) { failure = error.Message; }
        try { if (requests is not null) found = await requests; }
        catch (WishException error) { failure = error.Message; }
        if (run != _run || order < _answered) return;
        _answered = order;
        (_movies, _shows) = (movies ?? _movies, shows ?? _shows);
        Queue = [.. _movies, .. _shows];
        Requests = found ?? Requests;
        // Was die Liste jetzt selbst weiß, braucht keine eigene Notiz mehr.
        foreach (var item in found ?? []) _changed.Remove(item.Key);
        Failure = failure;
    }

    /// <summary>Seerr gibt manchmal eine neue Sitzung aus.</summary>
    private void KeepSession()
    {
        if (_seerr is { Key: null, Cookie: { } cookie } && cookie != Saved.SeerrCookie) Save(Saved with { SeerrCookie = cookie });
    }

    public Task<WishPage> Search(string term, int page) => _seerr is { } seerr ? seerr.Search(term, page) : page == 1 ? SearchDirect(term) : Task.FromResult(new WishPage([], false));

    /// <summary>Filme und Serien abwechselnd. Antwortet nur einer der beiden, reichen seine Treffer.</summary>
    private async Task<WishPage> SearchDirect(string term)
    {
        List<List<WishItem>> found = [];
        WishException? failure = null;
        foreach (var search in new[] { _radarr?.Search(term), _sonarr?.Search(term) }.OfType<Task<List<WishItem>>>().ToList())
        {
            try { found.Add(await search); }
            catch (WishException error) { failure = error; }
        }
        if (failure is not null && found.All(items => items.Count == 0)) throw failure;
        return new WishPage([.. Enumerable.Range(0, found.Select(items => items.Count).DefaultIfEmpty(0).Max()).SelectMany(index => found.Where(items => index < items.Count).Select(items => items[index]))], false);
    }

    public async Task<WishItem> Details(WishItem item)
    {
        var shown = UsesSeerr(item) ? await _seerr!.Details(item) : item.IsMovie ? _radarr is { } radarr ? await radarr.Movie(item.TmdbId) : null : _sonarr is { } sonarr ? await sonarr.Show(item) : null;
        shown ??= item;
        // Radarr und Sonarr wissen weniger als die Liste, aus der man kam. Dort kann der Titel auch auf Deutsch stehen.
        return shown with
        {
            TmdbId = shown.TmdbId > 0 ? shown.TmdbId : item.TmdbId, TvdbId = shown.TvdbId ?? item.TvdbId, Title = UsesSeerr(item) ? shown.Title : item.Title,
            Overview = UsesSeerr(item) ? shown.Overview ?? item.Overview : item.Overview ?? shown.Overview, Poster = shown.Poster ?? item.Poster, Backdrop = shown.Backdrop ?? item.Backdrop, RequestId = shown.RequestId ?? item.RequestId,
        };
    }

    /// <summary>Der Titel mit dem neuesten Stand, egal aus welcher Liste er kam.</summary>
    public WishItem Latest(WishItem item)
    {
        if (Queue.FirstOrDefault(item.Matches) is { } loading) return item with { State = loading.State, Progress = loading.Progress, MinutesLeft = loading.MinutesLeft };
        if (_changed.TryGetValue(item.Key, out var changed)) return item with { State = changed.State, RequestId = changed.RequestId, Progress = null, MinutesLeft = null };
        if (Requests.FirstOrDefault(other => other.Key == item.Key) is { } request) return item with { State = request.State, Progress = request.Progress, MinutesLeft = request.MinutesLeft, RequestId = request.RequestId };
        return item;
    }

    // Wünschen

    public async Task Wish(WishItem item, IReadOnlyList<int>? seasons = null)
    {
        if (UsesSeerr(item)) _changed[item.Key] = item with { State = await _seerr!.Request(item, seasons), RequestId = null };
        else await AddDirectly(item, seasons);
        KeepSession();
        Changed?.Invoke();
        await Refresh();
    }

    /// <summary>Am Wunsch vorbei gleich zu Radarr oder Sonarr.</summary>
    public async Task AddDirectly(WishItem item, IReadOnlyList<int>? seasons = null)
    {
        if (item.IsMovie && _radarr is { } radarr && Saved is { Profile: { } profile, Folder: { } folder }) await radarr.Add(item.TmdbId, profile, folder);
        else if (!item.IsMovie && _sonarr is { } sonarr && Saved is { SonarrProfile: { } quality, SonarrFolder: { } place }) await sonarr.Add(item, seasons, quality, place, Saved.AnimeFolder);
        else throw new WishException(WishTexts.Missing(item));
        _changed[item.Key] = item with { State = WishState.Searching, RequestId = null };
        Changed?.Invoke();
    }

    public async Task Withdraw(WishItem item)
    {
        if (_seerr is not { } seerr || item.RequestId is not { } id) return;
        await seerr.Withdraw(id);
        Requests = Requests.Where(other => other.Key != item.Key).ToList();
        _changed[item.Key] = item with { State = WishState.None, RequestId = null };
        Changed?.Invoke();
        await Refresh();
    }
}

public static class WishTexts
{
    public static string Missing(WishItem item) => item.IsMovie ? "Für Filme brauchst du Seerr oder Radarr" : "Für Serien brauchst du Seerr oder Sonarr";

    /// <summary>Steht ohne Seerr auf der leeren Seite.</summary>
    public static string Hint(bool hasRadarr, bool hasSonarr) =>
        $"Such oben nach {(hasRadarr, hasSonarr) switch { (true, true) => "einem Film oder einer Serie", (_, true) => "einer Serie", _ => "einem Film" }}. Was gerade lädt, siehst du dann hier.";

    public static string Season(WishSeason season) => $"Staffel {season.Number}{(State(new WishItem { TmdbId = 0, Title = "", State = season.State }) ?? (season.Episodes > 0 ? $"{season.Episodes} Folgen" : null)) switch { { } text => $" · {text}", _ => "" }}";

    public static string? State(WishItem item) => item.State switch
    {
        WishState.Pending => "Wartet auf Freigabe", WishState.Declined => "Abgelehnt", WishState.Failed => "Fehlgeschlagen", WishState.Searching => "Wird gesucht",
        WishState.Loading => item.Progress is { } progress ? $"Lädt · {(int)(progress * 100)} %" : "Lädt", WishState.Partly => "Teilweise da", WishState.Available => "Ist da", _ => null,
    };

    public static string? Left(WishItem item) => item.State != WishState.Loading ? null : item.MinutesLeft switch
    {
        null => null, 0 => "gleich fertig", < 60 and var minutes => $"noch etwa {minutes} Min.", < 1440 and var minutes => $"noch etwa {minutes / 60} Std. {minutes % 60} Min.", _ => "noch länger als einen Tag",
    };
}
