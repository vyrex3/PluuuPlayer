using System.Globalization;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Live-TV: Sender, Programm und die Aufteilung der Programmübersicht.</summary>
public sealed partial class JellyfinClient
{
    /// <summary>So viele Sender holt eine Anfrage.</summary>
    public const int ChannelPage = 200;

    /// <summary>
    /// Sender seitenweise und ohne laufende Sendung. Die sucht der Server für jeden Sender einzeln heraus, und bei tausenden Sendern
    /// dauert das länger, als irgendjemand wartet. Das Programm kommt deshalb getrennt, nur für die Sender, die zu sehen sind.
    /// </summary>
    public Task<ItemsPage> Channels(int startIndex, int limit = ChannelPage) => Send<ItemsPage>(HttpMethod.Get, "/LiveTv/Channels",
    [
        .. UserQuery, ("addCurrentProgram", "false"), ("enableImageTypes", "Primary"), ("imageTypeLimit", "1"), ("startIndex", $"{startIndex}"), ("limit", $"{limit}"),
    ], timeout: 60);

    private sealed record ProgramPage(List<LiveProgram>? Items);

    /// <summary>Was auf einem Sender läuft und danach kommt, mit Beschreibung.</summary>
    public async Task<List<LiveProgram>> Programs(string channelId, DateTimeOffset? from = null, int limit = 600) =>
        (await Send<ProgramPage>(HttpMethod.Get, "/LiveTv/Programs",
        [
            .. UserQuery, ("channelIds", channelId), ("minEndDate", Moment(from ?? DateTimeOffset.UtcNow)),
            ("sortBy", "StartDate"), ("enableTotalRecordCount", "false"), ("fields", "Overview"), ("limit", $"{limit}"),
        ])).Items ?? [];

    /// <summary>Programm mehrerer Sender in einem Zeitraum. Höchstens vierzig Sender je Anfrage, denn die Kennungen stehen in der Adresse.</summary>
    public async Task<List<LiveProgram>> Programs(IReadOnlyCollection<string> channelIds, DateTimeOffset from, DateTimeOffset to) =>
        (await Send<ProgramPage>(HttpMethod.Get, "/LiveTv/Programs",
        [
            .. UserQuery, ("channelIds", string.Join(',', channelIds)), ("minEndDate", Moment(from)), ("maxStartDate", Moment(to)),
            ("sortBy", "StartDate"), ("enableTotalRecordCount", "false"), ("enableImageTypes", "Primary"), ("enableImageTypes", "Thumb"), ("imageTypeLimit", "1"), ("enableUserData", "false"),
        ], timeout: 60)).Items ?? [];

    /// <summary>
    /// Gibt einen geöffneten Sender wieder frei. Ohne das bleibt er auf dem Server belegt, und viele Anbieter erlauben nur einen zur selben Zeit.
    /// </summary>
    public Task CloseLiveStream(string id) => SendWithoutResult(HttpMethod.Post, "/LiveStreams/Close", [("liveStreamId", id)]);

    private static string Moment(DateTimeOffset time) => time.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
}

/// <summary>Ein Feld in der Programmübersicht. Anfang und Breite sind Anteile des gezeigten Zeitraums, von 0 bis 1.</summary>
/// <param name="Program">null: Für diese Zeit gibt es keine Angaben.</param>
public sealed record GuideCell(LiveProgram? Program, double Start, double Width);

