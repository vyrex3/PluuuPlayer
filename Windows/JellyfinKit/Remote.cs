using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Ein anderes Gerät, das gerade am selben Server angemeldet ist und sich steuern lässt.</summary>
public sealed record RemoteDevice
{
    public sealed record State
    {
        public long? PositionTicks { get; init; }
        public bool? IsPaused { get; init; }
        public bool? IsMuted { get; init; }
        public bool? CanSeek { get; init; }
        public int? VolumeLevel { get; init; }
        /// <summary>Welche Fassung des Titels dort läuft.</summary>
        public string? MediaSourceId { get; init; }
        public int? AudioStreamIndex { get; init; }
        public int? SubtitleStreamIndex { get; init; }
        public string? PlayMethod { get; init; }
    }

    /// <summary>Was der Server für das Gerät gerade umwandelt.</summary>
    public sealed record Transcoding
    {
        public string? AudioCodec { get; init; }
        public string? VideoCodec { get; init; }
        public bool? IsVideoDirect { get; init; }
        public bool? IsAudioDirect { get; init; }
    }

    public required string Id { get; init; }
    public string? DeviceId { get; init; }
    public string? DeviceName { get; init; }
    public string? Client { get; init; }
    public string? ApplicationVersion { get; init; }
    public string? UserName { get; init; }
    public bool? SupportsRemoteControl { get; init; }
    public List<string>? SupportedCommands { get; init; }
    public JellyfinItem? NowPlayingItem { get; init; }
    public State? PlayState { get; init; }
    public Transcoding? TranscodingInfo { get; init; }

    [JsonIgnore] public string Name => DeviceName is { Length: > 0 } name ? name : Client ?? "Gerät";
    /// <summary>Pluuu Player versteht mehr als andere Apps, zum Beispiel eine andere Tonausgabe.</summary>
    [JsonIgnore] public bool IsPluuu => Client?.StartsWith("Pluuu", StringComparison.Ordinal) == true;
    /// <summary>Erzählt auf Nachfrage selbst, was dort läuft.</summary>
    [JsonIgnore] public bool Reports => IsPluuu && IsAtLeast(ApplicationVersion, RemoteReport.Since);
    [JsonIgnore] public bool IsPaused => PlayState?.IsPaused == true;
    [JsonIgnore] public double Seconds => Ticks.Seconds(PlayState?.PositionTicks ?? 0);
    public bool Can(string command) => SupportedCommands?.Contains(command) == true;

    /// <summary>„0.9.10“ ist neuer als „0.9.9“.</summary>
    internal static bool IsAtLeast(string? version, string wanted)
    {
        if (version is null) return false;
        static int[] Parts(string text) => text.Split('.').Select(part => int.TryParse(string.Concat(part.TakeWhile(char.IsAsciiDigit)), out var number) ? number : 0).ToArray();
        var (own, needed) = (Parts(version), Parts(wanted));
        for (var index = 0; index < Math.Max(own.Length, needed.Length); index++)
            if (own.ElementAtOrDefault(index) - needed.ElementAtOrDefault(index) is not 0 and var difference) return difference > 0;
        return true;
    }

    /// <summary>Fehlt die Gerätekennung, darf nur die Sitzungskennung passen.</summary>
    public RemoteDevice? FindIn(IEnumerable<RemoteDevice> devices) =>
        devices.FirstOrDefault(device => device.Id == Id) ??
        (string.IsNullOrWhiteSpace(DeviceId) ? null : devices.FirstOrDefault(device => device.DeviceId == DeviceId));
}

/// <summary>Was ein anderes Gerät von dieser App möchte.</summary>
public abstract record RemoteOrder
{
    public sealed record Play(IReadOnlyList<string> ItemIds, double? StartSeconds, string? MediaSourceId, int StartIndex) : RemoteOrder;
    public sealed record Playstate(string Command, double? Seconds) : RemoteOrder;
    public sealed record General(string Name, IReadOnlyDictionary<string, string> Arguments) : RemoteOrder;

