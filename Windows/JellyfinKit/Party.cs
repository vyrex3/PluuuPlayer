using System.Text.Json.Nodes;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Eine Watch Party. Auf dem Server ist das eine Gruppe von „SyncPlay", der Code steht in ihrem Namen.</summary>
public sealed record PartyGroup(string GroupId, string? GroupName, string? State, List<string>? Participants);

/// <summary>Kurzer Code, mit dem Freunde beitreten.</summary>
public static class PartyCode
{
    // Ohne Zeichen, die sich leicht verwechseln lassen, wie 0 und O oder 1 und I.
    private const string Letters = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";
    private const string Prefix = "Pluuu ";
    public const int Length = 5;

    public static string New(Random random) => string.Concat(Enumerable.Range(0, Length).Select(_ => Letters[random.Next(Letters.Length)]));

    /// <summary>Eingabe ohne Leerzeichen und Striche, in Großbuchstaben.</summary>
    public static string Clean(string input) => string.Concat(input.ToUpperInvariant().Where(char.IsAsciiLetterOrDigit).Select(letter => letter switch { 'O' or '0' => 'Q', 'I' or '1' => 'L', _ => letter }));

    public static string GroupName(string code) => Prefix + code;
    public static string? Of(PartyGroup group) => group.GroupName is { } name && name.StartsWith(Prefix, StringComparison.Ordinal) && name.Length == Prefix.Length + Length ? name[Prefix.Length..] : null;
    public static PartyGroup? Find(IEnumerable<PartyGroup> groups, string code) => groups.FirstOrDefault(group => Of(group) is { } own && Clean(own) == Clean(code));
}

public enum PartyAction { Unpause, Pause, Seek, Stop }

/// <summary>Befehl an alle: zu diesem Zeitpunkt an dieser Stelle weiterspielen, anhalten oder springen.</summary>
public sealed record PartyCommand(PartyAction Action, string PlaylistItemId, DateTimeOffset When, double Seconds, DateTimeOffset EmittedAt)
{
    public static PartyCommand? Read(JsonNode? data)
    {
        try
        {
            if (!Enum.TryParse<PartyAction>(data?["Command"]?.GetValue<string?>(), out var action) || Moments.Read(data!["When"]?.GetValue<string?>()) is not { } when) return null;
            return new PartyCommand(action, PartyIds.Plain(data["PlaylistItemId"]?.GetValue<string?>()), when, Ticks.Seconds(data["PositionTicks"]?.GetValue<long?>() ?? 0),
                Moments.Read(data["EmittedAt"]?.GetValue<string?>()) ?? when);
        }
        catch (Exception error) when (error is InvalidOperationException or FormatException) { return null; }
    }
}

/// <summary>Was die Gruppe schaut.</summary>
public sealed record PartyQueue(string Reason, DateTimeOffset? LastUpdate, IReadOnlyList<PartyQueue.Entry> Playlist, int Index, double StartSeconds, bool IsPlaying)
{
    public sealed record Entry(string ItemId, string PlaylistItemId);

    public Entry? Current => Index >= 0 && Index < Playlist.Count ? Playlist[Index] : null;
}

/// <summary>Neuigkeiten aus der Gruppe.</summary>
public abstract record PartyNews
{
    public sealed record Joined(PartyGroup Group) : PartyNews;
    public sealed record Left : PartyNews;
    public sealed record Gone(string Reason) : PartyNews;
    public sealed record UserJoined(string Name) : PartyNews;
    public sealed record UserLeft(string Name) : PartyNews;
    public sealed record StateChanged(string State, string Reason) : PartyNews;
    public sealed record QueueChanged(PartyQueue Queue) : PartyNews;

