using System.Text.Json.Nodes;
using Avalonia.Threading;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>
/// Verbindung zu den anderen Geräten am selben Server: Diese App steuert sie, und sie steuern diese App. Läuft auf dem Thread der Oberfläche.
/// </summary>
public sealed class ConnectCenter
{
    private readonly PartyCenter _party;
    private readonly DispatcherTimer _watch;
    private ServerSocket? _socket;
    private JellyfinClient? _client;
    private int _missing;
    private bool _isAsking;
    private int _session, _selection, _picks;
    private DateTime _failedAt;
    private (double Seconds, long At) _known;

    /// <summary>Was ein anderes Gerät hier möchte.</summary>
    public event Action<RemoteOrder>? Ordered;
    public event Action? Changed;

    public List<RemoteDevice>? Devices { get; private set; }
    /// <summary>Das Gerät, auf dem gerade abgespielt und gesteuert wird. null: hier.</summary>
    public RemoteDevice? Target { get; private set; }
    public string? Failure { get; private set; }

    /// <summary>Was das Gerät selbst über den laufenden Titel erzählt.</summary>
    public RemoteReport? Report { get; private set; }

    /// <summary>Solange die Fernbedienung offen ist, fragt die App immer wieder nach.</summary>
    public bool WantsReport
    {
        get;
        set
        {
            field = value;
            _askedAt = 0;
            if (value) _ = Look();
        }
    }
    /// <summary>Kurz nach einem Befehl fragt die App öfter, bis der neue Stand da ist.</summary>
    private long _askedAt, _hurriesUntil;

    private async Task Ask(JellyfinClient client, RemoteDevice device)
    {
        var now = Environment.TickCount64;
        if (!WantsReport || !device.Reports || device.NowPlayingItem is null || _askedAt != 0 && now - _askedAt < (Report is null || now < _hurriesUntil ? 1200 : 8000)) return;
        _askedAt = now;
        try { await client.Order(device, new PluuuOrder.Report(client.Info.DeviceId)); }
        catch (Exception error) when (error is JellyfinException or OperationCanceledException or HttpRequestException) { }
    }

    /// <summary>Die Antwort des anderen Geräts.</summary>
    public void Receive(RemoteReport report)
    {
        if (report.Device != Target?.DeviceId || report.Item != Target?.NowPlayingItem?.Id) return;
        Report = report;
        Changed?.Invoke();
    }

    public ConnectCenter(PartyCenter party)
    {
        _party = party;
        _watch = new DispatcherTimer(TimeSpan.FromSeconds(1.5), DispatcherPriority.Background, (_, _) => _ = Look());
        _watch.Stop();
    }

    /// <summary>Nach An- und Abmeldung und nach dem Umschalten in den Einstellungen.</summary>
    /// <param name="allowsControl">Andere Geräte dürfen diese App steuern.</param>
    public void Open(JellyfinClient? client, bool allowsControl)
    {
        var changed = !ReferenceEquals(client, _client);
        if (changed)
        {
            _session++;
            (_isAsking, Devices, Failure) = (false, null, null);
            Release();
        }
        _socket?.Dispose();
        (_client, _socket) = (client, null);
        if (changed) Changed?.Invoke();
        if (client is null) return;
        var socket = _socket = new ServerSocket(client);
        var isFirst = true;
        socket.Connected += () => Dispatcher.UIThread.Post(async () =>
        {
            if (_socket != socket) return;
            if (!isFirst) _party.Reconnected();
            isFirst = false;
            if (!allowsControl) return;
            try { await client.ReportCapabilities(JellyfinClient.RemoteCommands.Where(command => !command.StartsWith("Move", StringComparison.Ordinal) && command != "Select")); }
            catch (Exception error) when (error is JellyfinException or OperationCanceledException) { }
        });
        socket.Received += (type, data) => Dispatcher.UIThread.Post(() => { if (_socket == socket) Receive(type, data, allowsControl); });
    }

    private void Receive(string type, JsonNode? data, bool allowsControl)
    {
        if (type.StartsWith("SyncPlay", StringComparison.Ordinal)) _party.Receive(type, data);
        else if (allowsControl && RemoteOrder.Read(type, data) is { } order) Ordered?.Invoke(order);
    }

    // Andere Geräte steuern

