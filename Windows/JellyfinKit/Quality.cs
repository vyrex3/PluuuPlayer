namespace PluuuPlayer.JellyfinKit;

/// <summary>Wie groß der Film beim Schauen sein darf. Alles außer dem Original rechnet der Server vorher kleiner.</summary>
public enum StreamQuality { Original, FullHdHigh, FullHd, Hd, Sd, Mini }

public static class StreamQualities
{
    public static readonly StreamQuality[] All = Enum.GetValues<StreamQuality>();

    /// <summary>Bit pro Sekunde und Bildhöhe, mehr darf es nicht sein.</summary>
    public static (int Bitrate, int Height) Limits(this StreamQuality quality) => quality switch
    {
        StreamQuality.FullHdHigh => (20_000_000, 1080), StreamQuality.FullHd => (10_000_000, 1080), StreamQuality.Hd => (5_000_000, 720),
        StreamQuality.Sd => (2_000_000, 480), StreamQuality.Mini => (1_000_000, 360), _ => (DeviceProfile.MaxBitrate, int.MaxValue),
    };

    public static string Title(this StreamQuality quality)
    {
        if (quality == StreamQuality.Original) return "Original (Direct Play)";
        var (bitrate, height) = quality.Limits();
        return $"{height}p · {bitrate / 1_000_000} Mbit/s";
    }

    /// <summary>Was eine Stunde höchstens verbraucht, in Gigabyte.</summary>
    public static double? GigabytesPerHour(this StreamQuality quality) => quality == StreamQuality.Original ? null : quality.Limits().Bitrate * 3600d / 8 / 1_000_000_000;

    /// <summary>Ob die Datei schon klein genug ist. Weiß der Server es nicht, gilt sie als zu groß.</summary>
    public static bool Fits(this StreamQuality quality, JellyfinMediaSource source)
    {
        if (quality == StreamQuality.Original) return true;
        var (bitrate, height) = quality.Limits();
        var real = source.Bitrate ?? (source is { Size: > 0 and var size, RunTimeTicks: > 0 and var ticks } ? size * 8 / Ticks.Seconds(ticks) : (double?)null);
        // 1088 statt 1080 Zeilen kommen bei älteren Aufnahmen vor.
        return real <= bitrate && (source.VideoStream?.Height ?? 0) <= height + 8;
    }
}

/// <summary>Wie die App einen Titel haben möchte.</summary>
/// <param name="ServerConvertsDts">Der Server soll DTS in Dolby Digital umrechnen, weil das Gerät es nicht selbst kann.</param>
/// <param name="ForcesTranscode">Letzter Ausweg, wenn sich nichts anderes öffnen ließ: das Format, das jedes Gerät versteht.</param>
public sealed record StreamOptions(StreamQuality Quality = StreamQuality.Original, bool ServerConvertsDts = false, bool ForcesTranscode = false);
