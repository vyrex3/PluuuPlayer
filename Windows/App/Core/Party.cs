using System.Text.Json.Nodes;
using Avalonia.Threading;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;

namespace PluuuPlayer.Core;

public enum PartyPhase { None, Joining, Active }

/// <summary>
/// Watch Party: Mehrere Geräte am selben Server schauen gemeinsam. Einer eröffnet sie, die anderen treten mit dem Code bei. Pause, Weiter und Spulen gelten für alle.
/// Läuft auf dem Thread der Oberfläche.
/// </summary>
public sealed class PartyCenter
{
    private readonly PlaybackController _playback;
    private PartyClock _clock = new();
    private readonly SemaphoreSlim _membership = new(1);
    private readonly DispatcherTimer _beat;
    private JellyfinClient? _client;
    private string? _groupId;
    private PartyQueue? _queue;
    private PartyQueue.Entry? _entry;
    private PartyCommand? _last;
    /// <summary>Ab wann und von welcher Stelle an der Film bei allen läuft. null: angehalten.</summary>
    private (double Seconds, DateTimeOffset When)? _running;
    /// <summary>Wohin der Player springen sollte. Kleine Abweichungen beim Springen zählen nicht.</summary>
    private double? _wanted;
    private bool _owesReady;
    private DateTime _readyAfter, _stuckSince, _jumpedAt, _measuredAt;
    private bool _isPaced;
    private bool _isReturning;
    /// <summary>Die Gruppe wartet nicht auf dieses Gerät, weil der Player zu ist oder der Titel hier nicht läuft.</summary>
    private bool _isAside;
    private int _order;
    private int _plays;
    private int _run;

    public PartyPhase Phase { get; private set; }
    public string? Code { get; private set; }
    public List<string> Members { get; private set; } = [];
    public string? Failure { get; private set; }
    /// <summary>Die Gruppe wartet, bis bei allen genug geladen ist.</summary>
    public bool IsWaiting { get; private set; }
    /// <summary>Die Gruppe schaut etwas, aber der Player ist hier zu.</summary>
    public bool CanReturn => Phase == PartyPhase.Active && _entry is not null && _playback.Item is null;

    public event Action? Changed;
    /// <summary>Kurze Meldung, zum Beispiel „Theo ist dabei".</summary>
    public event Action<string>? Said;
    /// <summary>Die Gruppe schaut ab jetzt diesen Titel.</summary>
    public event Action<PlayRequest>? Opened;

    public bool IsActive => Phase == PartyPhase.Active;
    private bool IsFollowing => IsActive && !_isAside && _entry is { } entry && _playback.Item?.Id is { } id && PartyId(id) == entry.ItemId;

    private static string PartyId(string id) => id.Replace("-", "").ToLowerInvariant();

    public PartyCenter(PlaybackController playback)
    {
        _playback = playback;
        _beat = new DispatcherTimer(TimeSpan.FromMilliseconds(250), DispatcherPriority.Background, (_, _) => Beat());
        _beat.Stop();
        playback.Stopped += () =>
        {
            if (!IsActive) return;
            // Wer den Player schließt, bleibt in der Party, hält die anderen aber nicht auf.
            StandAside(true);
            Changed?.Invoke();
        };
    }

    // Beitreten und gehen

    public Task Start(JellyfinClient client) => Enter(client, PartyCode.New(Random.Shared), isNew: true);

    public Task Join(JellyfinClient client, string code) => Enter(client, PartyCode.Clean(code), isNew: false);

