using System.Text.Json.Serialization;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Wann vor dem Abspielen nach der Fassung gefragt wird.</summary>
public enum SourceChoice { Always, WhenSeveral, Never }

/// <summary>Hochskalierung auf die Auflösung des Bildschirms. Gilt nur für SDR, HDR bleibt unverändert.</summary>
public enum Upscaling { Off, LowResolution, FullHd, Anime, Sharp, Nvidia, Intel }

/// <summary>Kleine Anzeige über dem Film: Bildformat, Ton, Datenrate.</summary>
public enum StatsMode { Off, Small, Full }

/// <summary>Welche Fassung ein Download nimmt, wenn der Server mehrere kennt.</summary>
public enum DownloadQuality { Ask, Best, FullHd, Small }

/// <summary>Wie viel vom Film die App im Voraus lädt.</summary>
public enum BufferSize { Small, Normal, Large, Huge }

/// <summary>Was aus DTS wird. Viele Fernseher und Soundbars verstehen es nicht.</summary>
public enum DtsOutput { Automatic, Pcm, DolbyDigital }

/// <summary>Was Freunde in Discord sehen.</summary>
public enum DiscordDetail { Off, AppOnly, Title }

public sealed record PlayerSettings
{
    public SourceChoice SourceChoice { get; init; } = SourceChoice.WhenSeveral;
    public Upscaling Upscaling { get; init; } = Upscaling.Off;
    /// <summary>Wählt für Titel mit dem Genre "Anime" automatisch Anime4K, wenn die Hochskalierung an ist.</summary>
    public bool DetectsAnime { get; init; } = true;
    /// <summary>Gibt Dolby und DTS unverändert an einen Receiver weiter, samt Atmos und DTS:X.</summary>
    public bool PassesAudioThrough { get; init; }
    /// <summary>Gibt Dolby Atmos von selbst unverändert weiter, wenn das Ausgabegerät es annimmt.</summary>
    public bool DetectsAtmos { get; init; } = true;
    public DtsOutput Dts { get; init; } = DtsOutput.Automatic;
    /// <summary>Lautsprecher, Upmix, Stimmen und Nachtmodus.</summary>
    public AudioShape Shape { get; init; } = new();
    /// <summary>Was bei Intro und Rückblick geschieht.</summary>
    public SkipMode Intro { get; init; } = SkipMode.Button;
    /// <summary>Was bei Abspann und Vorschau geschieht.</summary>
    public SkipMode Outro { get; init; } = SkipMode.Button;
    public StatsMode Stats { get; init; } = StatsMode.Off;
    /// <summary>Kleiner als das Original rechnet der Server den Film vorher um.</summary>
    public StreamQuality Quality { get; init; } = StreamQuality.Original;
    public BufferSize Buffer { get; init; } = BufferSize.Normal;
    /// <summary>Leer: Standardspur der Datei.</summary>
    public string AudioLanguage { get; init; } = "";
    /// <summary>Leer: keine Untertitel.</summary>
    public string SubtitleLanguage { get; init; } = "";
    public bool PlaysNextEpisode { get; init; } = true;
    /// <summary>Nach so vielen Folgen hintereinander fragt der Player, ob noch jemand zuschaut. 0: nie.</summary>
    public int AsksAfter { get; init; } = 4;
    /// <summary>So viele Sekunden springt er nach einer längeren Pause zurück.</summary>
    public int RewindsAfterPause { get; init; } = 3;
    public DownloadQuality DownloadQuality { get; init; } = DownloadQuality.Ask;
    /// <summary>Leer: Ordner „Videos".</summary>
    public string DownloadFolder { get; init; } = "";
    public double Volume { get; init; } = 100;
    /// <summary>Anfangs aus: Was jemand schaut, geht andere nur auf Wunsch etwas an.</summary>
    public DiscordDetail Discord { get; init; } = DiscordDetail.Off;
    /// <summary>Andere Geräte am selben Konto dürfen diese App steuern.</summary>
    public bool AllowsControl { get; init; } = true;

