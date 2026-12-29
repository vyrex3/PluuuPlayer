using System.Globalization;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Eine geplante oder laufende Aufnahme auf dem Server.</summary>
public sealed record RecordingTimer
{
    public required string Id { get; init; }
    public string? Name { get; init; }
    public string? ChannelId { get; init; }
    public string? ChannelName { get; init; }
    public string? ProgramId { get; init; }
    public string? SeriesTimerId { get; init; }
    public string? StartDate { get; init; }
    public string? EndDate { get; init; }
    public string? Status { get; init; }

    [JsonIgnore] public DateTimeOffset? Start => Moments.Read(StartDate);
    [JsonIgnore] public DateTimeOffset? End => Moments.Read(EndDate);
    [JsonIgnore] public bool IsRunning => Status == "InProgress";
    /// <summary>Läuft oder kommt noch. Abgebrochene und fertige bleiben beim Server eine Weile in der Liste.</summary>
    [JsonIgnore] public bool IsOpen => Status is null or "New" or "InProgress" or "ConflictedOk" or "ConflictedNotOk";
}

/// <summary>Was der Verwalter des Servers diesem Benutzer erlaubt.</summary>
/// <param name="Records">Aufnahmen planen und löschen.</param>
/// <param name="Parties">Bei einer Watch Party mitmachen, <paramref name="StartsParties"/>: selbst eine eröffnen.</param>
public sealed record Permissions(bool Records, bool Parties, bool StartsParties);

/// <summary>Zeitangaben, wie Jellyfin sie schreibt.</summary>
public static class Moments
{
    public static DateTimeOffset? Read(string? text)
    {
        if (text is null) return null;
        // .NET kennt höchstens sieben Stellen hinter der Sekunde.
        return DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var time) ? time : null;
    }

    public static string Write(DateTimeOffset time) => time.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffffffZ", CultureInfo.InvariantCulture);
}

/// <summary>Live-TV aufnehmen. Das erledigt der Server, auch wenn die App längst aus ist.</summary>
public sealed partial class JellyfinClient
{
    private sealed record TimerPage(List<RecordingTimer>? Items);
    private sealed record GuideRange(string? StartDate, string? EndDate);
    private sealed record Me(MyPolicy? Policy);
    private sealed record MyPolicy(bool? EnableLiveTvManagement, bool? IsAdministrator, string? SyncPlayAccess);

    public async Task<Permissions> Permissions()
    {
        var policy = (await Send<Me>(HttpMethod.Get, "/Users/Me")).Policy;
        var party = policy?.SyncPlayAccess ?? "CreateAndJoinGroups";
        return new Permissions(policy?.EnableLiveTvManagement ?? true, party != "None", party == "CreateAndJoinGroups");
    }

    /// <summary>Bis wann der Server das Programm kennt. null, wenn er es nicht sagt.</summary>
    public async Task<DateTimeOffset?> GuideEnd() => Moments.Read((await Send<GuideRange>(HttpMethod.Get, "/LiveTv/GuideInfo")).EndDate);

    /// <summary>Laufende und geplante Aufnahmen, die nächste zuerst.</summary>
    public async Task<List<RecordingTimer>> Timers() =>
        [.. ((await Send<TimerPage>(HttpMethod.Get, "/LiveTv/Timers")).Items ?? []).Where(timer => timer.IsOpen).OrderBy(timer => timer.Start)];

    /// <summary>Fertige Aufnahmen, die neueste zuerst.</summary>
    public async Task<List<JellyfinItem>> Recordings(int limit = 200) =>
        (await Send<ItemsPage>(HttpMethod.Get, "/LiveTv/Recordings", [.. UserQuery, .. Lean, ("isInProgress", "false"), ("fields", "Overview"), ("enableTotalRecordCount", "false"), ("limit", $"{limit}")])).Items;

    /// <summary>Nimmt eine Sendung auf, mit dem Vorlauf und Nachlauf, den der Server vorgibt.</summary>
    /// <param name="wholeSeries">Auch alle weiteren Folgen.</param>
    public async Task Record(LiveProgram program, bool wholeSeries = false)
    {
        var timer = await Send<JsonObject>(HttpMethod.Get, "/LiveTv/Timers/Defaults", [("programId", program.Id)]);
        await SendWithoutResult(HttpMethod.Post, wholeSeries ? "/LiveTv/SeriesTimers" : "/LiveTv/Timers", body: timer);
    }

    /// <summary>Nimmt einen Sender für eine bestimmte Zeit auf. Für Sender, zu denen es kein Programm gibt.</summary>
    public async Task Record(JellyfinItem channel, DateTimeOffset from, DateTimeOffset to)
    {
        var timer = await Send<JsonObject>(HttpMethod.Get, "/LiveTv/Timers/Defaults");
        timer["ChannelId"] = channel.Id;
        timer["ChannelName"] = channel.Title;
        timer["Name"] = $"{channel.Title} {from.ToLocalTime():dd.MM. HH.mm}";
        timer["StartDate"] = Moments.Write(from);
        timer["EndDate"] = Moments.Write(to);
        (timer["PrePaddingSeconds"], timer["PostPaddingSeconds"]) = (0, 0);
        await SendWithoutResult(HttpMethod.Post, "/LiveTv/Timers", body: timer);
    }

    /// <summary>Beendet eine laufende Aufnahme oder streicht eine geplante. Was schon aufgenommen ist, bleibt.</summary>
    public Task Cancel(RecordingTimer timer) => SendWithoutResult(HttpMethod.Delete, $"/LiveTv/Timers/{Uri.EscapeDataString(timer.Id)}");
    public Task CancelSeries(string seriesTimerId) => SendWithoutResult(HttpMethod.Delete, $"/LiveTv/SeriesTimers/{Uri.EscapeDataString(seriesTimerId)}");

    /// <summary>Löscht eine fertige Aufnahme samt Datei auf dem Server.</summary>
    public Task DeleteRecording(string itemId) => SendWithoutResult(HttpMethod.Delete, $"/LiveTv/Recordings/{itemId}");

    /// <summary>Bild einer Sendung aus der Programmliste, falls der Anbieter eins mitschickt.</summary>
    public string? ImageUrl(LiveProgram program, int width)
    {
        foreach (var type in new[] { "Primary", "Thumb" })
            if (program.ImageTags?.GetValueOrDefault(type) is { } tag) return ImageUrl(program.Id, type, tag, width);
        return null;
    }
}
