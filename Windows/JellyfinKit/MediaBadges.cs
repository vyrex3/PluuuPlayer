namespace PluuuPlayer.JellyfinKit;

/// <summary>Kurze Qualitätsangaben für die Detailseite, zum Beispiel ["4K", "Dolby Vision", "TrueHD Atmos", "7.1"].</summary>
public static class MediaBadges
{
    public static List<string> For(JellyfinMediaSource source)
    {
        // Kennt der Server die Datei noch nicht, steht das Wichtigste meistens in ihrem Namen.
        if (source.MediaStreams?.Any(stream => stream.Type != "Subtitle") != true)
        {
            var info = new VersionInfo(source);
            return [.. Compact(info.Resolution), .. info.DynamicRange, .. info.Audio];
        }
        return [.. source.VideoStream is { } video ? Video(video) : [], .. source.MainAudio is { } audio ? Audio(audio) : []];
    }

    /// <summary>Alles Wichtige in einer Zeile, zum Beispiel ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"].</summary>
    public static List<string> Line(JellyfinMediaSource source, int? audioIndex = null)
    {
        var info = new VersionInfo(source);
        var stream = source.AudioStreams.FirstOrDefault(audio => audioIndex is not null && audio.Index == audioIndex) ?? source.MainAudio;
        var name = stream is null ? "" : string.Join(" ", Compact(AudioFormat(stream), ChannelLayout(stream.Channels ?? 0)));
        var sound = stream is null ? info.Audio : Compact(name.Length > 0 ? name : null, LosslessAudio.IsLossless(stream.Codec ?? "", stream.Profile) ? "Lossless" : null);
        return [.. Compact(info.Resolution), .. info.DynamicRange.Take(1), .. Compact(info.Release), .. sound, .. Compact(Megabits(source.TotalBitrate))];
    }

    private static readonly System.Globalization.CultureInfo German = System.Globalization.CultureInfo.GetCultureInfo("de-DE");

    /// <summary>„62 MBit/s“ oder „4,8 MBit/s“.</summary>
    public static string? Megabits(double? bitsPerSecond) => bitsPerSecond is { } bits and > 0 ? $"{(bits / 1e6).ToString(bits < 9_950_000 ? "0.0" : "0", German)} MBit/s" : null;

    private static IEnumerable<string> Video(JellyfinStream stream) =>
        Compact(Resolution(stream.Width ?? 0, stream.Height ?? 0)).Concat(DynamicRange(stream.VideoRangeType ?? ""));

    /// <summary>Prüft Breite und Höhe, weil Kinofilme oft ohne schwarze Balken gespeichert sind (3840x1600).</summary>
    public static string? Resolution(int width, int height) => (width, height) switch
    {
        ( <= 0, _) or (_, <= 0) => null,
        ( >= 3200, _) or (_, >= 2000) => "4K",
        ( >= 1800, _) or (_, >= 1000) => "1080p",
        ( >= 1200, _) or (_, >= 700) => "720p",
        _ => "SD",
    };

    /// <summary>Bildformate einer Datei, das beste zuerst. Leer bei SDR.</summary>
    public static string[] DynamicRange(string type) => type switch
    {
        "DOVIInvalid" => [],
        "HDR10Plus" => ["HDR10+"],
        "HDR10" or "HLG" => [type],
        _ when type.StartsWith("DOVI", StringComparison.Ordinal) =>
            type.EndsWith("HDR10Plus", StringComparison.Ordinal) ? ["Dolby Vision", "HDR10+"] : ["Dolby Vision"],
        _ => [],
    };

    internal static IEnumerable<string> Audio(JellyfinStream stream) =>
        Compact(AudioFormat(stream), ChannelLayout(stream.Channels ?? 0), LosslessAudio.IsLossless(stream.Codec ?? "", stream.Profile) ? "Lossless" : null);

    private static string? AudioFormat(JellyfinStream stream)
    {
        if (stream.Codec is null) return null;
        var profile = (stream.Profile ?? "").ToLowerInvariant();
        return AudioName(
            stream.Codec, profile,
            isAtmos: stream.AudioSpatialFormat == "DolbyAtmos" || profile.Contains("atmos"),
            isDtsx: stream.AudioSpatialFormat == "DTSX" || profile.Contains("dts:x"));
    }

    /// <summary>Name eines Tonformats, so wie er auf Hüllen steht.</summary>
    public static string AudioName(string codec, string? profile, bool isAtmos, bool isDtsx)
    {
        profile = (profile ?? "").ToLowerInvariant();
        return codec.ToLowerInvariant() switch
        {
            "truehd" => isAtmos ? "TrueHD Atmos" : "Dolby TrueHD",
            "eac3" => isAtmos ? "Dolby Atmos" : "Dolby Digital+",
            "ac3" => "Dolby Digital",
            "dts" or "dca" => isDtsx ? "DTS:X" : profile.Contains("dts-hd ma") ? "DTS-HD MA" : profile.Contains("dts-hd") ? "DTS-HD" : "DTS",
            var other when other.StartsWith("pcm_", StringComparison.Ordinal) => "PCM",
            var other => other.ToUpperInvariant(),
        };
    }

    public static string? ChannelLayout(int channels) => channels switch
    {
        1 => "Mono", 2 => "Stereo", 6 => "5.1", 7 => "6.1", 8 => "7.1", _ => null,
    };

    internal static IEnumerable<string> Compact(params string?[] parts) => parts.OfType<string>();
}

public static class LosslessAudio
{
    public static bool IsLossless(string codec, string? profile)
    {
        codec = codec.ToLowerInvariant();
        return codec switch
        {
            "truehd" or "mlp" or "flac" or "alac" or "wmalossless" => true,
            // Nur DTS-HD Master Audio ist verlustfrei. DTS und DTS-HD High Resolution sind es nicht.
            "dts" or "dca" => profile?.Contains("DTS-HD MA", StringComparison.OrdinalIgnoreCase) == true,
            "pcm_alaw" or "pcm_mulaw" => false,
            _ => codec.StartsWith("pcm_", StringComparison.Ordinal),
        };
    }
}