    [JsonIgnore] public string Downloads => DownloadFolder.Length > 0 ? DownloadFolder : Folders.DefaultDownloads;
}

public static class SettingTitles
{
    public static readonly int[] AskSteps = [0, 3, 4, 6, 10], RewindSteps = [0, 3, 5, 10, 20];
    public static string AskTitle(int episodes) => episodes == 0 ? "Nie" : $"Nach {episodes} Folgen";
    public static string RewindTitle(int seconds) => seconds == 0 ? "Aus" : $"{seconds} Sekunden";
    public static string Title(this SourceChoice choice) => choice switch
    {
        SourceChoice.Always => "Immer", SourceChoice.WhenSeveral => "Bei mehreren", _ => "Nie",
    };

    public static string Title(this Upscaling upscaling) => upscaling switch
    {
        Upscaling.Off => "Aus", Upscaling.LowResolution => "Bis 720p", Upscaling.FullHd => "Bis 1080p", Upscaling.Anime => "Anime (Anime4K)", Upscaling.Sharp => "Filme und Serien, scharf",
        Upscaling.Nvidia => "NVIDIA RTX Video", _ => "Intel Video",
    };

    public static string Title(this StatsMode mode) => mode switch { StatsMode.Off => "Aus", StatsMode.Small => "Klein", _ => "Ausführlich" };
    public static StatsMode Next(this StatsMode mode) => mode switch { StatsMode.Off => StatsMode.Small, StatsMode.Small => StatsMode.Full, _ => StatsMode.Off };

    /// <summary>Stufen für lautere Stimmen in Dezibel.</summary>
    public static readonly int[] DialogSteps = [0, 3, 6, 9];
    public static string DialogTitle(int decibels) => decibels == 0 ? "Aus" : $"+{decibels} dB";

    public static string Title(this BufferSize size) => size switch
    {
        BufferSize.Small => "Klein, etwa 20 Sekunden", BufferSize.Normal => "Normal, etwa eine Minute", BufferSize.Large => "Groß, etwa 3 Minuten", _ => "Sehr groß, etwa 10 Minuten",
    };

    /// <summary>Arbeitsspeicher in Megabyte und Sekunden, die vor dem ersten Bild da sein müssen.</summary>
    public static (int Megabytes, int StartSeconds) Limits(this BufferSize size) => size switch
    {
        BufferSize.Small => (60, 1), BufferSize.Normal => (200, 2), BufferSize.Large => (500, 5), _ => (1000, 12),
    };

    /// <summary>
    /// So viel lädt der Player voraus. Ein großer Film braucht für dieselbe Zeit ein Vielfaches, deshalb zählt die Datenrate. Was nicht in den Arbeitsspeicher passt, liegt auf
    /// der Festplatte. Dort wächst die Datei, bis der Film zu Ende ist, deshalb muss er ganz darauf passen.
    /// </summary>
    /// <param name="bitrate">Bit je Sekunde, null: unbekannt.</param>
    /// <param name="length">Länge des Films in Sekunden.</param>
    /// <param name="free">Freier Platz auf der Festplatte in Byte.</param>
    public static (long Megabytes, int Seconds, bool UsesDisk) Need(this BufferSize size, double? bitrate, double length, long free)
    {
        var seconds = size switch { BufferSize.Small => 20, BufferSize.Normal => 60, BufferSize.Large => 180, _ => 600 };
        var (memory, bytes) = ((long)size.Limits().Megabytes, (bitrate ?? 0) / 8);
        var wanted = (long)(bytes * seconds / 1_048_576);
        if (wanted <= Math.Max(memory, 600)) return (Math.Max(memory, wanted), 0, false);
        return length > 0 && free > bytes * length * 1.2 + 5e9 ? (memory, seconds, true) : (Math.Min(wanted, 1200), 0, false);
    }

    public static string Title(this DtsOutput output) => output switch
    {
        DtsOutput.Automatic => "Automatisch", DtsOutput.Pcm => "PCM", _ => "Dolby Digital 5.1",
    };

