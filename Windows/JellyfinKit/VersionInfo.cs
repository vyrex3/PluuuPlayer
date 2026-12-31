using System.Text.RegularExpressions;

namespace PluuuPlayer.JellyfinKit;

/// <summary>
/// Lesbare Angaben zu einer Fassung eines Titels, für die Auswahl vor dem Abspielen.
/// Kennt der Server die Datei noch nicht genau, liest es die Angaben aus ihrem Namen.
/// </summary>
public sealed class VersionInfo
{
    public string Title { get; }
    /// <summary>Weitere Zeilen, die der Server zum Namen liefert.</summary>
    public IReadOnlyList<string> Details { get; }
    public string? Resolution { get; }
    public IReadOnlyList<string> DynamicRange { get; }
    public IReadOnlyList<string> Audio { get; }
    /// <summary>Sprachen des Tons als Kürzel, zum Beispiel ["DE", "EN"].</summary>
    public IReadOnlyList<string> Languages { get; }
    public string? Codec { get; }
    public double? SizeInGigabytes { get; }
    /// <summary>Woher die Datei stammt, zum Beispiel „Blu-ray Remux“ oder „WEB-DL“.</summary>
    public string? Release { get; }

    public IReadOnlyList<string> Badges => [.. MediaBadges.Compact(Resolution), .. DynamicRange, .. Audio, .. Languages];