    /// <returns>null für alles, was keine Bitte an den Player ist.</returns>
    public static RemoteOrder? Read(string type, JsonNode? data)
    {
        try
        {
            return type switch
            {
                "Play" when Texts(data?["ItemIds"]) is { Count: > 0 } ids => new Play(ids, Seconds(data, "StartPositionTicks"), data?["MediaSourceId"]?.GetValue<string?>(), data?["StartIndex"]?.GetValue<int?>() ?? 0),
                "Playstate" when data?["Command"]?.GetValue<string?>() is { } command => new Playstate(command, Seconds(data, "SeekPositionTicks")),
                "GeneralCommand" when data?["Name"]?.GetValue<string?>() is { } name => new General(name,
                    (data["Arguments"] as JsonObject)?.Where(entry => entry.Value is JsonValue).ToDictionary(entry => entry.Key, entry => entry.Value!.ToString(), StringComparer.OrdinalIgnoreCase) ?? []),
                _ => null,
            };
        }
        catch (Exception error) when (error is InvalidOperationException or FormatException or ArgumentException) { return null; }

        static List<string> Texts(JsonNode? list) => (list as JsonArray ?? []).Select(entry => entry?.GetValue<string?>()).OfType<string>().ToList();
        static double? Seconds(JsonNode? node, string name) => node?[name]?.GetValue<long?>() is { } ticks ? Ticks.Seconds(ticks) : null;
    }
}

/// <summary>Andere Geräte steuern und sich selbst steuern lassen. Alles läuft über den eigenen Server.</summary>
public sealed partial class JellyfinClient
{
    /// <summary>Befehle, die diese App versteht.</summary>
    public static readonly string[] RemoteCommands =
    [
        "MoveUp", "MoveDown", "MoveLeft", "MoveRight", "Select", "Back", "GoHome", "GoToSearch", "GoToSettings", "VolumeUp", "VolumeDown", "Mute", "Unmute", "ToggleMute", "SetVolume",
        "SetAudioStreamIndex", "SetSubtitleStreamIndex", "ToggleFullscreen", "DisplayMessage", "ChannelUp", "ChannelDown", "PlayState", "PlayNext", "Play",
    ];

    /// <summary>Meldet dem Server, dass sich diese App steuern lässt. Gilt, solange die Verbindung des <see cref="ServerSocket"/> steht.</summary>
    public Task ReportCapabilities(IEnumerable<string>? commands = null) => SendWithoutResult(HttpMethod.Post, "/Sessions/Capabilities/Full", body: new
    {
        PlayableMediaTypes = new[] { "Video", "Audio" }, SupportedCommands = commands ?? RemoteCommands, SupportsMediaControl = true, SupportsPersistentIdentifier = true,
    });

    /// <summary>Geräte, die dieser Benutzer steuern darf, ohne dieses hier. Was gerade spielt, steht vorn.</summary>
    public async Task<List<RemoteDevice>> Devices() =>
        [.. (await Send<List<RemoteDevice>>(HttpMethod.Get, "/Sessions", [("controllableByUserId", Credentials?.UserId), ("activeWithinSeconds", "960")]))
            .Where(device => device.SupportsRemoteControl == true && device.DeviceId != Info.DeviceId)
            .OrderBy(device => device.NowPlayingItem is null).ThenBy(device => device.Name, StringComparer.CurrentCultureIgnoreCase)];

    public Task PlayOn(RemoteDevice device, string itemId, double startSeconds = 0, string? mediaSourceId = null) => SendWithoutResult(HttpMethod.Post, $"/Sessions/{device.Id}/Playing",
        [("playCommand", "PlayNow"), ("itemIds", itemId), ("startPositionTicks", startSeconds > 0 ? $"{Ticks.From(startSeconds)}" : null), ("mediaSourceId", mediaSourceId)]);

    /// <param name="command">"PlayPause", "Pause", "Unpause", "Stop", "Seek", "NextTrack" …</param>
    public Task Steer(RemoteDevice device, string command, double? seconds = null) =>
        SendWithoutResult(HttpMethod.Post, $"/Sessions/{device.Id}/Playing/{command}", [("seekPositionTicks", seconds is { } time ? $"{Ticks.From(time)}" : null)]);

    public Task Command(RemoteDevice device, string name, params (string Name, string Value)[] arguments) =>
        SendWithoutResult(HttpMethod.Post, $"/Sessions/{device.Id}/Command", body: new { Name = name, Arguments = arguments.ToDictionary(entry => entry.Name, entry => entry.Value) });

