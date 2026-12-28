using System.Buffers.Binary;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PluuuPlayer.Trackers;

/// <summary>Was Discord unter dem Namen der App zeigt.</summary>
/// <param name="Title">Steht auch in der Mitgliederliste: „Schaut Nordlicht". null: dort steht der Name der App.</param>
/// <param name="ImageUrl">Öffentliche Adresse eines Bildes. Ohne sie zeigt Discord das Symbol der App.</param>
public sealed record DiscordActivity(
    string? Title, string? Subtitle = null, DateTimeOffset? Start = null, DateTimeOffset? End = null, string? ImageUrl = null)
{
    /// <summary>Discord zählt die Zeit selbst weiter. Beim Pausieren fällt sie deshalb weg.</summary>
    public static DiscordActivity Playing(
        string title, string? subtitle, double position, double duration, double speed, bool isPaused, DateTimeOffset now, string? imageUrl = null)
    {
        if (isPaused) return new(title, subtitle is null ? "Pausiert" : $"Pausiert · {subtitle}", ImageUrl: imageUrl);
        var start = now - TimeSpan.FromSeconds(position / speed);
        return new(title, subtitle, start, duration > position ? start + TimeSpan.FromSeconds(duration / speed) : null, imageUrl);
    }

    /// <summary>Kleine Abweichungen der Uhr sind keine Änderung. Sonst ginge jede Sekunde eine Meldung hinaus.</summary>
    public bool LooksLike(DiscordActivity? other) =>
        other is not null && this with { Start = null, End = null } == other with { Start = null, End = null } && IsNear(Start, other.Start) && IsNear(End, other.End);

    private static bool IsNear(DateTimeOffset? one, DateTimeOffset? other) =>
        one is { } a && other is { } b ? (a - b).Duration() < TimeSpan.FromSeconds(3) : one is null && other is null;

    internal JsonObject Json()
    {
        // 3: „Schaut …". Die zweite Angabe wählt, was in der Mitgliederliste steht: 0 den Namen der App, 2 den Titel.
        var json = new JsonObject { ["type"] = 3, ["status_display_type"] = Title is null ? 0 : 2 };
        if (Title is not null) json["details"] = Fit(Title);
        if (Subtitle is not null) json["state"] = Fit(Subtitle);
        if (Start is { } start)
        {
            var times = new JsonObject { ["start"] = start.ToUnixTimeMilliseconds() };
            if (End is { } end) times["end"] = end.ToUnixTimeMilliseconds();
            json["timestamps"] = times;
        }
        if (ImageUrl is not null)
        {
            json["assets"] = new JsonObject { ["large_image"] = ImageUrl };
            if (Title is not null) json["assets"]!["large_text"] = Fit(Title);
        }
        return json;
    }

    /// <summary>Discord nimmt nur Texte mit 2 bis 128 Zeichen an.</summary>
    internal static string Fit(string text)
    {
        if (text.Length < 2) return text.PadRight(2, '\u200B');
        if (text.Length <= 128) return text;
        // Kein Emoji in der Mitte zerschneiden.
        return text[..(char.IsHighSurrogate(text[126]) ? 126 : 127)] + "…";
    }
}

public enum DiscordState { Searching, Connected, Rejected }

/// <summary>
/// Verbindung zum Discord-Programm auf demselben PC, über dessen lokale Leitung „discord-ipc-0" bis „-9". Dafür braucht es weder
/// eine Anmeldung noch das Internet. Reißt sie ab oder startet Discord erst später, verbindet sich die App von selbst neu.
/// </summary>
public sealed class DiscordLink : IDisposable
{
    private enum Operation { Handshake, Frame, Close, Ping, Pong }

    private sealed class RejectedException : Exception;

    private const int InvalidClientId = 4000;

    private readonly string _clientId, _pipe;
    private readonly TimeSpan _pause, _retry;
    private readonly CancellationTokenSource _end = new();
    private readonly SemaphoreSlim _changed = new(0), _writing = new(1);
    private volatile DiscordActivity? _wanted;

    public DiscordState State { get; private set; }
    /// <summary>Kommt nicht auf dem Thread der Oberfläche.</summary>
    public event Action? StateChanged;

    /// <param name="pause">Discord erlaubt fünf Änderungen in 20 Sekunden. Dazwischen zählt nur die neueste.</param>
    public DiscordLink(string clientId, string pipe = "discord-ipc-", TimeSpan? pause = null, TimeSpan? retry = null)
    {
        (_clientId, _pipe) = (clientId, pipe);
        (_pause, _retry) = (pause ?? TimeSpan.FromSeconds(4), retry ?? TimeSpan.FromSeconds(15));
        Ended = Task.Run(() => Run(_end.Token));
    }

    public Task Ended { get; }

    /// <summary>null nimmt die Anzeige weg.</summary>
    public void Show(DiscordActivity? activity)
    {
        _wanted = activity;
        _changed.Release();
    }

    /// <summary>Nimmt die Anzeige weg und trennt die Verbindung.</summary>
    public void Dispose() => _end.Cancel();

    private void Report(DiscordState state)
    {
        if (State == state) return;
        State = state;
        StateChanged?.Invoke();
    }