    public VersionInfo(JellyfinMediaSource source)
    {
        var name = source.Name ?? "";
        var lines = name.Split('\n', '\r').Select(line => line.Trim()).Where(line => line.Length > 0).ToList();
        Title = lines.FirstOrDefault() ?? "Original";
        Details = lines.Skip(1).ToList();

        bool Has(string pattern) => Regex.IsMatch(
            name, $"(?<![A-Za-z0-9])(?:{pattern})(?![A-Za-z0-9+])", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        string? First(params (string Label, string Pattern)[] choices) => choices.FirstOrDefault(choice => Has(choice.Pattern)).Label;

        // Der Dateiname sagt es meistens deutlicher als der Name der Fassung.
        var file = (source.Path ?? "").Split('?')[0].Split('/', '\\')[^1];
        bool Names(string pattern) => new[] { name, file }.Any(text => Regex.IsMatch(text, $"(?<![A-Za-z0-9])(?:{pattern})(?![A-Za-z0-9])", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant));
        Release = Names("(?:BD|UHD)?[ ._-]?Remux") ? "Blu-ray Remux"
            : Names("Blu-?Ray|BD-?Rip|BR-?Rip|BDMV|BD(?:25|50|66|100)") || source.Container?.ToLowerInvariant() is "m2ts" or "bluray" || file.EndsWith(".m2ts", StringComparison.OrdinalIgnoreCase) ? "Blu-ray"
            : Names("WEB-?Rip") ? "WEBRip" : Names("WEB(?:-?DL)?") ? "WEB-DL" : Names("U?HDTV") ? "HDTV" : Names("DVD(?:-?Rip|5|9)?") ? "DVD" : null;

        var video = source.VideoStream;
        Resolution = (video is null ? null : MediaBadges.Resolution(video.Width ?? 0, video.Height ?? 0))
            ?? First(("4K", "2160p|4K|UHD"), ("1080p", "1080[pi]|FHD"), ("720p", "720p"), ("SD", "576[pi]|480[pi]|SD"));

        var known = MediaBadges.DynamicRange(video?.VideoRangeType ?? "");
        DynamicRange = known.Length > 0 || video?.VideoRangeType == "SDR" ? known : MediaBadges.Compact(
            Has("DV|DoVi|Dolby ?Vision") ? "Dolby Vision" : null,
            First(("HDR10+", @"HDR10\+|HDR10P|HDR10Plus"), ("HDR10", "HDR10"), ("HDR", "HDR"))).ToList();

        const string trueHd = @"TrueHD(?:[ .]?[57]\.1)?", channels = @"(?:[ .]?[257]\.[01])?";
        Audio = source.MainAudio is { } stream ? MediaBadges.Audio(stream).ToList() : MediaBadges.Compact(
            Has(trueHd) && Has("Atmos") ? "TrueHD Atmos" : First(
                ("Dolby Atmos", $"Atmos|DDPA{channels}"), ("Dolby TrueHD", trueHd), ("DTS:X", $"DTS[:-]?X{channels}"), ("DTS-HD MA", $"DTS-?HD[ .-]?MA{channels}"),
                ("DTS-HD", $"DTS-?HD{channels}"), ("DTS", $"DTS{channels}"), ("FLAC", $"FLAC{channels}"), ("PCM", $"LPCM{channels}"),
                ("Dolby Digital+", $@"DDP{channels}|E-?AC-?3{channels}|DD\+{channels}"), ("Dolby Digital", $@"AC-?3{channels}|DD[ .]?[25]\.[01]")),
            Has($"{trueHd}|DTS-?HD[ .-]?MA{channels}|DTS[:-]?X{channels}|FLAC{channels}|LPCM{channels}") ? "Lossless" : null).ToList();

        var found = source.AudioStreams.Select(audio => LanguageCode(audio.Language)).OfType<string>().ToList();
        if (found.Count == 0)
        {
            found = FlagLanguages(name);
            if (Has("German|Deutsch|GER|DEU")) found.Add("DE");
            if (Has("English|ENG")) found.Add("EN");
            if (Has("Multi")) found.Add("Multi");
        }
        Languages = found.Distinct().ToList();

        Codec = video?.Codec is { } codec ? CodecName(codec)
            : First(("HEVC", @"HEVC|[xH]\.?265"), ("AV1", "AV1"), ("H.264", @"AVC|[xH]\.?264"));
        SizeInGigabytes = source.Size is > 0 ? source.Size / 1_000_000_000d : null;
    }

    /// <summary>Sucht zu einer Fassung die ähnlichste, damit die nächste Folge in derselben Qualität und Sprache läuft.</summary>
    public static JellyfinMediaSource? Closest(JellyfinMediaSource previous, IReadOnlyList<JellyfinMediaSource> versions)
    {
        if (versions.Count < 2) return versions.FirstOrDefault();
        var wanted = new VersionInfo(previous);
        return versions.MaxBy(source =>
        {
            var info = new VersionInfo(source);
            return (info.Resolution == wanted.Resolution ? 4 : 0)
                + (info.Languages.Intersect(wanted.Languages).Any() ? 4 : 0)
                + (info.DynamicRange.SequenceEqual(wanted.DynamicRange) ? 2 : 0)
                + (info.Codec == wanted.Codec ? 1 : 0);
        });
    }

    private static string CodecName(string codec) => codec.ToLowerInvariant() switch
    {
        "hevc" or "h265" => "HEVC",
        "h264" or "avc" => "H.264",
        _ => codec.ToUpperInvariant(),
    };

    private static readonly Dictionary<string, string> ShortCodes = new()
    {
        ["ger"] = "de", ["deu"] = "de", ["german"] = "de", ["deutsch"] = "de", ["eng"] = "en", ["fre"] = "fr", ["fra"] = "fr", ["spa"] = "es", ["ita"] = "it",
        ["jpn"] = "ja", ["kor"] = "ko", ["tur"] = "tr", ["pol"] = "pl", ["rus"] = "ru", ["por"] = "pt", ["dut"] = "nl",
        ["nld"] = "nl", ["ara"] = "ar", ["chi"] = "zh", ["zho"] = "zh", ["hin"] = "hi", ["swe"] = "sv", ["dan"] = "da",
        ["nor"] = "no", ["fin"] = "fi", ["ukr"] = "uk",
    };

    /// <summary>Macht aus "ger", "deu" oder "de-DE" das Kürzel "DE".</summary>
    public static string? LanguageCode(string? language)
    {
        var code = (language ?? "").ToLowerInvariant().Split('-')[0];
        return code is "" or "und" or "zxx" or "mis" ? null : ShortCodes.GetValueOrDefault(code, code).ToUpperInvariant();
    }

    /// <summary>Flaggen-Emojis bestehen aus zwei Buchstaben des Länderkürzels.</summary>
    private static List<string> FlagLanguages(string text)
    {
        var letters = text.EnumerateRunes()
            .Select(rune => rune.Value is >= 0x1F1E6 and <= 0x1F1FF ? (char)(rune.Value - 0x1F1E6 + 'A') : '\0').ToList();
        List<string> result = [];
        for (var index = 0; index + 1 < letters.Count; index++)
        {
            if (letters[index] == '\0' || letters[index + 1] == '\0') continue;
            var country = $"{letters[index]}{letters[index + 1]}";
            result.Add(country switch { "GB" or "US" => "EN", "JP" => "JA", "KR" => "KO", "AT" => "DE", "CN" => "ZH", _ => country });
            index++;
        }
        return result;
    }
}