    public static PartyNews? Read(JsonNode? message)
    {
        try
        {
            var data = message?["Data"];
            return message?["Type"]?.GetValue<string?>() switch
            {
                "GroupJoined" => new Joined(PartyIds.Group(data) ?? new PartyGroup(PartyIds.Plain(message["GroupId"]?.GetValue<string?>()), null, null, null)),
                "GroupLeft" or "NotInGroup" => new Left(),
                "GroupDoesNotExist" => new Gone("Diese Watch Party gibt es nicht mehr."),
                "LibraryAccessDenied" => new Gone("Dein Benutzer darf diesen Titel auf dem Server nicht sehen."),
                "CreateGroupDenied" or "JoinGroupDenied" => new Gone("Dein Benutzer darf auf diesem Server keine Watch Party machen. Der Verwalter kann es freischalten."),
                "UserJoined" => new UserJoined(data?.GetValue<string?>() ?? "Jemand"),
                "UserLeft" => new UserLeft(data?.GetValue<string?>() ?? "Jemand"),
                "StateUpdate" => new StateChanged(data?["State"]?.GetValue<string?>() ?? "", data?["Reason"]?.GetValue<string?>() ?? ""),
                "PlayQueue" when data is not null => new QueueChanged(new PartyQueue(data["Reason"]?.GetValue<string?>() ?? "", Moments.Read(data["LastUpdate"]?.GetValue<string?>()),
                    [.. (data["Playlist"] as JsonArray ?? []).Select(entry => new PartyQueue.Entry(PartyIds.Plain(entry?["ItemId"]?.GetValue<string?>()), PartyIds.Plain(entry?["PlaylistItemId"]?.GetValue<string?>())))],
                    data["PlayingItemIndex"]?.GetValue<int?>() ?? -1, Ticks.Seconds(data["StartPositionTicks"]?.GetValue<long?>() ?? 0), data["IsPlaying"]?.GetValue<bool?>() == true)),
                _ => null,
            };
        }
        catch (Exception error) when (error is InvalidOperationException or FormatException) { return null; }
    }
}

internal static class PartyIds
{
    /// <summary>Kennungen kommen mal mit, mal ohne Striche.</summary>
    public static string Plain(string? id) => (id ?? "").Replace("-", "").ToLowerInvariant();

    public static PartyGroup? Group(JsonNode? data) => data is not JsonObject || data["GroupId"]?.GetValue<string?>() is not { } id ? null
        : new PartyGroup(Plain(id), data["GroupName"]?.GetValue<string?>(), data["State"]?.GetValue<string?>(), [.. (data["Participants"] as JsonArray ?? []).Select(name => name?.GetValue<string?>()).OfType<string>()]);
}

/// <summary>
/// Gleicht die eigene Uhr mit der des Servers ab, so wie es Uhren im Internet tun. Von den letzten Messungen gilt die mit dem kürzesten Weg, denn die ist am genauesten.
/// </summary>
public sealed class PartyClock
{
    private const int Kept = 8;
    private readonly Queue<(TimeSpan Offset, TimeSpan Way)> _measured = new();

    /// <param name="sent">Eigene Uhr beim Fragen, <paramref name="received"/>: beim Eintreffen der Antwort.</param>
    public void Add(DateTimeOffset sent, DateTimeOffset serverReceived, DateTimeOffset serverSent, DateTimeOffset received)
    {
        _measured.Enqueue((((serverReceived - sent) + (serverSent - received)) / 2, (received - sent) - (serverSent - serverReceived)));
        while (_measured.Count > Kept) _measured.Dequeue();
    }

    public bool IsSet => _measured.Count > 0;
    /// <summary>So weit geht die Uhr des Servers vor.</summary>
    public TimeSpan Offset => IsSet ? _measured.MinBy(entry => entry.Way).Offset : TimeSpan.Zero;
    /// <summary>Einfacher Weg zum Server.</summary>
    public TimeSpan Ping => IsSet ? _measured.Min(entry => entry.Way) / 2 : TimeSpan.Zero;

    public DateTimeOffset ToServer(DateTimeOffset local) => local + Offset;
    public DateTimeOffset ToLocal(DateTimeOffset server) => server - Offset;
}

/// <summary>Was zu tun ist, damit alle dieselbe Stelle sehen.</summary>
public abstract record PartyStep
{
    public sealed record Stay : PartyStep;
    /// <summary>Unmerklich schneller oder langsamer laufen, bis es wieder passt.</summary>
    public sealed record Pace(double Speed) : PartyStep;
    public sealed record Jump(double Seconds) : PartyStep;

    /// <summary>Kleinste Abweichung, die beim gemeinsamen Schauen auffällt.</summary>
    private const double Close = 0.12, Far = 2.5;

