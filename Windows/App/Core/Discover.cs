using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

public enum DiscoverFilter { All, Movies, Shows }

/// <summary>Bereich „Erkunden": die Kataloge der Tracker und was davon auf dem eigenen Server liegt.</summary>
public sealed class DiscoverCenter
{
    public sealed record Choice { public TrackerService Service { get; init; } = TrackerService.Trakt; public DiscoverFilter Filter { get; init; } public bool OnlyServer { get; init; } }

    private readonly TrackerCenter _trackers;
    private readonly TitleIndex _titles;
    private readonly Dictionary<TrackerService, DiscoverModel> _models = [];
    private TitleMatcher<JellyfinItem> _library = new();
    private List<JellyfinItem>? _indexed;

    public DiscoverCenter(TrackerCenter trackers, TitleIndex titles)
    {
        (_trackers, _titles) = (trackers, titles);
        Library = new TrackerLibrary(TrackerService.Trakt, trackers);
        trackers.Changed += () =>
        {
            foreach (var model in _models.Values) model.ConnectionChanged();
            if (!trackers.IsConnected(TrackerService.Trakt)) Library.Forget();
        };
    }

    public TrackerLibrary Library { get; }

    public static IReadOnlyList<TrackerService> Services { get; } = [.. TrackerClient.DiscoverServices.Where(TrackerCenter.IsAvailable)];

    /// <summary>Zuletzt gewählter Dienst und Filter.</summary>
    public Choice Chosen
    {
        get;
        set
        {
            field = value;
            Preferences.Save("erkunden", value);
        }
    } = Preferences.Load<Choice>("erkunden");

    public DiscoverModel Model(TrackerService service) => _models.TryGetValue(service, out var model) ? model : _models[service] = new DiscoverModel(service, _trackers);

    /// <summary>Titel auf dem Server, soweit die App ihn schon kennt. Fragt nicht nach.</summary>
    public JellyfinItem? OnServer(DiscoverItem item)
    {
        if (!ReferenceEquals(_indexed, _titles.Items))
        {
            _indexed = _titles.Items;
            _library = Index(_indexed);
        }
        return _library.Find(item);
    }

    /// <summary>Sucht den Titel auf dem Server. Manche Plugins finden dabei auch, was in keiner Mediathek steht.</summary>
    public async Task<JellyfinItem?> FindOnServer(DiscoverItem item, JellyfinClient client)
    {
        if (OnServer(item) is { } known) return known;
        var names = new[] { item.Title, item.OtherTitle }.OfType<string>().Select(title => item.IsMovie ? title : TitleMatcher<JellyfinItem>.SeriesTitle(title)).Distinct();
        foreach (var name in names)
        {
            try { if (Index(await client.Lookup(name, item.IsMovie)).Find(item) is { } found) return found; }
            catch (JellyfinException) { return null; }
        }
        return null;
    }

    private static TitleMatcher<JellyfinItem> Index(IEnumerable<JellyfinItem> titles)
    {
        var index = new TitleMatcher<JellyfinItem>();
        foreach (var title in titles) index.Add(title, title.Title, title.ProductionYear, title.Kind == ItemKind.Movie, title.ProviderIds);
        return index;
    }
}

public static class DiscoverItems
{
    /// <summary>Ein Titel vom eigenen Server, so wie ihn ein Dienst zum Bewerten oder Merken braucht. null, wenn die Kennungen dafür fehlen.</summary>
    public static DiscoverItem? AsDiscoverItem(this JellyfinItem item, TrackerService service)
    {
        var ids = (item.ProviderIds ?? []).Where(id => !string.IsNullOrEmpty(id.Value)).GroupBy(id => id.Key.ToLowerInvariant()).ToDictionary(group => group.Key, group => group.First().Value!);
        var number = "";
        if (service == TrackerService.AniList)
        {
            if (!ids.TryGetValue("anilist", out number!) || !int.TryParse(number, out _)) return null;
        }
        else if (!ids.Keys.Any(name => name is "imdb" or "tmdb" or "tvdb")) return null;
        return new DiscoverItem
        {
            Service = service, Id = number, Kind = item.Kind == ItemKind.Movie ? DiscoverKind.Movie : item.IsAnime && service != TrackerService.Trakt ? DiscoverKind.Anime : DiscoverKind.Show,
            Title = item.Title, OtherTitle = item.OriginalTitle, Year = item.ProductionYear, Ids = ids,
        };
    }
}