    private async Task Enter(JellyfinClient client, string code, bool isNew)
    {
        if (Phase == PartyPhase.Joining) return;
        if (Phase == PartyPhase.Active) await Leave();
        var run = ++_run;
        _clock = new PartyClock();
        var clock = _clock;
        (Phase, Code, Failure, Members, _client) = (PartyPhase.Joining, code, null, [], client);
        Changed?.Invoke();
        // Beitritt, Wiedereinstieg und Verlassen dürfen sich auf dem Server nicht überholen.
        await _membership.WaitAsync();
        try
        {
            if (run != _run) return;
            if (code.Length != PartyCode.Length) throw new JellyfinException($"Der Code hat {PartyCode.Length} Zeichen.");
            var allowed = await client.Permissions();
            if (!allowed.Parties || isNew && !allowed.StartsParties) throw new JellyfinException("Dein Benutzer darf auf diesem Server keine Watch Party machen. Der Verwalter kann es in Jellyfin bei deinem Benutzer unter „SyncPlay“ freischalten.");
            if (run != _run) return;
            await client.Measure(clock);
            if (run != _run) return;
            if (isNew) await client.StartParty(code);
            if (run != _run) return;
            var group = PartyCode.Find(await client.Parties(), code) ?? throw new JellyfinException("Zu diesem Code gibt es keine Watch Party. Prüfe den Code, und ob die App bei dem, der eingeladen hat, offen und am selben Server angemeldet ist.");
            if (run != _run) return;
            _groupId = group.GroupId;
            if (!isNew) await client.JoinParty(group.GroupId);
            if (run != _run) return;
            // Meist war die Meldung vom Server schon da. Sie kennt auch dieses Gerät, die Liste von vorhin noch nicht.
            if (Phase != PartyPhase.Active) Begin(group);
        }
        catch (Exception error)
        {
            if (run != _run) return;
            End(Formats.ErrorText(error));
        }
        finally { _membership.Release(); }
    }

    private void Begin(PartyGroup group)
    {
        if (Phase != PartyPhase.Active)
        {
            Phase = PartyPhase.Active;
            _playback.Wishes = Wish;
            _beat.Start();
        }
        Members = group.Participants ?? Members;
        Changed?.Invoke();
    }

    public async Task Leave()
    {
        var client = _client;
        var wasIn = Phase != PartyPhase.None;
        End(null);
        if (!wasIn || client is null) return;
        await _membership.WaitAsync();
        try { await Quietly(client.LeaveParty()); }
        finally { _membership.Release(); }
    }

    private void End(string? failure)
    {
        _run++;
        _order++;
        _isAside = false;
        _beat.Stop();
        (_isReturning, _measuredAt, _stuckSince, _jumpedAt) = (false, default, default, default);
        if (_isPaced) _playback.ApplySpeed(1);
        (_playback.Wishes, _playback.StartsPaused) = (null, false);
        (Phase, Code, Failure, Members, IsWaiting, _groupId, _queue, _entry, _last, _running, _wanted, _owesReady, _isPaced) = (PartyPhase.None, null, failure, [], false, null, null, null, null, null, null, false, false);
        _client = null;
        Changed?.Invoke();
    }

    /// <summary>
    /// Steigt nach dem Schließen des Players oder einem Abriss der Leitung wieder ein. War man allein, hat der Server die Gruppe inzwischen gelöscht. Dann
    /// entsteht sie mit demselben Code neu, denn vielleicht hat ihn gerade jemand bekommen.
    /// </summary>
    public async void Return()
    {
        if (Code is not { } code || !IsActive || _isReturning || _client is not { } client) return;
        var run = _run;
        var before = _entry;
        _entry = null;
        _isReturning = true;
        await _membership.WaitAsync();
        try
        {
            if (run != _run) return;
            var group = PartyCode.Find(await client.Parties(), code);
            if (run != _run) return;
            if (group is null) await client.StartParty(code);
            else await client.JoinParty(group.GroupId);
            if (run != _run) return;
            group ??= PartyCode.Find(await client.Parties(), code);
            if (run != _run) return;
            if (group is { } found) _groupId = found.GroupId;
            await client.PartyIgnoresMe(false);
            if (run == _run) _isAside = false;
            if (run == _run) { Failure = null; Changed?.Invoke(); }
        }
        catch (Exception error) when (error is JellyfinException or HttpRequestException or OperationCanceledException)
        {
            if (run == _run)
            {
                _entry ??= before;
                Failure = Formats.ErrorText(error);
                Said?.Invoke(Failure);
                Changed?.Invoke();
            }
        }
        finally
        {
            _membership.Release();
            if (run == _run) _isReturning = false;
        }
    }

