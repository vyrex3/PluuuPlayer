using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Was auf der Seite „Live-TV" zuletzt eingestellt war.</summary>
public sealed record LiveChoice { public bool ShowsGuide { get; init; } public bool OnlyFavorites { get; init; } }

/// <summary>
/// Sender und Programm. Die Sender kommen seitenweise, das Programm nur für die, die gerade zu sehen sind. So steht die Seite auch bei
/// tausenden Sendern nach einem Augenblick da.
/// </summary>
public sealed class LiveModel(JellyfinClient client)
{
    private const int MostChannels = 20_000;
    private const int ChannelsPerRequest = 40;
    private static readonly TimeSpan Fresh = TimeSpan.FromMinutes(10);

    private sealed record Known(List<LiveProgram> Programs, DateTimeOffset From, DateTimeOffset To, DateTime LoadedAt);

    public List<JellyfinItem>? Channels { get; private set; }
    public string? Failure { get; private set; }
    public bool IsLoading { get; private set; }
    /// <summary>Warum es gerade kein Programm gibt. Die Sender gehen trotzdem.</summary>
    public string? ProgramFailure { get; private set; }
    /// <summary>So weit reicht das Programm, höchstens zwei Wochen. Bis der Server es sagt, gilt eine Woche.</summary>
    public DateTimeOffset GuideEnd { get; private set; } = DateTimeOffset.Now.AddDays(7);

    /// <summary>Die Liste der Sender ist neu.</summary>
    public event Action? Changed;
    /// <summary>Für einen Teil der Sender ist neues Programm da.</summary>
    public event Action? ProgramsChanged;

    private readonly Dictionary<string, Known> _known = [];
    private readonly Dictionary<string, (DateTimeOffset From, DateTimeOffset To)> _wanted = [];
    private DateTime _loadedAt;
    private DateTime _pausedUntil;
    private bool _isFetching;

    public Task Open(bool isForced = false)
    {
        if (IsLoading || !isForced && DateTime.UtcNow - _loadedAt < Fresh) return Task.CompletedTask;
        return Load();
    }

    public bool Knows(string channelId) => Channels?.Exists(channel => channel.Id == channelId) == true;

    /// <summary>Wartet, bis dieser Sender in der Liste steht. Beim Umschalten kurz nach dem Start ist sie oft noch nicht da.</summary>
    public async Task<bool> WaitFor(string channelId)
    {
        // Nach einem Fehler hilft vielleicht ein zweiter Versuch, eine bekannte Liste reicht.
        if (!Knows(channelId)) _ = Open(isForced: true);
        while (!Knows(channelId) && IsLoading) await Task.Delay(50);
        return Knows(channelId);
    }

    private async Task Load()
    {
        (IsLoading, Failure) = (true, null);
        var key = client.CacheKey("sender");
        if (Channels is null && await DiskCache.Load<List<JellyfinItem>>(key) is { Count: > 0 } saved) Channels = saved;
        Changed?.Invoke();
        // Beim ersten Mal erscheint jede Seite sofort. Steht schon eine Liste da, bleibt sie bis zum Schluss stehen, damit nichts springt.
        var isFirst = Channels is null;
        try
        {
            List<JellyfinItem> all = [];
            HashSet<string> ids = [];
            while (all.Count < MostChannels)
            {
                var page = await client.Channels(all.Count);
                // Mancher Server kennt keine Seiten und schickt immer alles.
                var fresh = page.Items.Where(channel => ids.Add(channel.Id)).ToList();
                all.AddRange(fresh);
                if (isFirst) Channels = Sorted(all);
                if (fresh.Count == 0 || page.Items.Count < JellyfinClient.ChannelPage && all.Count >= (page.TotalRecordCount ?? 0)) break;
                if (isFirst) Changed?.Invoke();
            }
            Channels = Sorted(all);
            _loadedAt = DateTime.UtcNow;
            DiskCache.Save(key, Channels);
        }
        catch (Exception error)
        {
            // Mit einem Teil der Sender lässt sich mehr anfangen als mit einer Fehlermeldung.
            if (Channels is not { Count: > 0 }) (Channels, Failure) = (null, Formats.ErrorText(error));
        }
        IsLoading = false;
        Changed?.Invoke();
        try
        {
            if (await client.GuideEnd() is not { } end) return;
            var most = DateTimeOffset.Now.AddDays(14);
            GuideEnd = end > most ? most : end < DateTimeOffset.Now.AddDays(1) ? DateTimeOffset.Now.AddDays(1) : end;
            Changed?.Invoke();
        }
        catch (Exception error) when (error is JellyfinException or OperationCanceledException) { }
    }

    private static List<JellyfinItem> Sorted(IEnumerable<JellyfinItem> channels) => [.. channels.OrderBy(channel =>
        double.TryParse(channel.ChannelNumber, System.Globalization.CultureInfo.InvariantCulture, out var number) ? number : double.PositiveInfinity)];

