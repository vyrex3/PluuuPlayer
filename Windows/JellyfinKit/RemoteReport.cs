using System.Text.Json;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Eine Tonspur oder ein Untertitel. Was die Kennung bedeutet, weiß nur das Gerät, das sie gemeldet hat.</summary>
public sealed record RemoteChoice(string Id, string Name, bool IsOn = false);

/// <summary>
/// Was ein anderer Pluuu Player gerade abspielt, von ihm selbst gemeldet. Der Server weiß vieles davon nicht, vor allem bei Online-Quellen.
/// Dieselben Namen stehen in Kotlin und Swift.
/// </summary>
public sealed record RemoteReport
{
    public sealed record Part(double Start, string Title);

    /// <summary>Kopf der Nachricht, in der die Meldung reist.</summary>
    public const string Header = "pluuu-antwort";
    /// <summary>Ab dieser Fassung erzählt ein Pluuu Player der Fernbedienung selbst, was bei ihm läuft.</summary>
    public const string Since = "0.15.2";

    /// <summary>Kennung des Geräts und des Titels. Passt eine nicht mehr, gilt die Meldung nicht.</summary>
    public required string Device { get; init; }
    public required string Item { get; init; }
    /// <summary>Kurz: ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"].</summary>
    public IReadOnlyList<string> Labels { get; init; } = [];
    public string? Picture { get; init; }
    public string? Sound { get; init; }
    public string? File { get; init; }
    public string? Way { get; init; }
    public IReadOnlyList<RemoteChoice> Audio { get; init; } = [];
    public IReadOnlyList<RemoteChoice> Subtitles { get; init; } = [];
    public IReadOnlyList<Part> Chapters { get; init; } = [];
    /// <summary>Name einer <see cref="StreamQuality"/> und eines <see cref="AudioLayout"/>.</summary>
    public string? Quality { get; init; }
    public string? Layout { get; init; }
    /// <summary>Arten der Hochskalierung, die dieses Gerät kann, und was sie gerade bewirkt. Leer: Es kann keine. Seit 0.20.0.</summary>
    public IReadOnlyList<RemoteChoice> Upscaling { get; init; } = [];
    public string? UpscalingStatus { get; init; }
    public const string UpscalesSince = "0.20.0";

    private static readonly JsonSerializerOptions Options = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

    public string ToText() => JsonSerializer.Serialize(this, Options);

    public static RemoteReport? Read(string text)
    {
        try { return JsonSerializer.Deserialize<RemoteReport>(text, Options); }
        catch (JsonException) { return null; }
    }
}

/// <summary>Befehle, die nur ein Pluuu Player versteht. Sie reisen im Text einer Nachricht, eigene lässt der Server nicht durch.</summary>
public abstract record PluuuOrder(string Text)
{
    /// <summary>Kopf der Nachricht.</summary>
    public const string Header = "pluuu-befehl";

    public sealed record Layout(AudioLayout Wanted) : PluuuOrder($"ton={Wanted}");
    public sealed record Quality(StreamQuality Wanted) : PluuuOrder($"qualitaet={Wanted}");
    public sealed record Audio(string Id) : PluuuOrder($"tonspur={Id}");
    public sealed record Subtitles(string Id) : PluuuOrder($"untertitel={Id}");
    /// <summary>Kennung aus <see cref="RemoteReport.Upscaling"/>. Jede Plattform hat eigene Arten.</summary>
    public sealed record Upscaling(string Id) : PluuuOrder($"hochskalieren={Id}");
    /// <summary>Was läuft bei dir? Die Antwort geht an das Gerät mit dieser Kennung.</summary>
    public sealed record Report(string Device) : PluuuOrder($"frage={Device}");

    public static PluuuOrder? Read(string text)
    {
        if (text.Split('=', 2) is not [var name, { Length: > 0 } value]) return null;
        return name switch
        {
            "ton" when Enum.GetNames<AudioLayout>().Contains(value) => new Layout(Enum.Parse<AudioLayout>(value)),
            "qualitaet" when Enum.GetNames<StreamQuality>().Contains(value) => new Quality(Enum.Parse<StreamQuality>(value)),
            "tonspur" => new Audio(value), "untertitel" => new Subtitles(value), "hochskalieren" => new Upscaling(value), "frage" => new Report(value), _ => null,
        };
    }
}

