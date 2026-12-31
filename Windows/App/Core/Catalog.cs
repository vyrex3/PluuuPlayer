using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Eine Reihe aus dem Katalog mit ihren ersten Titeln.</summary>
public sealed record CatalogShelf(string Id, string Title, List<CatalogItem> Items);

/// <summary>Sucht gerade eine Quelle. Höchstens eine zugleich.</summary>
public sealed class CatalogSearch(CatalogItem item, CatalogTarget target, CancellationTokenSource life)
{
    public CatalogItem Item { get; } = item;
    public CatalogTarget Target { get; } = target;
    public string Text { get; internal set; } = "Einen Moment …";
    public string? Failure { get; internal set; }
    public bool IsOver { get; internal set; }
    public event Action? Changed;

    internal CancellationToken Token => life.Token;
    internal void Say() => Changed?.Invoke();
    public void Cancel() => life.Cancel();
}

/// <summary>„Erweiterte Suche &amp; Entdecken“. Ist der Schalter aus, fragt hier niemand irgendetwas.</summary>
public sealed class CatalogCenter(Func<JellyfinClient?> client, Func<JellyfinClient, string?, CatalogClient>? connect = null)
{
    public sealed record Choice(bool IsOn = false, string? Address = null);
    public sealed record Saved { public Dictionary<string, Choice> Accounts { get; init; } = []; }
    private const string File = "entdecken";

    private readonly Func<JellyfinClient, string?, CatalogClient> _connect = connect ?? ((server, address) => new CatalogClient(server, address));
    /// <summary>Endet mit dem Ausschalten und mit jedem Wechsel des Kontos.</summary>
    private CancellationTokenSource _life = new();
    private CatalogClient? _catalog;
    private DateTime _loadedAt;
    private bool _isLoading;

    public event Action? Changed;
    /// <summary>Eine Suche beginnt. Das Fenster zeigt dazu die Ladeansicht.</summary>
    public event Action<CatalogSearch>? Started;
    /// <summary>Gefunden: Kennung in Jellyfin und ob die Quelle schon geprüft ist.</summary>
    public event Action<CatalogItem, JellyfinItem, bool>? Found;

    public List<CatalogShelf> Shelves { get; private set; } = [];
    public string? Failure { get; private set; }
    /// <summary>null: noch nicht gefragt.</summary>
    public bool? IsReachable { get; private set; }
    public CatalogSearch? Current { get; private set; }
    /// <summary>Welche Folge hinter einer Kennung in Jellyfin steckt, für die nächste Folge.</summary>
    private readonly Dictionary<string, (CatalogItem Item, int Season, int Episode)> _played = [];

    // Schalter. Gilt für diesen Benutzer auf diesem Server.

    private static string? Account(JellyfinClient? client) => client?.Credentials is { } credentials ? $"{client.BaseUrl.AbsoluteUri.TrimEnd('/')}|{credentials.UserId}" : null;
    private static Saved All => Preferences.Load<Saved>(File);
    private Choice Mine => Account(client()) is { } account && All.Accounts.GetValueOrDefault(account) is { } choice ? choice : new Choice();

    public bool IsOn => Mine.IsOn;
    public string? Address => Mine.Address;

    public void Set(bool isOn) => Save(Mine with { IsOn = isOn });
    /// <summary>Leer: die übliche Adresse neben Jellyfin.</summary>
    public void SetAddress(string? address) => Save(Mine with { Address = string.IsNullOrWhiteSpace(address) ? null : address.Trim() });

    private void Save(Choice choice)
    {
        if (Account(client()) is not { } account || choice == Mine) return;
        Preferences.Save(File, new Saved { Accounts = new Dictionary<string, Choice>(All.Accounts) { [account] = choice } });
        Restart();
        if (choice.IsOn) _ = Load();
    }

    /// <summary>Vergisst alles Geladene und beendet, was noch läuft. Ein Film im Player bleibt davon unberührt.</summary>
    public void Restart()
    {
        _life.Cancel();
        _life = new CancellationTokenSource();
        _played.Clear();
        (_catalog, Shelves, Failure, IsReachable, Current, _isLoading, _loadedAt) = (null, [], null, null, null, false, default);
        Changed?.Invoke();
    }

    private CatalogClient Catalog => _catalog ??= _connect(client() ?? throw new CatalogException("login"), Address);

    // Katalog