    /// <summary>Hält die Gruppe nicht länger auf, oder macht wieder mit. Der Reihe nach, sonst könnte beim Server das Falsche übrig bleiben.</summary>
    private async void StandAside(bool isAside)
    {
        if (!IsActive || isAside == _isAside || _client is not { } client) return;
        _isAside = isAside;
        if (isAside) (_owesReady, _running, _wanted, _stuckSince) = (false, null, null, default);
        _order++;
        await _membership.WaitAsync();
        try { await Quietly(client.PartyIgnoresMe(isAside)); }
        finally { _membership.Release(); }
    }

    // Abspielen

    /// <summary>Schlägt der ganzen Gruppe einen Titel vor. Bei Serien folgen die nächsten Folgen von selbst.</summary>
    public async void Play(JellyfinItem item, double startSeconds)
    {
        if (_client is not { } client || !IsActive) return;
        var before = _queue;
        var (run, play) = (_run, ++_plays);
        // Der letzte Wunsch gewinnt, egal in welcher Reihenfolge die Antworten kommen.
        bool IsWanted() => run == _run && play == _plays && IsActive;
        try
        {
            List<string> ids = [item.Id];
            if (item is { Kind: ItemKind.Episode }) ids.AddRange((await client.EpisodesAfter(item, 25)).Select(episode => episode.Id));
            if (!IsWanted()) return;
            await client.SetPartyQueue(ids, startSeconds);
        }
        catch (Exception error)
        {
            if (IsWanted()) Said?.Invoke(Formats.ErrorText(error));
            return;
        }
        // Der Server lehnt still ab, wenn jemand in der Gruppe den Titel nicht sehen darf.
        await Task.Delay(TimeSpan.FromSeconds(6));
        if (IsWanted() && ReferenceEquals(_queue, before)) Said?.Invoke("Das ging nicht. Vielleicht darf jemand in der Party diesen Titel auf dem Server nicht sehen.");
    }

    /// <summary>true: Die Gruppe macht von selbst mit der nächsten Folge weiter.</summary>
    public bool Next()
    {
        if (!IsFollowing || _entry is not { } entry || _queue is not { } queue || queue.Index + 1 >= queue.Playlist.Count) return false;
        Send(client => client.PartyNext(entry.PlaylistItemId));
        return true;
    }

    private bool Wish(PlayerWish wish)
    {
        if (!IsFollowing) return false;
        switch (wish)
        {
            case PlayerWish.Pause pause: Send(client => pause.IsPaused ? client.PartyPause() : client.PartyUnpause()); break;
            case PlayerWish.Seek seek: Send(client => client.PartySeek(seek.Seconds)); break;
        }
        return true;
    }

    // Nachrichten vom Server

    public void Receive(string type, JsonNode? data)
    {
        if (Phase == PartyPhase.None) return;
        if (type == "SyncPlayCommand" && PartyCommand.Read(data) is { } command) Follow(command);
        else if (type == "SyncPlayGroupUpdate" && PartyNews.Read(data) is { } news) Hear(news);
    }

    /// <summary>Nach einem Abriss kennt der Server dieses Gerät nicht mehr als Teil der Gruppe.</summary>
    public void Reconnected()
    {
        if (IsActive) Return();
    }

    private void Hear(PartyNews news)
    {
        switch (news)
        {
            case PartyNews.Joined joined:
                if (Phase == PartyPhase.Joining && Code is not null && PartyCode.Of(joined.Group) == Code) _groupId = joined.Group.GroupId;
                // Nach dem Wiedereinstieg kann die Gruppe eine neue Kennung haben, der Code bleibt.
                if (joined.Group.GroupId == _groupId || Code is not null && PartyCode.Of(joined.Group) == Code) Begin(joined.Group);
                break;
            case PartyNews.UserJoined user:
                Members = [.. Members.Append(user.Name).Distinct()];
                Said?.Invoke($"{user.Name} ist dabei");
                Changed?.Invoke();
                break;
            case PartyNews.UserLeft user:
                Said?.Invoke($"{user.Name} ist gegangen");
                Reload();
                break;
            case PartyNews.StateChanged state:
                IsWaiting = state.State == "Waiting";
                Changed?.Invoke();
                break;
            case PartyNews.QueueChanged change: Open(change.Queue); break;
            case PartyNews.Gone gone:
                if (_groupId is not null && gone.Reason.StartsWith("Dein Benutzer", StringComparison.Ordinal)) Said?.Invoke(gone.Reason);
                else End(gone.Reason);
                break;
            case PartyNews.Left when IsActive: Return(); break;
        }
    }

