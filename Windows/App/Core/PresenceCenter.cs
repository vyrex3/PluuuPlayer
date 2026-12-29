using Avalonia.Threading;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

/// <summary>Zeigt in Discord, was gerade läuft. Gibt es nur unter Windows: Auf dem iPhone lässt Discord das keine andere App tun.</summary>
public sealed class PresenceCenter
{
    private readonly PlaybackController _playback;
    private readonly Func<DiscordDetail> _detail;
    private readonly Func<JellyfinClient?> _client;
    private readonly Dictionary<string, string?> _posters = [];
    private readonly PosterFinder _finder = new(AppInfo.Version, AppInfo.ClientId("Trakt"), TrackerCenter.Rerouted);

    private DiscordLink? _link;
    private DiscordActivity? _shown;
    private (string Id, DateTimeOffset Since)? _running;
    private long _checkedAt;

    public event Action? Changed;

    public PresenceCenter(PlaybackController playback, Func<DiscordDetail> detail, Func<JellyfinClient?> client)
    {
        (_playback, _detail, _client) = (playback, detail, client);
        playback.Changed += Update;
        playback.Stopped += Update;
        // Nach dem Spulen und Nachladen stimmt die Uhr in Discord nicht mehr. Einmal in der Sekunde nachsehen reicht.
        playback.TimeChanged += () =>
        {
            if (Environment.TickCount64 - _checkedAt < 1000) return;
            _checkedAt = Environment.TickCount64;
            Update();
        };
    }

    public static bool IsAvailable => AppInfo.ClientId("Discord") is not null;

    public string Status => _link?.State switch
    {
        null => "Ausgeschaltet",
        DiscordState.Connected => _shown is null ? "Verbunden, gerade läuft nichts" : "Verbunden, deine Freunde sehen es jetzt",
        DiscordState.Rejected => "Discord kennt Pluuu Player nicht. Die App muss dort neu registriert werden.",
        _ => "Discord ist auf diesem PC nicht offen",
    };

    /// <summary>Nach dem Start der App und nach jeder Änderung der Einstellungen.</summary>
    public void Apply()
    {
        var isOn = _detail() != DiscordDetail.Off && AppInfo.ClientId("Discord") is not null;
        if (isOn == _link is not null)
        {
            Update();
            return;
        }
        _link?.Dispose();
        (_link, _shown) = (null, null);
        if (isOn)
        {
            _link = new DiscordLink(AppInfo.ClientId("Discord")!);
            _link.StateChanged += () => Dispatcher.UIThread.Post(() => Changed?.Invoke());
            Update();
        }
        Changed?.Invoke();
    }

    private void Update()
    {
        if (_link is not { } link) return;
        var item = _playback.IsFinished || _playback.Failure is not null ? null : _playback.Item;
        // Beim Öffnen und beim Wechsel der Quelle bleibt stehen, was da ist, bis das neue Bild läuft und seine Stelle bekannt ist.
        if (item is not null && (!_playback.HasPicture || _playback is { IsLive: false, IsPaused: false, Position: <= 0 })) return;
        var next = item is null ? null : Describe(item);
        if (next is null ? _shown is null : next.LooksLike(_shown)) return;
        _shown = next;
        link.Show(next);
        Changed?.Invoke();
    }

    private DiscordActivity Describe(JellyfinItem item)
    {
        if (_running?.Id != item.Id) _running = (item.Id, DateTimeOffset.Now);
        var since = _running.Value.Since;
        var isLive = _playback.IsLive;
        if (_detail() == DiscordDetail.AppOnly) return new DiscordActivity(null, _playback.IsPaused ? "Pausiert" : null, _playback.IsPaused ? null : since);

        // Folgen haben selten ein eigenes Poster. Das der Serie erkennt man auch schneller.
        var poster = isLive ? null : Poster(item);
        if (isLive)
        {
            var program = AppModel.Shared.ProgramOn(item)?.Title ?? "Live-TV";
            return new DiscordActivity(item.Title, _playback.IsPaused ? $"Pausiert · {program}" : program, _playback.IsPaused ? null : since);
        }
        var (title, subtitle) = item.SeriesName is { } series
            ? (series, item.EpisodeLabel is { } label ? $"{label} · {item.Title}" : item.Title) : (item.Title, item.ProductionYear?.ToString());
        return DiscordActivity.Playing(title, subtitle, _playback.Position, _playback.Duration, _playback.Speed, _playback.IsPaused, DateTimeOffset.Now, poster);
    }

    /// <summary>Das Bild kommt etwas später nach, denn der Server fragt dafür erst die Filmdatenbank.</summary>
    private string? Poster(JellyfinItem item)
    {
        var id = item.SeriesId ?? item.Id;
        if (_posters.TryGetValue(id, out var known)) return known;
        _posters[id] = null;
        Load();
        return null;

        async void Load()
        {
            string? found = null;
            if (_client() is { } client)
            {
                try { found = await client.PublicPoster(id).WaitAsync(TimeSpan.FromSeconds(12)); }
                catch (Exception error) when (error is JellyfinException or TimeoutException or OperationCanceledException) { }
                found ??= await Search(client);
            }
            _posters[id] = found;
            if (found is not null) Update();
            // Beim nächsten Abspielen noch einmal versuchen, vielleicht fehlte nur kurz die Verbindung.
            else DispatcherTimer.RunOnce(() => _posters.Remove(id), TimeSpan.FromMinutes(5));
        }

        // Kennt der Server keine öffentliche Adresse, etwa bei Titeln aus Plugins, helfen die Filmdatenbanken selbst.
        async Task<string?> Search(JellyfinClient client)
        {
            try
            {
                var known = await client.Item(id);
                var ids = (known.ProviderIds ?? []).Where(entry => !string.IsNullOrEmpty(entry.Value)).GroupBy(entry => entry.Key.ToLowerInvariant()).ToDictionary(group => group.Key, group => group.First().Value!);
                return await _finder.Find(TitleMatcher<JellyfinItem>.SeriesTitle(known.Title), known.Kind == ItemKind.Movie, AppModel.Shared.IsAnime(known), ids);
            }
            catch (Exception error) when (error is JellyfinException or HttpRequestException or OperationCanceledException) { return null; }
        }
    }
}