    public static string Title(this DiscordDetail detail) => detail switch
    {
        DiscordDetail.Off => "Aus", DiscordDetail.AppOnly => "Nur Pluuu Player", _ => "Titel und Poster",
    };

    public static string Title(this DownloadQuality quality) => quality switch
    {
        DownloadQuality.Ask => "Jedes Mal fragen", DownloadQuality.Best => "Beste Qualität", DownloadQuality.FullHd => "Bis 1080p", _ => "Kleinste Datei",
    };

    /// <summary>Bei einer ganzen Staffel fragt die App nicht für jede Folge einzeln.</summary>
    public static string SeasonTitle(this DownloadQuality quality) => (quality == DownloadQuality.Ask ? DownloadQuality.FullHd : quality).Title();

    public static JellyfinMediaSource? Pick(this DownloadQuality quality, IReadOnlyList<JellyfinMediaSource> versions) => quality switch
    {
        DownloadQuality.Best => versions.MaxBy(source => source.Size ?? 0),
        DownloadQuality.Small => versions.Where(source => source.Size > 0).MinBy(source => source.Size) ?? versions.LastOrDefault(),
        _ => new[] { "1080p", "720p" }.Select(resolution => versions.FirstOrDefault(source => new VersionInfo(source).Resolution == resolution))
            .FirstOrDefault(source => source is not null) ?? versions.FirstOrDefault(),
    };

    public static string Title(this TitleSort sort) => sort switch
    {
        TitleSort.Name => "Name", TitleSort.Newest => "Neu dazugekommen", TitleSort.Rating => "Bewertung", _ => "Erscheinungsjahr",
    };

    public static string Title(this BarStyle bar) => bar switch
    {
        BarStyle.Line => "Linie", BarStyle.Tube => "Comic-Röhre", BarStyle.Energy => "Energie", BarStyle.Candy => "Zuckerstange", _ => "Blöcke",
    };

    public static string Title(this ButtonSize size) => size switch { ButtonSize.Small => "Klein", ButtonSize.Medium => "Mittel", _ => "Groß" };
    public static double Scale(this ButtonSize size) => size switch { ButtonSize.Small => 0.8, ButtonSize.Medium => 1, _ => 1.3 };
}

public enum ButtonSize { Small, Medium, Large }

/// <summary>Aussehen und Verhalten des Players. Unabhängig vom Rest der App einstellbar.</summary>
public sealed record PlayerLook
{
    public static readonly int[] SkipChoices = [5, 10, 15, 30];

    /// <summary>null: derselbe Stil wie die App.</summary>
    public AppStyle? Style { get; init; }
    public bool UsesOwnColors { get; init; }
    public Rgb Accent { get; init; } = new(0xFFD23F);
    public Rgb Controls { get; init; } = new(0xFFFFFF);
    public ButtonSize ButtonSize { get; init; } = ButtonSize.Medium;
    public BarStyle Bar { get; init; } = BarStyle.Tube;
    public int SkipSeconds { get; init; } = 10;
    /// <summary>Wie stark das Bild hinter den Knöpfen abdunkelt.</summary>
    public double Dimming { get; init; } = 0.45;
    public bool ShowsFormats { get; init; } = true;
    public double SubtitleSize { get; init; } = 1;
    public Rgb SubtitleColor { get; init; } = new(0xFFFFFF);
    public bool HasSubtitleBox { get; init; }

    /// <summary>Design, mit dem der Player gezeichnet wird.</summary>
    public AppTheme ThemeFor(AppTheme app)
    {
        var theme = Style is { } style ? AppTheme.Standard(style) : app;
        return UsesOwnColors ? theme with { Colors = theme.Colors with { Accent = Accent } } : theme;
    }

    [JsonIgnore] public Avalonia.Media.Color ControlColor => UsesOwnColors ? Controls.Color : Avalonia.Media.Colors.White;

    /// <summary>Stellt alles auf einen Stil ein, einschließlich der passenden Leiste. null übernimmt den Stil der App.</summary>
    public PlayerLook WithStyle(AppStyle? style, AppStyle app) => this with { Style = style, Bar = StyleSpec.For(style ?? app).Bar };
}