    /// <summary>Derselbe Benutzer kann mit zwei Geräten dabei sein. Wer noch da ist, weiß nur der Server.</summary>
    private async void Reload()
    {
        var run = _run;
        try
        {
            if (_client is { } client && (await client.Parties()).FirstOrDefault(group => PartyId(group.GroupId) == _groupId) is { Participants: { } members } && run == _run) Members = members;
        }
        catch (Exception error) when (error is JellyfinException or OperationCanceledException) { }
        Changed?.Invoke();
    }

    private async void Open(PartyQueue queue)
    {
        if (_queue?.LastUpdate is { } known && queue.LastUpdate < known) return;
        _queue = queue;
        Changed?.Invoke();
        if (queue.Current is not { } entry) return;
        // Umsortieren und Anhängen ändert nichts an dem, was gerade läuft.
        var isKnown = entry == _entry && _playback.Item is not null;
        var isSame = isKnown && !_isAside;
        if (isKnown && queue.Reason is not ("NewPlaylist" or "SetCurrentItem" or "NextItem" or "PreviousItem")) return;
        _order++;
        (_entry, _running, _last, _wanted, _owesReady, _readyAfter) = (entry, null, null, queue.StartSeconds, true, DateTime.UtcNow.AddMilliseconds(400));
        if (isSame)
        {
            _playback.ApplyPause(true);
            _playback.ApplySeek(queue.StartSeconds);
            return;
        }
        var run = _run;
        try
        {
            if (_client is not { } client) return;
            var item = await client.Item(entry.ItemId);
            if (run != _run || _entry != entry) return;
            StandAside(false);
            (_owesReady, _wanted) = (true, queue.StartSeconds);
            _playback.StartsPaused = true;
            Opened?.Invoke(new PlayRequest(item with { UserData = (item.UserData ?? new UserData(null, null, null, null)) with { PlaybackPositionTicks = Ticks.From(queue.StartSeconds) } }, FromBeginning: queue.StartSeconds < 1));
        }
        catch (Exception error)
        {
            if (run != _run || _entry != entry) return;
            // Sonst warten die anderen endlos auf dieses Gerät.
            _playback.ApplyPause(true);
            StandAside(true);
            Said?.Invoke($"Dieser Titel lässt sich hier nicht laden, die anderen schauen ohne dich weiter. {Formats.ErrorText(error)}");
        }
    }

    private void Follow(PartyCommand command)
    {
        if (!IsFollowing || command.PlaylistItemId != _entry!.PlaylistItemId || command == _last) return;
        if (_last is { } last && command.EmittedAt < last.EmittedAt) return;
        _last = command;
        var order = ++_order;
        var delay = _clock.ToLocal(command.When) - DateTimeOffset.UtcNow;
        switch (command.Action)
        {
            case PartyAction.Unpause:
                _running = (command.Seconds, command.When);
                (_owesReady, _wanted, IsWaiting) = (false, null, false);
                // Zu spät dran? Dann gleich dorthin, wo die anderen schon sind.
                var target = command.Seconds + Math.Max(-delay.TotalSeconds, 0);
                if (Math.Abs(_playback.Position - target) > (delay > TimeSpan.Zero ? 0.3 : 0.6)) _playback.ApplySeek(target);
                At(delay, order, () => _playback.ApplyPause(false));
                break;
            case PartyAction.Pause:
                _running = null;
                At(delay, order, () =>
                {
                    _playback.ApplyPause(true);
                    if (Math.Abs(_playback.Position - command.Seconds) > 0.2) _playback.ApplySeek(command.Seconds);
                });
                break;
            case PartyAction.Seek:
                (_running, _wanted, _owesReady, _readyAfter) = (null, command.Seconds, true, DateTime.UtcNow.AddMilliseconds(300));
                _playback.ApplyPause(true);
                _playback.ApplySeek(command.Seconds);
                break;
            default:
                _running = null;
                _playback.ApplyPause(true);
                break;
        }
        Changed?.Invoke();
    }

