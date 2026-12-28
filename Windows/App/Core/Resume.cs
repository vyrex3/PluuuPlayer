using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

/// <summary>
/// Weiterschauen, wo Trakt, Simkl oder WeTrakr aufgehört haben. Je Dienst in den Einstellungen einschaltbar. Es gilt immer der neueste Stand:
/// Wer danach noch einmal direkt über Jellyfin geschaut hat, macht dort weiter.
/// </summary>
public sealed class ResumeCenter
{
    private sealed record Mark(double Progress, DateTimeOffset At, double? Runtime);

    private readonly TrackerCenter _trackers;
    private readonly DiscoverCenter _discover;
    private readonly TitleIndex _titles;
    private readonly Dictionary<string, Mark> _marks = [];
    /// <summary>Was es auf dem Server nicht gibt, sucht die App erst nach einer Viertelstunde wieder.</summary>
    private readonly Dictionary<string, DateTime> _missing = [];
    private List<JellyfinItem> _items = [];
    private string _names = "";
    private string _active = "";
    private JellyfinClient? _client;
    private DateTime _loadedAt;
    private int _run;

    /// <summary>Die Reihe oder eine gemerkte Stelle ist neu.</summary>
    public event Action? Changed;

    public ResumeCenter(TrackerCenter trackers, DiscoverCenter discover, TitleIndex titles)
    {
        (_trackers, _discover, _titles, _active) = (trackers, discover, titles, Active(trackers));
        trackers.Changed += () =>
        {
            // Auch jede Meldung an einen Dienst löst das aus. Neu laden muss nur, wer etwas ein- oder ausgeschaltet hat.
            if (_active == Active(_trackers) || _client is not { } client) return;
            _ = Open(client, isForced: true);
        };
    }

    private static IEnumerable<TrackerService> Services(TrackerCenter trackers) =>
        TrackerServices.All.Where(service => TrackerClient.KeepsPosition(service) && trackers.IsConnected(service) && trackers.For(service).Resumes);

    private static string Active(TrackerCenter trackers) => string.Join(',', Services(trackers));

    /// <summary>Reihe für die Startseite. null, wenn kein Dienst eingeschaltet ist oder nichts angefangen ist.</summary>
    public Shelf? Shelf => _items.Count == 0 ? null : new Shelf("weiter-dienste", ShelfKind.Named, _items, $"Weiterschauen mit {_names}", IsWide: true);

    /// <summary>Holt die Stände, höchstens alle zwei Minuten.</summary>
    public async Task Open(JellyfinClient client, bool isForced = false)
    {
        if (!ReferenceEquals(_client, client)) Forget();
        _client = client;
        if (!isForced && DateTime.UtcNow - _loadedAt < TimeSpan.FromMinutes(2)) return;
        _loadedAt = DateTime.UtcNow;
        var run = ++_run;
        _active = Active(_trackers);
        var services = Services(_trackers).ToList();
        if (services.Count == 0)
        {
            var hadAny = _items.Count > 0 || _marks.Count > 0;
            (_items, _names) = ([], "");
            _marks.Clear();
            if (hadAny) Changed?.Invoke();
            return;
        }
        await _titles.Open(client);
        var answers = await Task.WhenAll(services.Select(Load));
        if (run != _run) return;
        // Antwortet gerade kein Dienst, gilt der letzte Stand weiter.
        if (answers.All(answer => answer is null)) return;
        var paused = answers.SelectMany(answer => answer ?? []).OrderByDescending(title => title.At).ToList();

        Dictionary<string, Mark> marks = [];
        List<JellyfinItem> items = [];
        foreach (var part in paused.Take(30).Chunk(5))
        {
            var found = await Task.WhenAll(part.Select(title => Find(title, client)));
            if (run != _run) return;
            foreach (var (title, item) in part.Zip(found))
            {
                // Zwei Dienste können denselben Titel nennen. Der neuere Stand kam zuerst.
                if (item is null || !marks.TryAdd(item.Id, new Mark(title.Progress, title.At, title.Item is { IsMovie: true, Minutes: { } minutes } ? minutes * 60d : null))) continue;
                items.Add(item);
            }
        }
        _marks.Clear();
        foreach (var (id, mark) in marks) _marks[id] = mark;
        // Was inzwischen auf dem Server zu Ende geschaut wurde, gehört nicht mehr in die Reihe.
        _items = [.. items.Select(Apply).Where(item => item.ResumeSeconds > 5)];
        _names = string.Join(" und ", services.Where((_, index) => answers[index] is not null));
        Changed?.Invoke();
    }

    public void Forget()
    {
        _run++;
        _marks.Clear();
        _missing.Clear();
        (_items, _names, _loadedAt, _client) = ([], "", default, null);
    }

    /// <summary>Derselbe Titel, mit der Stelle des Dienstes, falls die neuer ist als die auf dem Server.</summary>
    public JellyfinItem Apply(JellyfinItem item)
    {
        if (!_marks.TryGetValue(item.Id, out var mark) || item.UserData?.LastPlayedDate >= mark.At) return item;
        if (PausedTitle.Seconds(mark.Progress, item.RuntimeSeconds ?? mark.Runtime) is not { } seconds) return item;
        return item with { UserData = (item.UserData ?? new UserData(null, null, null, null)) with { PlaybackPositionTicks = Ticks.From(seconds), PlayedPercentage = mark.Progress } };
    }

    private async Task<List<PausedTitle>?> Load(TrackerService service)
    {
        try { return await _trackers.Token(service) is { } token ? await Task.Run(() => _trackers.Client(service).Paused(token)) : null; }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException)
        {
            if (error is TrackerException { Failure: TrackerFailure.SignedOut }) _trackers.Expire(service);
            return null;
        }
    }

    private async Task<JellyfinItem?> Find(PausedTitle title, JellyfinClient client)
    {
        var key = $"{title.Item.Key}-{title.Season}-{title.Number}";
        if (_missing.TryGetValue(key, out var asked) && DateTime.UtcNow - asked < TimeSpan.FromMinutes(15)) return null;
        try
        {
            var found = await _discover.FindOnServer(title.Item, client);
            if (found is not null)
                found = title.Number is { } number ? await client.Episode(found.Id, title.Season ?? 1, number) : await client.Item(found.Id);
            if (found is null) _missing[key] = DateTime.UtcNow;
            return found;
        }
        catch (JellyfinException) { return null; }
    }
}