    public async Task Look()
    {
        if (_client is not { } client || _isAsking) return;
        _isAsking = true;
        var (session, selection) = (_session, _selection);
        try
        {
            var found = await client.Devices();
            if (session != _session) return;
            Devices = found;
            // Dass die Liste kommt, heißt nicht, dass der Befehl von eben ankam. Seine Meldung bleibt kurz stehen.
            if (DateTime.UtcNow - _failedAt > TimeSpan.FromSeconds(6)) Failure = null;
            if (selection == _selection && Target is { } target)
            {
                // Startet die App dort neu, bekommt sie eine andere Sitzung, bleibt aber dasselbe Gerät.
                var fresh = target.FindIn(found);
                _missing = fresh is null ? _missing + 1 : 0;
                if (fresh is not null)
                {
                    Take(fresh);
                    _ = Ask(client, fresh);
                }
                else if (_missing >= 4) Release();
            }
        }
        catch (Exception error) { if (session == _session) Failure = Formats.ErrorText(error); }
        finally
        {
            if (session == _session)
            {
                _isAsking = false;
                Changed?.Invoke();
            }
        }
    }

    private void Take(RemoteDevice device)
    {
        // Der Server kennt nur die zuletzt gemeldete Stelle. Bis zur nächsten Meldung zählt die App selbst weiter.
        if (Target is null || device.NowPlayingItem?.Id != Target.NowPlayingItem?.Id || Math.Abs(device.Seconds - Target.Seconds) > 0.01 || device.IsPaused != Target.IsPaused) _known = (device.Seconds, Environment.TickCount64);
        if (Target?.FindIn([device]) is null || device.NowPlayingItem?.Id != Target.NowPlayingItem?.Id) Report = null;
        Target = device;
    }

    /// <summary>Stelle auf dem anderen Gerät, zwischen den Meldungen weitergezählt.</summary>
    public double Position => Target is not { } target ? 0 : target.IsPaused ? _known.Seconds
        : Math.Min(_known.Seconds + (Environment.TickCount64 - _known.At) / 1000d, target.NowPlayingItem?.RuntimeSeconds ?? double.MaxValue);

    public void Choose(RemoteDevice device)
    {
        _selection++;
        (Target, _missing, Failure) = (null, 0, null);
        Take(device);
        _watch.Start();
        Changed?.Invoke();
    }

    public void Release()
    {
        _watch.Stop();
        _selection++;
        if (Target is null) return;
        (Target, Failure, Report) = (null, null, null);
        Changed?.Invoke();
    }

    public async void Do(Func<JellyfinClient, RemoteDevice, Task> action)
    {
        if (_client is not { } client || Target is not { } target) return;
        var (session, selection) = (_session, _selection);
        try { await action(client, target); }
        catch (Exception error)
        {
            if (session == _session && selection == _selection)
            {
                (Failure, _failedAt) = (Formats.ErrorText(error), DateTime.UtcNow);
                Changed?.Invoke();
            }
        }
        // Das Gerät braucht einen Moment, bis es seinen neuen Stand gemeldet hat.
        await Task.Delay(500);
        (_askedAt, _hurriesUntil) = (0, Environment.TickCount64 + 9000);
        if (session == _session && selection == _selection) await Look();
    }

    /// <summary>
    /// Sucht mit <paramref name="find"/> einen Titel und spielt ihn auf dem Gerät ab. Das Suchen dauert einen Moment. Wer inzwischen ein anderes Gerät oder einen
    /// anderen Titel wählt, meint diesen nicht mehr.
    /// </summary>
    /// <param name="done">Was gefunden wurde und wo es läuft, oder warum es nicht ging. Bleibt bei überholten Aufträgen aus.</param>
    /// <param name="play">Wie der Titel startet. null: ohne Rückfrage.</param>
    public async Task Pick(Func<Task<JellyfinItem?>> find, Action<JellyfinItem?, string?> done, Action<JellyfinItem>? play = null)
    {
        if (Target is null) return;
        var (selection, pick) = (_selection, ++_picks);
        JellyfinItem? found = null;
        string? failure = null;
        try { found = await find(); }
        catch (Exception error) { failure = Formats.ErrorText(error); }
        if (selection != _selection || pick != _picks) return;
        if (found is not null && play is not null) play(found);
        else if (found is not null) Play(found, found.ResumeSeconds);
        done(found, failure);
    }

    public void Play(JellyfinItem item, double startSeconds, string? version = null) => Do((client, device) => client.PlayOn(device, item.Id, startSeconds, version));

    public void Seek(double seconds)
    {
        _known = (seconds, Environment.TickCount64);
        Do((client, device) => client.Steer(device, "Seek", seconds));
    }
}