    private void At(TimeSpan delay, int order, Action action)
    {
        if (delay <= TimeSpan.FromMilliseconds(5)) action();
        else DispatcherTimer.RunOnce(() => { if (order == _order) action(); }, delay < TimeSpan.FromSeconds(30) ? delay : TimeSpan.FromSeconds(30), DispatcherPriority.Send);
    }

    // Takt

    private void Beat()
    {
        var now = DateTime.UtcNow;
        if (now - _measuredAt > TimeSpan.FromSeconds(_clock.IsSet && _measuredAt != default ? 20 : 2))
        {
            _measuredAt = now;
            Send(client => client.Measure(_clock));
        }
        var isSet = _playback is { HasPicture: true, IsSeeking: false, IsBuffering: false, Failure: null };
        // Nach „Erneut versuchen“ läuft der Titel hier doch noch.
        if (_isAside && !_isReturning && isSet && _playback.Item?.Id is { } open && PartyId(open) == _entry?.ItemId)
        {
            StandAside(false);
            (_owesReady, _readyAfter) = (true, now);
        }
        if (!IsFollowing || _entry is not { } entry) return;
        if (_playback.Failure is not null)
        {
            StandAside(true);
            Said?.Invoke("Dieser Titel läuft hier nicht. Die anderen schauen ohne dich weiter.");
            return;
        }
        if (_owesReady)
        {
            if (!isSet || now < _readyAfter) return;
            _owesReady = false;
            _stuckSince = default;
            _playback.StartsPaused = false;
            var at = _wanted is { } wanted && Math.Abs(_playback.Position - wanted) < 3 ? wanted : _playback.Position;
            Send(client => client.ReportParty(true, _clock.ToServer(DateTimeOffset.UtcNow), at, !_playback.IsPaused, entry.PlaylistItemId));
            return;
        }
        if (_running is not { } running || _playback.IsFinished) return;
        if (!isSet)
        {
            // Ein kurzer Ruckler ist kein Grund, alle anzuhalten.
            if (_stuckSince == default) _stuckSince = now;
            else if (now - _stuckSince > TimeSpan.FromSeconds(1.5) && now - _jumpedAt > TimeSpan.FromSeconds(4))
            {
                (_owesReady, _wanted) = (true, null);
                Send(client => client.ReportParty(false, _clock.ToServer(DateTimeOffset.UtcNow), _playback.Position, true, entry.PlaylistItemId));
            }
            return;
        }
        _stuckSince = default;
        var since = _clock.ToServer(DateTimeOffset.UtcNow) - running.When;
        if (_playback.IsPaused || since < TimeSpan.FromSeconds(1.5) || now - _jumpedAt < TimeSpan.FromSeconds(3)) return;
        switch (PartyStep.For(_playback.Position, running.Seconds + since.TotalSeconds, _isPaced))
        {
            case PartyStep.Pace pace:
                _isPaced = true;
                _playback.ApplySpeed(pace.Speed);
                break;
            case PartyStep.Jump jump:
                _jumpedAt = now;
                _playback.ApplySeek(jump.Seconds);
                break;
            default:
                if (_isPaced) _playback.ApplySpeed(1);
                _isPaced = false;
                break;
        }
    }

    private async void Send(Func<JellyfinClient, Task> request)
    {
        if (_client is { } client) await Quietly(request(client));
    }

    private static async Task Quietly(Task request)
    {
        try { await request; }
        catch (Exception error) when (error is JellyfinException or HttpRequestException or OperationCanceledException) { }
    }
}