    /// <summary>Alle Reihen für die Startseite. Nach einer halben Stunde neu.</summary>
    public async Task Load(bool isForced = false)
    {
        if (!IsOn || _isLoading || !isForced && DateTime.UtcNow - _loadedAt < TimeSpan.FromMinutes(30)) return;
        var life = _life.Token;
        _isLoading = true;
        // Die Meldung von vorhin sähe sonst aus wie die neue Antwort.
        if (isForced)
        {
            (IsReachable, Failure) = (null, null);
            Changed?.Invoke();
        }
        var key = client() is { } server ? server.CacheKey("katalog") : "katalog";
        if (Shelves.Count == 0 && await DiskCache.Load<List<CatalogShelf>>(key) is { Count: > 0 } known && !life.IsCancellationRequested && Shelves.Count == 0)
        {
            Shelves = known;
            Changed?.Invoke();
        }
        string? failure = null;
        List<CatalogShelf> found = [];
        try
        {
            var catalog = Catalog;
            await catalog.Check(life);
            IsReachable = true;
            foreach (var part in (await catalog.AllRows(life)).Select(row => (row, items: Quietly(catalog.Row(row.Id, 1, life)))).ToList())
                if (await part.items is { Items.Count: > 0 } page) found.Add(new CatalogShelf(part.row.Id, part.row.Title, page.Items));
        }
        catch (CatalogException error) { failure = error.Message; }
        catch (OperationCanceledException) { }
        // Inzwischen ausgeschaltet oder ein anderes Konto.
        if (life.IsCancellationRequested) return;
        (_isLoading, Failure, IsReachable) = (false, failure, failure is null);
        if (found.Count > 0)
        {
            (Shelves, _loadedAt) = (found, DateTime.UtcNow);
            DiskCache.Save(key, found);
        }
        Changed?.Invoke();
    }

    private static async Task<CatalogPage?> Quietly(Task<CatalogPage> page)
    {
        try { return await page; }
        catch (Exception error) when (error is CatalogException or OperationCanceledException) { return null; }
    }

    public Task<CatalogPage> Row(string id, int page) => Ask(catalog => catalog.Row(id, page, _life.Token));
    public Task<CatalogItem> Details(CatalogItem item) => Ask(catalog => catalog.Details(item, _life.Token));
    public Task<List<CatalogEpisode>> Episodes(int tmdbId, int season) => Ask(catalog => catalog.Episodes(tmdbId, season, _life.Token));
    /// <param name="cancel">Endet, sobald jemand weitertippt.</param>
    public async Task<CatalogPage> Search(string term, int page, CancellationToken cancel = default)
    {
        using var both = CancellationTokenSource.CreateLinkedTokenSource(cancel, _life.Token);
        return await Ask(catalog => catalog.Search(term, page, both.Token));
    }

    private Task<T> Ask<T>(Func<CatalogClient, Task<T>> request) => IsOn ? request(Catalog) : Task.FromCanceled<T>(new CancellationToken(true));

    // Abspielen

    /// <summary>Die Folge nach dieser, falls sie über den Katalog lief und Jellyfin selbst keine weitere kennt.</summary>
    public async Task<Func<Task>?> After(string? itemId)
    {
        if (!IsOn || itemId is null || !_played.TryGetValue(itemId, out var last)) return null;
        try
        {
            foreach (var season in new[] { last.Season, last.Season + 1 })
                if ((await Episodes(last.Item.TmdbId, season)).FirstOrDefault(entry => (season > last.Season || entry.Episode > last.Episode) && !entry.IsUpcoming(DateTime.Today)) is { } next)
                    return () => Play(last.Item, next.Season, next.Episode);
        }
        catch (Exception error) when (error is CatalogException or OperationCanceledException) { }
        return null;
    }

    /// <summary>Sucht eine Quelle und meldet sie mit <see cref="Found"/>. Ein zweiter Klick auf dasselbe tut nichts.</summary>
    public async Task Play(CatalogItem item, int? season = null, int? episode = null)
    {
        if (!IsOn || client() is not { } server) return;
        var target = new CatalogTarget(item.Type, item.TmdbId, item.TvdbId, season, episode);
        if (Current is { IsOver: false } running)
        {
            if (running.Target == target) return;
            running.Cancel();
        }
        using var life = CancellationTokenSource.CreateLinkedTokenSource(_life.Token);
        var search = Current = new CatalogSearch(item, target, life);
        string? request = null;
        CatalogClient? catalog = null;
        Started?.Invoke(search);
        try
        {
            catalog = Catalog;
            var answer = await catalog.Resolve(target, life.Token);
            var misses = 0;
            while (answer.Status is not ("ready" or "failed"))
            {
                request = answer.RequestId ?? throw new CatalogException("error");
                (search.Text, var pause) = (answer.Text, Math.Clamp(answer.RetryAfter ?? 5, 1, 60));
                search.Say();
                await Task.Delay(TimeSpan.FromSeconds(pause), life.Token);
                try { (answer, misses) = (await catalog.Status(request, life.Token), 0); }
                // Ein kurzer Aussetzer im Netz beendet die Suche auf dem Server nicht.
                catch (CatalogException error) when (error.Code is "offline" or "upstream" && ++misses < 5) { }
            }
            request = null;
            if (answer is not { Status: "ready", ItemId: { } id }) throw new CatalogException(answer.Code ?? "error", answer.RetryAfter);
            search.Text = answer.Text;
            search.Say();
            var found = await server.Item(id);
            life.Token.ThrowIfCancellationRequested();
            if (season is { } number && episode is { } count) _played[found.Id] = (item, number, count);
            search.IsOver = true;
            search.Say();
            Found?.Invoke(item, found, answer.IsChecked);
        }
        catch (OperationCanceledException) when (life.IsCancellationRequested)
        {
            search.IsOver = true;
            search.Say();
        }
        catch (Exception error)
        {
            (search.Failure, search.IsOver) = (error is CatalogException ? error.Message : Formats.ErrorText(error), true);
            search.Say();
        }
        if (request is null || catalog is null) return;
        try { await catalog.Cancel(request); }
        catch (CatalogException) { }
    }
}