public sealed partial class JellyfinClient
{
    public Task Order(RemoteDevice device, PluuuOrder order) => Command(device, "DisplayMessage", ("Header", PluuuOrder.Header), ("Text", order.Text), ("TimeoutMs", "1000"));
    public Task Answer(RemoteDevice device, RemoteReport report) => Command(device, "DisplayMessage", ("Header", RemoteReport.Header), ("Text", report.ToText()), ("TimeoutMs", "1000"));
}

/// <summary>
/// Alles, was die Fernbedienung über den laufenden Titel zeigt. Am besten weiß es das Gerät selbst (<see cref="Report"/>), sonst hilft, was der Server kennt.
/// Fehlt etwas, sagt ein Hinweis, warum. So verschwindet nichts einfach.
/// </summary>
public sealed class RemoteState
{
    private readonly RemoteDevice _device;
    private readonly Func<string?, string?> _language;

    public RemoteReport? Report { get; }
    /// <summary>Die Quelle, die dort läuft. Kennt der Titel ihre Spuren nicht, stehen sie manchmal in der Sitzung.</summary>
    public JellyfinMediaSource? Source { get; }
    public IReadOnlyList<string> Labels { get; }
    public string? Picture { get; }
    public string? Sound { get; }
    public string? File { get; }
    public string? Way { get; }
    public IReadOnlyList<RemoteChoice> Audio { get; }
    public IReadOnlyList<RemoteChoice> Subtitles { get; }
    public StreamQuality? Quality { get; }
    public AudioLayout? Layout { get; }
    /// <summary>Warum sich etwas nicht umstellen lässt. null: Es geht.</summary>
    public string? AudioNote { get; }
    public string? SubtitleNote { get; }
    public string? LayoutNote { get; }
    public string? QualityNote { get; }
    public IReadOnlyList<RemoteChoice> Upscaling { get; }
    public string? UpscalingNote { get; }