    internal Uri SocketUrl => new(Url("/socket", [("deviceId", Info.DeviceId)]) is var url && url.StartsWith("https", StringComparison.OrdinalIgnoreCase) ? "wss" + url[5..] : "ws" + url[4..]);
}

/// <summary>
/// Dauerhafte Leitung zum Server. Über sie kommen Befehle anderer Geräte und die Absprachen der Watch Party. Reißt sie ab, baut sie sich von selbst neu auf.
/// </summary>
public sealed class ServerSocket : IDisposable
{
    private readonly JellyfinClient _client;
    private readonly CancellationTokenSource _end = new();

    /// <summary>Art und Inhalt einer Nachricht. Kommt nicht auf dem Thread der Oberfläche.</summary>
    public event Action<string, JsonNode?>? Received;
    /// <summary>Die Leitung steht, auch nach einem Abriss wieder.</summary>
    public event Action? Connected;
    public bool IsConnected { get; private set; }

    public ServerSocket(JellyfinClient client)
    {
        _client = client;
        Ended = Task.Run(() => Run(_end.Token));
    }

    public Task Ended { get; }

    public void Dispose() => _end.Cancel();

    private async Task Run(CancellationToken cancel)
    {
        var failures = 0;
        while (!cancel.IsCancellationRequested)
        {
            try
            {
                using var socket = new ClientWebSocket();
                socket.Options.SetRequestHeader("Authorization", _client.AuthorizationHeader);
                using (var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel))
                {
                    limit.CancelAfter(TimeSpan.FromSeconds(15));
                    await socket.ConnectAsync(_client.SocketUrl, limit.Token);
                }
                failures = 0;
                IsConnected = true;
                Connected?.Invoke();
                await Listen(socket, cancel);
            }
            catch (Exception error) when (error is WebSocketException or IOException or OperationCanceledException or InvalidOperationException or HttpRequestException) { }
            IsConnected = false;
            // Erst schnell, dann immer seltener, höchstens jede Minute.
            try { await Task.Delay(Pause(failures++), cancel); }
            catch (OperationCanceledException) { return; }
        }
    }

    internal static TimeSpan Pause(int failures) => TimeSpan.FromSeconds(Math.Min(2 * Math.Pow(2, Math.Min(failures, 6)), 60));

    private async Task Listen(ClientWebSocket socket, CancellationToken cancel)
    {
        using var session = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        Task? alive = null;
        var buffer = new byte[16 * 1024];
        using var message = new MemoryStream();
        try
        {
            while (true)
            {
                var part = await socket.ReceiveAsync(buffer, session.Token);
                if (part.MessageType == WebSocketMessageType.Close) return;
                message.Write(buffer, 0, part.Count);
                if (!part.EndOfMessage) continue;
                var text = Encoding.UTF8.GetString(message.GetBuffer(), 0, (int)message.Length);
                message.SetLength(0);
                if (Read(text) is not var (type, data)) continue;
                if (type == "ForceKeepAlive") alive ??= StayAlive(socket, data is JsonValue value && value.TryGetValue<int>(out var seconds) ? seconds : 60, session.Token);
                else if (type != "KeepAlive") Received?.Invoke(type, data);
            }
        }
        finally
        {
            session.Cancel();
            if (alive is not null) await alive;
        }
    }

    internal static (string Type, JsonNode? Data)? Read(string text)
    {
        try { return JsonNode.Parse(text) is JsonObject message && message["MessageType"]?.GetValue<string?>() is { } type ? (type, message["Data"]) : null; }
        catch (Exception error) when (error is JsonException or InvalidOperationException) { return null; }
    }

    /// <summary>Der Server trennt, wer sich eine Weile nicht meldet.</summary>
    private static async Task StayAlive(ClientWebSocket socket, int seconds, CancellationToken cancel)
    {
        var text = Encoding.UTF8.GetBytes("""{"MessageType":"KeepAlive"}""");
        try
        {
            while (true)
            {
                await socket.SendAsync(text, WebSocketMessageType.Text, true, cancel);
                await Task.Delay(TimeSpan.FromSeconds(Math.Max(seconds / 2, 5)), cancel);
            }
        }
        catch (Exception error) when (error is WebSocketException or OperationCanceledException or InvalidOperationException or IOException) { }
    }
}