/// <summary>Rechnet aus Sendungen die Felder der Programmübersicht aus.</summary>
public static class Guide
{
    /// <summary>Felder eines Senders, lückenlos vom Anfang bis zum Ende des Zeitraums.</summary>
    public static List<GuideCell> Cells(IEnumerable<LiveProgram> programs, DateTimeOffset from, TimeSpan span)
    {
        List<GuideCell> cells = [];
        double At(DateTimeOffset time) => Math.Clamp((time - from) / span, 0, 1);
        double end = 0;
        foreach (var program in Sorted(programs))
        {
            // Manche Programmlisten überschneiden sich. Dann gilt die frühere Sendung bis zu ihrem Ende.
            var (start, stop) = (Math.Max(At(program.Start!.Value), end), At(program.End!.Value));
            if (stop - start < 0.002) continue;
            // Eine Lücke von wenigen Sekunden ist keine.
            if (start - end > 0.01) cells.Add(new GuideCell(null, end, start - end));
            else start = end;
            cells.Add(new GuideCell(program, start, stop - start));
            end = stop;
        }
        if (1 - end > 0.01) cells.Add(new GuideCell(null, end, 1 - end));
        return cells;
    }

    /// <summary>Was zu einem Zeitpunkt läuft.</summary>
    public static LiveProgram? Current(IEnumerable<LiveProgram> programs, DateTimeOffset now) =>
        Sorted(programs).FirstOrDefault(program => program.Start <= now && program.End > now);

    /// <summary>Was danach kommt, das Nächste zuerst.</summary>
    public static List<LiveProgram> Upcoming(IEnumerable<LiveProgram> programs, DateTimeOffset now, int count) =>
        Sorted(programs).Where(program => program.Start > now).Take(count).ToList();

    /// <summary>Alte und neue Sendungen zusammen. Nennt der Server eine Sendung noch einmal, gilt die neue Angabe.</summary>
    public static List<LiveProgram> Merged(IEnumerable<LiveProgram> known, IEnumerable<LiveProgram> fresh)
    {
        Dictionary<string, LiveProgram> all = [];
        foreach (var program in known.Concat(fresh)) all[program.Id] = program;
        return Sorted(all.Values).ToList();
    }

    private static IEnumerable<LiveProgram> Sorted(IEnumerable<LiveProgram> programs) =>
        programs.Where(program => program.Start is { } start && program.End is { } end && end > start).OrderBy(program => program.Start);

    /// <summary>Volle oder halbe Stunde davor. Dort beginnt die Übersicht.</summary>
    public static DateTimeOffset HalfHour(DateTimeOffset time) => new(time.Ticks - time.Ticks % TimeSpan.FromMinutes(30).Ticks, time.Offset);

    /// <summary>20:15 Uhr heute. Spät in der Nacht, wenn der Hauptfilm vorbei ist, der von morgen.</summary>
    public static DateTimeOffset Evening(DateTimeOffset now, TimeZoneInfo? zone = null)
    {
        zone ??= TimeZoneInfo.CreateCustomTimeZone("Fester Versatz", now.Offset, "Fester Versatz", "Fester Versatz");
        now = TimeZoneInfo.ConvertTime(now, zone);
        var evening = now.Date.AddHours(20).AddMinutes(15);
        var today = AtLocal(evening, zone);
        return now - today > TimeSpan.FromHours(2) ? AtLocal(evening.AddDays(1), zone) : today;
    }

    /// <summary>Eine Ortszeit mit dem Versatz ihres eigenen Tages. Ausgefallene Minuten überspringen.</summary>
    public static DateTimeOffset AtLocal(DateTime time, TimeZoneInfo zone)
    {
        time = DateTime.SpecifyKind(time, DateTimeKind.Unspecified);
        while (zone.IsInvalidTime(time)) time = time.AddMinutes(1);
        return new DateTimeOffset(time, zone.GetUtcOffset(time));
    }

    /// <summary>Sender, deren Name, Nummer oder laufende Sendung zur Suche passt.</summary>
    public static bool Matches(JellyfinItem channel, LiveProgram? current, string term)
    {
        var wanted = term.Trim();
        return wanted.Length == 0 || Has(channel.Title) || channel.ChannelNumber == wanted || current is not null && Has(current.Title);
        bool Has(string text) => CultureInfo.InvariantCulture.CompareInfo.IndexOf(text, wanted, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) >= 0;
    }
}