    private async Task Run(CancellationToken cancel)
    {
        try
        {
            while (true)
            {
                var wait = _retry;
                try
                {
                    await using var pipe = await Connect(cancel);
                    if (pipe is not null) await Talk(pipe, cancel);
                    Report(DiscordState.Searching);
                }
                catch (RejectedException)
                {
                    Report(DiscordState.Rejected);
                    wait *= 4;
                }
                catch (Exception error) when (error is IOException or JsonException or InvalidOperationException or UnauthorizedAccessException or TimeoutException)
                {
                    Report(DiscordState.Searching);
                }
                await Task.Delay(wait, cancel);
            }
        }
        catch (OperationCanceledException) { }
    }

    /// <summary>Laufen mehrere Fassungen von Discord, hat jede ihre eigene Nummer. Die erste, die antwortet, gilt.</summary>
    private async Task<NamedPipeClientStream?> Connect(CancellationToken cancel)
    {
        for (var number = 0; number < 10; number++)
        {
            var pipe = new NamedPipeClientStream(".", _pipe + number, PipeDirection.InOut, PipeOptions.Asynchronous);
            try
            {
                await pipe.ConnectAsync(50, cancel);
                return pipe;
            }
            catch (Exception error)
            {
                await pipe.DisposeAsync();
                if (error is not (TimeoutException or IOException or UnauthorizedAccessException)) throw;
            }
        }
        return null;
    }

    private async Task Talk(NamedPipeClientStream pipe, CancellationToken cancel)
    {
        await Write(pipe, Operation.Handshake, new JsonObject { ["v"] = 1, ["client_id"] = _clientId }, cancel);
        var (operation, answer) = await Read(pipe, cancel).WaitAsync(TimeSpan.FromSeconds(20), cancel);
        if (operation == Operation.Close) throw (int?)answer?["code"] == InvalidClientId ? new RejectedException() : new IOException();
        Report(DiscordState.Connected);

        using var session = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        Task listening = Listen(pipe, session.Token), sending = Send(pipe, session.Token);
        await Task.WhenAny(listening, sending);
        session.Cancel();
        try { await Task.WhenAll(listening, sending); }
        // Discord hat sich ordentlich verabschiedet, zum Beispiel beim Beenden.
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { }
        finally
        {
            // Beim Ausschalten sofort verschwinden, nicht erst, wenn Discord das Ende der Verbindung bemerkt.
            if (cancel.IsCancellationRequested)
            {
                using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(1));
                try { await Write(pipe, Operation.Frame, Command(null), limit.Token); }
                catch (Exception error) when (error is IOException or OperationCanceledException or InvalidOperationException) { }
            }
        }
    }

    private async Task Send(NamedPipeClientStream pipe, CancellationToken cancel)
    {
        DiscordActivity? shown = null;
        while (true)
        {
            var wanted = _wanted;
            if (wanted == shown)
            {
                await _changed.WaitAsync(cancel);
                continue;
            }
            await Write(pipe, Operation.Frame, Command(wanted), cancel);
            shown = wanted;
            await Task.Delay(_pause, cancel);
        }
    }

    private async Task Listen(NamedPipeClientStream pipe, CancellationToken cancel)
    {
        while (true)
        {
            var (operation, message) = await Read(pipe, cancel);
            if (operation == Operation.Close) return;
            if (operation == Operation.Ping) await Write(pipe, Operation.Pong, message as JsonObject ?? [], cancel);
        }
    }

    internal static JsonObject Command(DiscordActivity? activity) => new()
    {
        ["cmd"] = "SET_ACTIVITY",
        ["args"] = new JsonObject { ["pid"] = Environment.ProcessId, ["activity"] = activity?.Json() },
        ["nonce"] = Guid.NewGuid().ToString(),
    };

    // Jede Nachricht: Art und Länge als Zahlen mit je vier Bytes, danach JSON.

    private async Task Write(NamedPipeClientStream pipe, Operation operation, JsonObject message, CancellationToken cancel)
    {
        var text = Encoding.UTF8.GetBytes(message.ToJsonString());
        var frame = new byte[8 + text.Length];
        BinaryPrimitives.WriteInt32LittleEndian(frame, (int)operation);
        BinaryPrimitives.WriteInt32LittleEndian(frame.AsSpan(4), text.Length);
        text.CopyTo(frame, 8);
        await _writing.WaitAsync(cancel);
        try { await pipe.WriteAsync(frame, cancel); }
        finally { _writing.Release(); }
    }

    private static async Task<(Operation Operation, JsonNode? Message)> Read(NamedPipeClientStream pipe, CancellationToken cancel)
    {
        var header = new byte[8];
        await pipe.ReadExactlyAsync(header, cancel);
        var length = BinaryPrimitives.ReadInt32LittleEndian(header.AsSpan(4));
        if (length is < 0 or > 1 << 20) throw new IOException("Unerwartete Nachricht");
        var text = new byte[length];
        await pipe.ReadExactlyAsync(text, cancel);
        return ((Operation)BinaryPrimitives.ReadInt32LittleEndian(header), length == 0 ? null : JsonNode.Parse(text));
    }
}