    /// <param name="position">Wo der eigene Player steht.</param>
    /// <param name="wanted">Wo er stehen müsste.</param>
    /// <param name="isPaced">Er läuft gerade schon schneller oder langsamer. Dann darf er es ganz ausgleichen.</param>
    public static PartyStep For(double position, double wanted, bool isPaced)
    {
        var late = wanted - position;
        if (Math.Abs(late) >= Far) return new Jump(wanted);
        if (Math.Abs(late) < (isPaced ? Close / 3 : Close)) return new Stay();
        // In etwa fünf Sekunden ausgeglichen, nie mehr als acht Prozent. Das hört niemand.
        return new Pace(1 + Math.Clamp(late / 5, -0.08, 0.08));
    }
}

/// <summary>Gemeinsam schauen. Der Server sorgt dafür, dass alle zugleich starten, anhalten und springen.</summary>
public sealed partial class JellyfinClient
{
    private sealed record ServerTime(string? RequestReceptionTime, string? ResponseTransmissionTime);

    public Task<List<PartyGroup>> Parties() => Send<List<PartyGroup>>(HttpMethod.Get, "/SyncPlay/List");

    /// <summary>Eröffnet eine Party. Ob es geklappt hat, meldet der Server über die <see cref="ServerSocket"/>-Leitung, ältere sagen es nur dort.</summary>
    public Task StartParty(string code) => SendWithoutResult(HttpMethod.Post, "/SyncPlay/New", body: new { GroupName = PartyCode.GroupName(code) });
    public Task JoinParty(string groupId) => SendWithoutResult(HttpMethod.Post, "/SyncPlay/Join", body: new { GroupId = groupId });
    public Task LeaveParty() => SendWithoutResult(HttpMethod.Post, "/SyncPlay/Leave");

    /// <summary>Alle schauen ab jetzt diese Titel, beginnend mit dem ersten.</summary>
    public Task SetPartyQueue(IReadOnlyList<string> itemIds, double startSeconds) => SendWithoutResult(HttpMethod.Post, "/SyncPlay/SetNewQueue",
        body: new { PlayingQueue = itemIds, PlayingItemPosition = 0, StartPositionTicks = Ticks.From(startSeconds) });

    public Task PartyNext(string playlistItemId) => SendWithoutResult(HttpMethod.Post, "/SyncPlay/NextItem", body: new { PlaylistItemId = playlistItemId });
    /// <summary>Die Gruppe wartet nicht mehr auf dieses Gerät.</summary>
    public Task PartyIgnoresMe(bool isIgnored) => SendWithoutResult(HttpMethod.Post, "/SyncPlay/SetIgnoreWait", body: new { IgnoreWait = isIgnored });
    public Task PartyPause() => SendWithoutResult(HttpMethod.Post, "/SyncPlay/Pause");
    public Task PartyUnpause() => SendWithoutResult(HttpMethod.Post, "/SyncPlay/Unpause");
    public Task PartySeek(double seconds) => SendWithoutResult(HttpMethod.Post, "/SyncPlay/Seek", body: new { PositionTicks = Ticks.From(seconds) });

    /// <summary>„Bei mir hängt es" oder „Ich bin so weit". Der Server hält die anderen so lange an.</summary>
    public Task ReportParty(bool isReady, DateTimeOffset serverTime, double seconds, bool isPlaying, string playlistItemId) => SendWithoutResult(HttpMethod.Post, isReady ? "/SyncPlay/Ready" : "/SyncPlay/Buffering",
        body: new { When = Moments.Write(serverTime), PositionTicks = Ticks.From(seconds), IsPlaying = isPlaying, PlaylistItemId = playlistItemId });

    /// <summary>Misst einmal die Uhr des Servers und sagt ihm, wie lange der Weg dauert.</summary>
    public async Task Measure(PartyClock clock)
    {
        var sent = DateTimeOffset.UtcNow;
        var time = await Send<ServerTime>(HttpMethod.Get, "/GetUtcTime");
        var received = DateTimeOffset.UtcNow;
        if (Moments.Read(time.RequestReceptionTime) is not { } serverReceived || Moments.Read(time.ResponseTransmissionTime) is not { } serverSent) return;
        clock.Add(sent, serverReceived, serverSent, received);
        await SendWithoutResult(HttpMethod.Post, "/SyncPlay/Ping", body: new { Ping = (long)clock.Ping.TotalMilliseconds });
    }
}