/// <summary>Die eigene Bibliothek bei Trakt: Merkliste, Sammlung, Gesehenes, Bewertungen und selbst angelegte Listen.</summary>
public sealed class TrackerLibrary(TrackerService service, TrackerCenter trackers)
{
    private DateTime _loadedAt;

    public List<(DiscoverRow Row, DiscoverPage Page)> Rows { get; private set; } = [];
    public bool IsLoading { get; private set; }
    public string? Failure { get; private set; }
    public event Action? Changed;

    public async Task Load(bool isForced = false)
    {
        if (IsLoading || !isForced && DateTime.UtcNow - _loadedAt < TimeSpan.FromMinutes(10)) return;
        (IsLoading, Failure) = (true, null);
        Changed?.Invoke();
        try
        {
            if (await trackers.Token(service) is { } token)
            {
                var client = trackers.Client(service);
                List<(DiscoverRow, DiscoverPage)> found = [];
                // Nacheinander, denn Trakt begrenzt, wie oft man fragen darf. Jede Reihe steht da, sobald sie kommt.
                foreach (var row in TrackerClient.Library(service).Concat(await client.OwnLists(token)))
                {
                    var page = await Task.Run(() => client.Load(row, 1, token));
                    if (page.Items.Count == 0) continue;
                    found.Add((row, page));
                    if (Rows.Count >= found.Count) continue;
                    Rows = [.. found];
                    Changed?.Invoke();
                }
                (Rows, _loadedAt) = (found, DateTime.UtcNow);
            }
        }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException)
        {
            Failure = Formats.TrackerError(error);
            if (error is TrackerException { Failure: TrackerFailure.SignedOut }) trackers.Expire(service);
        }
        IsLoading = false;
        Changed?.Invoke();
    }

    public void Forget() => (Rows, _loadedAt) = ([], default);
}

/// <summary>Reihen eines Dienstes. Bleibt im Speicher, damit der Wechsel zwischen den Diensten sofort geht.</summary>
public sealed class DiscoverModel
{
    public sealed record Saved { public Dictionary<string, DiscoverPage> Pages { get; init; } = []; public bool IsConnected { get; init; } }

    private static readonly TimeSpan Fresh = TimeSpan.FromMinutes(15);

    private readonly TrackerCenter _trackers;
    private readonly Dictionary<string, DiscoverPage> _pages = [];
    private DateTime _loadedAt;
    private bool _wasConnected;
    private int _run;

    public DiscoverModel(TrackerService service, TrackerCenter trackers) => (Service, _trackers, Rows, _wasConnected) = (service, trackers, TrackerClient.Rows(service), trackers.IsConnected(service));

    public TrackerService Service { get; }
    public IReadOnlyList<DiscoverRow> Rows { get; }
    public bool IsConnected => _trackers.IsConnected(Service);
    public bool IsLoading { get; private set; }
    /// <summary>Warum gar nichts zu sehen ist. Fehlt nur eine Reihe, bleibt sie einfach weg.</summary>
    public string? Failure { get; private set; }
    public event Action? Changed;

    private string CacheKey => $"erkunden-{Service}";

    public DiscoverPage? Page(DiscoverRow row) => row.NeedsLogin && !IsConnected ? null : _pages.GetValueOrDefault(row.Id);
    public bool IsOnWatchlist(DiscoverItem item) => _pages.GetValueOrDefault(DiscoverRow.Watchlist)?.Items.Any(other => other.Key == item.Key) == true;

    /// <summary>Nach dem An- oder Abmelden gelten die eigenen Listen nicht mehr.</summary>
    public void ConnectionChanged()
    {
        if (_wasConnected == IsConnected) return;
        _wasConnected = IsConnected;
        _loadedAt = default;
        // Was noch unterwegs ist, gehört zum alten Stand.
        _run++;
        IsLoading = false;
        foreach (var row in Rows.Where(row => row.NeedsLogin)) _pages.Remove(row.Id);
        if (!IsConnected) Save();
        // Ist die Seite gerade zu sehen, kommen die eigenen Listen gleich dazu.
        if (Changed is not null) _ = Open();
    }