    /// <param name="details">Der Titel mit allen Angaben, sobald er geladen ist.</param>
    public RemoteState(RemoteDevice device, JellyfinItem? details, RemoteReport? report, Func<string?, string?> language)
    {
        (_device, _language) = (device, language);
        var (item, state) = (device.NowPlayingItem, device.PlayState);
        Report = report is not null && report.Device == device.DeviceId && report.Item == item?.Id ? report : null;

        var all = details?.MediaSources ?? [];
        Source = all.FirstOrDefault(entry => entry.Id == state?.MediaSourceId) ?? all.FirstOrDefault();
        if (Source?.MediaStreams is not { Count: > 0 } && item?.MediaStreams is { Count: > 0 } streams) Source = (Source ?? new JellyfinMediaSource { Id = state?.MediaSourceId }) with { MediaStreams = streams };

        string? transcoding = null;
        if (state?.PlayMethod == "Transcode" && device.TranscodingInfo is { } change)
        {
            var parts = string.Join(", ", new[] { change.IsVideoDirect == true ? null : change.VideoCodec?.ToUpperInvariant(), change.IsAudioDirect == true ? null : change.AudioCodec?.ToUpperInvariant() }.OfType<string>());
            transcoding = "Umgewandelt" + (parts.Length == 0 ? "" : $": {parts}");
        }

        Labels = Report?.Labels is { Count: > 0 } told ? told : [.. Source is null ? [] : MediaBadges.Line(Source, state?.AudioStreamIndex), .. transcoding is null ? [] : new[] { transcoding }];
        var info = Source is null ? null : new VersionInfo(Source);
        Picture = Report?.Picture ?? Words([info?.Resolution, info?.DynamicRange.FirstOrDefault(), Source?.VideoStream?.Codec?.ToUpperInvariant()]);
        File = Report?.File ?? Words([info?.Release, Source?.Container?.Split(',')[0].ToUpperInvariant(), MediaBadges.Megabits(Source?.TotalBitrate)]);
        Way = Report?.Way ?? state?.PlayMethod switch { "Transcode" => transcoding?.Replace("Umgewandelt", "Vom Server umgewandelt"), null => null, _ => "Original" };

        var sounds = Source?.AudioStreams ?? [];
        var active = sounds.FirstOrDefault(stream => state?.AudioStreamIndex is { } index && stream.Index == index) ?? sounds.FirstOrDefault(stream => stream.IsDefault == true) ?? sounds.FirstOrDefault();
        Audio = Report?.Audio ?? sounds.Select(stream => new RemoteChoice($"{stream.Index}", AudioName(stream), ReferenceEquals(stream, active))).ToList();
        var (texts, chosen) = (Source?.SubtitleStreams ?? [], state?.SubtitleStreamIndex ?? -1);
        Subtitles = Report?.Subtitles ?? (texts.Count == 0 ? [] : [new RemoteChoice("-1", "Aus", chosen < 0), .. texts.Select(stream => new RemoteChoice($"{stream.Index}", stream.DisplayTitle ?? language(stream.Language) ?? "Untertitel", stream.Index == chosen))]);
        Sound = Report?.Sound ?? Audio.FirstOrDefault(choice => choice.IsOn)?.Name;

        Quality = Enum.TryParse<StreamQuality>(Report?.Quality, out var quality) ? quality : null;
        Layout = Enum.TryParse<AudioLayout>(Report?.Layout, out var layout) ? layout : null;

        const string Fixed = "Dieses Gerät lässt sich nicht umstellen.";
        AudioNote = Audio.Count == 0 ? "Zu diesem Titel sind keine Tonspuren bekannt." : Report is null && !device.Can("SetAudioStreamIndex") ? Fixed : null;
        SubtitleNote = Subtitles.Count == 0 ? "Dieser Titel hat keine Untertitel." : Report is null && !device.Can("SetSubtitleStreamIndex") ? Fixed : null;
        LayoutNote = Needs("0.15.0");
        QualityNote = Needs(RemoteReport.Since);
        Upscaling = Report?.Upscaling ?? [];
        UpscalingNote = Needs(RemoteReport.UpscalesSince) ?? (Report is null ? "Das Gerät hat noch nicht geantwortet." : Upscaling.Count == 0 ? "Dieses Gerät kann nicht hochskalieren." : null);
    }

    private string? Needs(string version) => !_device.IsPluuu ? "Geht nur, wenn dort Pluuu Player läuft." : RemoteDevice.IsAtLeast(_device.ApplicationVersion, version) ? null
        : $"Braucht dort Pluuu Player {version}, es läuft {_device.ApplicationVersion ?? "eine ältere Fassung"}.";

    /// <summary>Kapitel vom Server mit ihren Bildern, sonst die vom Gerät, sonst feste Schritte zum Springen.</summary>
    public List<Chapter> Chapters(List<Chapter> known, double duration) => known.Count > 0 ? known
        : Report?.Chapters is { Count: > 0 } parts ? parts.Select(part => new Chapter(part.Start, part.Title)).ToList() : JellyfinKit.Chapters.Sections(duration);

    private static string? Words(IEnumerable<string?> parts) => string.Join(" · ", parts.Where(part => !string.IsNullOrEmpty(part))) is { Length: > 0 } text ? text : null;

    private string AudioName(JellyfinStream stream) => Words(
    [
        _language(stream.Language) ?? stream.Title ?? "Tonspur",
        MediaBadges.AudioName(stream.Codec ?? "", stream.Profile, stream.AudioSpatialFormat == "DolbyAtmos" || stream.Profile?.Contains("Atmos", StringComparison.OrdinalIgnoreCase) == true, stream.AudioSpatialFormat == "DTSX"),
        MediaBadges.ChannelLayout(stream.Channels ?? 0), LosslessAudio.IsLossless(stream.Codec ?? "", stream.Profile) ? "Lossless" : null,
    ])!;
}