    /// <summary>Der Sender eins weiter unten oder oben in der Liste. Nach dem letzten kommt der erste. Schaut man gerade Lieblingssender, bleibt es dabei.</summary>
    public JellyfinItem? Neighbor(string channelId, int step)
    {
        var all = Channels ?? [];
        var favorites = all.Where(channel => channel.UserData?.IsFavorite == true).ToList();
        var list = Preferences.Load<LiveChoice>("livetv").OnlyFavorites && favorites.Exists(channel => channel.Id == channelId) ? favorites : all;
        var index = list.FindIndex(channel => channel.Id == channelId);
        return list.Count < 2 || index < 0 ? null : list[((index + step) % list.Count + list.Count) % list.Count];
    }

    // Programm

    /// <summary>null: noch nicht geladen.</summary>
    public IReadOnlyList<LiveProgram>? Programs(string channelId) => _known.GetValueOrDefault(channelId)?.Programs;
    public LiveProgram? Current(string channelId) => Guide.Current(Programs(channelId) ?? [], DateTimeOffset.Now);
    public LiveProgram? Next(string channelId) => Guide.Upcoming(Programs(channelId) ?? [], DateTimeOffset.Now, 1).FirstOrDefault();

    /// <summary>Sender samt laufender Sendung, so wie der Player ihn braucht.</summary>
    public JellyfinItem WithProgram(JellyfinItem channel) => channel with { CurrentProgram = Current(channel.Id) };

    /// <summary>Sorgt dafür, dass für diese Sender in diesem Zeitraum Programm da ist.</summary>
    public void Need(IEnumerable<string> channelIds, DateTimeOffset from, DateTimeOffset to)
    {
        // Auf halbe Stunden gerundet. Sonst wäre eine Minute später schon wieder eine Minute zu wenig da.
        (from, to) = (Guide.HalfHour(from), Guide.HalfHour(to).AddMinutes(30));
        foreach (var id in channelIds)
        {
            // Programmlisten ändern sich. Nach einer halben Stunde fragt die App noch einmal nach.
            if (_known.GetValueOrDefault(id) is { } known && known.From <= from && known.To >= to && DateTime.UtcNow - known.LoadedAt < TimeSpan.FromMinutes(30)) continue;
            _wanted[id] = _wanted.TryGetValue(id, out var other) ? (Earlier(from, other.From), Later(to, other.To)) : (from, to);
        }
        if (!_isFetching && _wanted.Count > 0 && DateTime.UtcNow > _pausedUntil) _ = Fetch();
    }

    private async Task Fetch()
    {
        _isFetching = true;
        // Beim schnellen Scrollen sammelt sich so eine Anfrage an statt zwanzig.
        await Task.Delay(120);
        while (_wanted.Count > 0 && DateTime.UtcNow >= _pausedUntil)
        {
            var part = _wanted.TakeLast(ChannelsPerRequest).ToList();
            foreach (var (id, _) in part) _wanted.Remove(id);
            // Der geladene Zeitraum bleibt zusammenhängend, auch nach einem Sprung zum nächsten Abend.
            var from = part.Min(entry => _known.GetValueOrDefault(entry.Key) is { } known && known.To < entry.Value.From ? known.To : entry.Value.From);
            var to = part.Max(entry => _known.GetValueOrDefault(entry.Key) is { } known && known.From > entry.Value.To ? known.From : entry.Value.To);
            try
            {
                var found = (await client.Programs([.. part.Select(entry => entry.Key)], from, to)).ToLookup(program => program.ChannelId ?? "");
                foreach (var (id, _) in part)
                {
                    var known = _known.GetValueOrDefault(id);
                    // Für diesen Zeitraum gilt nur noch die neue Auskunft. So verschwinden auch Sendungen, die der Anbieter gestrichen hat.
                    var kept = (known?.Programs ?? []).Where(program => program.End <= from || program.Start >= to);
                    _known[id] = new Known(Guide.Merged(kept, found[id]), Earlier(from, known?.From ?? from), Later(to, known?.To ?? to), DateTime.UtcNow);
                }
                ProgramFailure = null;
            }
            catch (Exception error)
            {
                ProgramFailure = Formats.ErrorText(error);
                // Nicht gleich wieder fragen. Die Seite meldet sich nach einer Minute von selbst noch einmal.
                _pausedUntil = DateTime.UtcNow.AddSeconds(30);
                _wanted.Clear();
            }
            ProgramsChanged?.Invoke();
        }
        _isFetching = false;
    }

    private static DateTimeOffset Earlier(DateTimeOffset left, DateTimeOffset right) => left < right ? left : right;
    private static DateTimeOffset Later(DateTimeOffset left, DateTimeOffset right) => left > right ? left : right;
}