    public async Task Open(bool isForced = false)
    {
        if (IsLoading || !isForced && DateTime.UtcNow - _loadedAt < Fresh) return;
        var run = ++_run;
        (IsLoading, Failure) = (true, null);
        // Die Listen vom letzten Mal stehen sofort da. Im Hintergrund kommen die neuen.
        if (_pages.Count == 0 && await DiskCache.Load<Saved>(CacheKey) is { } saved)
            foreach (var (id, page) in saved.Pages)
                if (Rows.FirstOrDefault(row => row.Id == id) is { } row && (!row.NeedsLogin || saved.IsConnected && IsConnected)) _pages.TryAdd(id, page);
        Changed?.Invoke();
        string? failure = null;
        var isAny = false;
        try
        {
            await _trackers.Client(Service).LoadAll(Rows, await _trackers.Token(Service), (row, page, error) =>
            {
                if (run != _run) return;
                if (page is null)
                {
                    if (error is TrackerException { Failure: TrackerFailure.SignedOut }) _trackers.Expire(Service);
                    failure ??= Formats.TrackerError(error);
                    return;
                }
                isAny = true;
                _pages[row.Id] = page;
                Changed?.Invoke();
            });
        }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { failure = Formats.TrackerError(error); }
        if (run != _run) return;
        IsLoading = false;
        if (_pages.Values.All(page => page.Items.Count == 0)) Failure = failure;
        if (isAny)
        {
            _loadedAt = DateTime.UtcNow;
            Save();
        }
        Changed?.Invoke();
    }

    private void Save() => DiskCache.Save(CacheKey, new Saved { Pages = new(_pages), IsConnected = IsConnected });

    /// <summary>Weitere Seiten einer Reihe für „Alle anzeigen".</summary>
    public async Task<DiscoverPage> Load(DiscoverRow row, int page)
    {
        var token = row.NeedsLogin ? await _trackers.Token(Service) : null;
        return await Task.Run(() => _trackers.Client(Service).Load(row, page, token));
    }

    public async Task<DiscoverPage> Search(string term, int page)
    {
        var token = TrackerClient.SearchNeedsLogin(Service) ? await _trackers.Token(Service) : null;
        return await Task.Run(() => _trackers.Client(Service).SearchTitles(term, page, token));
    }

    public Task<DiscoverDetails> Details(DiscoverItem item) => Task.Run(() => _trackers.Client(Service).Details(item));

    public async Task SetWatchlist(DiscoverItem item, bool isOn)
    {
        if (await _trackers.Token(Service) is not { } token) return;
        await _trackers.Client(Service).SetWatchlist(item, isOn, token);
        var known = _pages.GetValueOrDefault(DiscoverRow.Watchlist)?.Items ?? [];
        var items = known.Where(other => other.Key != item.Key).ToList();
        if (isOn) items.Insert(0, item with { Note = null, Date = null, Episode = null });
        _pages[DiscoverRow.Watchlist] = new DiscoverPage(items, items.Count);
        Save();
        Changed?.Invoke();
    }

    /// <summary>In die eigene Sammlung aufnehmen. Das kennt nur Trakt.</summary>
    public async Task Collect(DiscoverItem item)
    {
        if (await _trackers.Token(Service) is not { } token) return;
        await _trackers.Client(Service).SetCollection(item, true, token);
    }

    public async Task Rate(DiscoverItem item, int stars)
    {
        if (await _trackers.Token(Service) is { } token) await _trackers.Client(Service).Rate(item, stars, token);
    }

    /// <summary>Irgendein Titel aus den geladenen Reihen.</summary>
    public DiscoverItem? Surprise(Func<DiscoverItem, bool> isWanted)
    {
        var all = _pages.Values.SelectMany(page => page.Items).DistinctBy(item => item.Key).Where(isWanted).ToList();
        return all.Count == 0 ? null : all[Random.Shared.Next(all.Count)];
    }
}
