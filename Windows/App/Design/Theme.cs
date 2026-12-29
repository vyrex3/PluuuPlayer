using System.Text.Json.Serialization;
using Avalonia.Media;

namespace PluuuPlayer.Design;

/// <summary>Farbe, die sich speichern und auf Lesbarkeit prüfen lässt. Dieselben Regeln wie in Theme.swift.</summary>
public readonly record struct Rgb(uint Hex)
{
    [JsonIgnore] public Color Color => Color.FromUInt32(0xFF000000 | Hex);
    [JsonIgnore] public IBrush Brush => new SolidColorBrush(Color).ToImmutable();

    /// <summary>Helligkeit nach WCAG, 0 = schwarz, 1 = weiß.</summary>
    [JsonIgnore]
    public double Luminance
    {
        get
        {
            static double Linear(uint value)
            {
                var part = value / 255d;
                return part <= 0.04045 ? part / 12.92 : Math.Pow((part + 0.055) / 1.055, 2.4);
            }
            return 0.2126 * Linear(Hex >> 16 & 0xFF) + 0.7152 * Linear(Hex >> 8 & 0xFF) + 0.0722 * Linear(Hex & 0xFF);
        }
    }

    /// <summary>Ab diesem Wert hat schwarzer Text mehr Kontrast als weißer.</summary>
    [JsonIgnore] public bool IsDark => Luminance < 0.18;
    /// <summary>Schwarz oder Weiß, je nachdem, was auf dieser Farbe besser lesbar ist.</summary>
    [JsonIgnore] public Color Text => IsDark ? Colors.White : Ink;

    /// <summary>Dunkle Tinte für Konturen und Schrift.</summary>
    public static readonly Color Ink = Color.FromRgb(26, 10, 46);

    public static Rgb From(Color color) => new((uint)(color.R << 16 | color.G << 8 | color.B));
}

public enum ButtonShape { Bubble, Rounded, Angular, Slanted, Cut, Wobbly }
public enum ButtonLook { Comic, Flat, Outline, Glow, Glass }
public enum Pattern { Dots, Stripes, Petals, SpeedLines, Grid, Glow, Stars, Webs, Sprinkles, Blobs, Paper, Circuit, None }

/// <summary>Was sich im Hintergrund bewegt.</summary>
public enum Motion { Auto, Off, Stars, Petals, Confetti, Bubbles, Snow, Embers, Bats, Doodles, Data, Grid, Clouds, Stripes, SpeedLines, Spotlight }
public enum Level { Low, Medium, High }

/// <summary>
/// <paramref name="Surface"/>: Flächen wie Textfelder und Kästen. <paramref name="Accent"/>: wichtige Knöpfe und Regler.
/// <paramref name="Highlight"/>: Überschriften und Aufkleber.
/// </summary>
public sealed record ThemeColors(Rgb Background, Rgb Surface, Rgb Accent, Rgb Highlight);

public sealed record Preset(string Name, ThemeColors Colors);

public sealed record AppTheme
{
    public AppStyle Style { get; init; } = AppStyle.Cartoon;
    public ThemeColors Colors { get; init; } = Presets[0].Colors;
    public ButtonShape ButtonShape { get; init; } = ButtonShape.Bubble;
    public ButtonLook ButtonLook { get; init; } = ButtonLook.Comic;
    public Pattern Pattern { get; init; } = Pattern.Dots;
    public bool HasThickOutlines { get; init; } = true;
    public Motion Motion { get; init; } = Motion.Auto;
    public Level MotionSpeed { get; init; } = Level.Medium;
    public Level MotionAmount { get; init; } = Level.Medium;
    /// <summary>Auftritte von Seiten und Kacheln, unabhängig vom Hintergrund.</summary>
    public Liveliness Liveliness { get; init; } = Liveliness.Full;

    [JsonIgnore] public StyleSpec Spec => StyleSpec.For(Style);

    [JsonIgnore]
    public Motion ActiveMotion => Motion != Motion.Auto ? Motion : Pattern switch
    {
        _ when Spec.IsQuiet => Motion.Off,
        Pattern.Dots => Motion.Bubbles,
        Pattern.Stripes => Motion.Stripes,
        Pattern.Petals => Motion.Petals,
        Pattern.SpeedLines => Motion.SpeedLines,
        Pattern.Grid => Motion.Grid,
        Pattern.Glow => Motion.Spotlight,
        Pattern.Stars => Motion.Stars,
        Pattern.Webs => Motion.Bats,
        Pattern.Sprinkles => Motion.Confetti,
        Pattern.Paper => Motion.Doodles,
        Pattern.Circuit => Motion.Data,
        _ => Motion.Clouds,
    };

    /// <summary>Dunkle Tinte für Konturen. Auf fast schwarzem Grund wäre sie unsichtbar, dort leuchtet die Akzentfarbe.</summary>
    [JsonIgnore] public Color Outline => Spec.IsQuiet ? Colors.Background.Text.WithAlpha(0.28) : Colors.Background.Luminance < 0.02 ? Colors.Accent.Color : Rgb.Ink;
    [JsonIgnore] public double OutlineWidth => HasThickOutlines ? 3 : 1;
    /// <summary>Versatz des harten Schattens.</summary>
    [JsonIgnore] public double Depth => HasThickOutlines ? 4 : 2;

    /// <summary>Fertig abgestimmtes Design für einen Stil. Danach lässt sich alles einzeln ändern.</summary>
    public static AppTheme Standard(AppStyle style)
    {
        var spec = StyleSpec.For(style);
        return new AppTheme
        {
            Style = style,
            Colors = Presets.First(preset => preset.Name == spec.Palette).Colors,
            ButtonShape = spec.ButtonShape,
            ButtonLook = spec.ButtonLook,
            Pattern = spec.Pattern,
            HasThickOutlines = spec.HasThickOutlines,
        };
    }

    /// <summary>Wechselt den Stil und behält, wie stark sich der Hintergrund bewegen soll.</summary>
    public AppTheme SwitchedTo(AppStyle style) => Standard(style) with
    {
        Liveliness = Liveliness, MotionSpeed = MotionSpeed, MotionAmount = MotionAmount, Motion = Motion == Motion.Off ? Motion.Off : Motion.Auto,
    };

    private static Preset Make(string name, uint background, uint surface, uint accent, uint highlight) =>
        new(name, new ThemeColors(new Rgb(background), new Rgb(surface), new Rgb(accent), new Rgb(highlight)));

    public static readonly Preset[] Presets =
    [
        Make("Pluuu", 0x5A2DD6, 0x7444E8, 0xFFD23F, 0xFF7AB6),
        Make("Kaugummi", 0xFFC2E2, 0xFFFFFF, 0xE8207A, 0x5CE1E6),
        Make("Popcorn", 0xFFF1D0, 0xFFFFFF, 0xD62839, 0xFFC300),
        Make("Ozean", 0x0B5F9A, 0x1577B8, 0xFFE066, 0x7CF5D6),
        Make("Dschungel", 0x1B6B36, 0x27803F, 0xFFB703, 0xC6F16D),
        Make("Sakura", 0x2A1533, 0x43224F, 0xFF6FA8, 0xFFC4DD),
        Make("Shonen", 0x101C3D, 0x1D2F60, 0xFF7A1A, 0xFFD60A),
        Make("Graphit", 0x101114, 0x1E2026, 0x4C9BFF, 0xE8EAEE),
        Make("Papier", 0xF4F5F7, 0xFFFFFF, 0x0A63E0, 0x1C1D21),
        Make("Arcade", 0x120826, 0x24104A, 0xFF3FA4, 0x2DE2FF),
        Make("Samt", 0x1C0A0E, 0x33141B, 0xE0B84C, 0xF3DFA8),
        Make("Mitternacht", 0x0B0D1A, 0x1B1F3B, 0x4DE1FF, 0xFF6BDE),
        Make("Tinte", 0xF1F0EC, 0xFFFFFF, 0x17171C, 0xE5383B),
        Make("Eisblau", 0x123B66, 0x2A5F94, 0x8FE3FF, 0xFFC4EA),
        Make("Neon City", 0x0B0C14, 0x1A1D2B, 0xFCEE0A, 0x00E5FF),
        Make("Weltall", 0x0A0F2C, 0x17204D, 0xFF8A3D, 0x7FB2FF),
        Make("Gruft", 0x140F1F, 0x261B38, 0x8BE04E, 0xFF7A1A),
        Make("Zuckerwatte", 0xFFD9EC, 0xFFFFFF, 0xC42579, 0x5CE1E6),
        Make("Skizzenblock", 0xFFFBEF, 0xFFFFFF, 0x2F5DFF, 0xFFE066),
        Make("Lava", 0x2B0B0B, 0x4A1414, 0xFF6B1A, 0xFFC23D),
        Make("Minze", 0xD4F5E4, 0xFFFFFF, 0x0B7F57, 0xFF9BB3),
        Make("Lavendel", 0x3A2E5F, 0x51437F, 0xC9A7FF, 0xFFD6F2),
        Make("Abendrot", 0x4A1942, 0x6B2A5B, 0xFFA04D, 0xFF8FA8),
        Make("Dunkel", 0x15161A, 0x23252B, 0xF1F2F4, 0xA9AFBA),
        Make("Tiefschwarz", 0x000000, 0x0C0C0F, 0xD5D8DE, 0x858B96),
    ];
}

/// <summary>Namen, unter denen die Auswahl in den Einstellungen steht.</summary>
public static class ThemeTitles
{
    public static string Title(this ButtonShape shape) => shape switch
    {
        ButtonShape.Bubble => "Blase", ButtonShape.Rounded => "Rund", ButtonShape.Angular => "Eckig",
        ButtonShape.Slanted => "Schräg", ButtonShape.Cut => "Abgeschnitten", _ => "Krumm",
    };

    public static string Title(this ButtonLook look) => look switch
    {
        ButtonLook.Comic => "Comic", ButtonLook.Flat => "Flach", ButtonLook.Outline => "Kontur", ButtonLook.Glow => "Leuchtend", _ => "Glas",
    };

    public static string Title(this Pattern pattern) => pattern switch
    {
        Pattern.Dots => "Punkte", Pattern.Stripes => "Streifen", Pattern.Petals => "Kirschblüten", Pattern.SpeedLines => "Speedlines",
        Pattern.Grid => "Neon-Gitter", Pattern.Glow => "Lichtschein", Pattern.Stars => "Sterne", Pattern.Webs => "Spinnweben",
        Pattern.Sprinkles => "Streusel", Pattern.Blobs => "Farbwolken", Pattern.Paper => "Papier", Pattern.Circuit => "Leiterbahnen", _ => "Keins",
    };

    public static string Title(this Motion motion) => motion switch
    {
        Motion.Auto => "Passend zum Stil", Motion.Off => "Aus", Motion.Stars => "Sternenhimmel", Motion.Petals => "Blütenregen",
        Motion.Confetti => "Konfetti", Motion.Bubbles => "Blasen", Motion.Snow => "Schnee", Motion.Embers => "Funken", Motion.Bats => "Fledermäuse",
        Motion.Doodles => "Kritzeleien", Motion.Data => "Datenstrom", Motion.Grid => "Neon-Fahrt", Motion.Clouds => "Farbwolken",
        Motion.Stripes => "Streifen", Motion.SpeedLines => "Speedlines", _ => "Scheinwerfer",
    };

    public static string Title(this Liveliness liveliness) => liveliness switch { Liveliness.Full => "Viele", Liveliness.Calm => "Wenige", _ => "Keine" };
    public static double Factor(this Level level) => level switch { Level.Low => 0.5, Level.Medium => 1, _ => 1.9 };
    public static string SpeedTitle(this Level level) => level switch { Level.Low => "Langsam", Level.Medium => "Normal", _ => "Schnell" };
    public static string AmountTitle(this Level level) => level switch { Level.Low => "Wenig", Level.Medium => "Normal", _ => "Viel" };

    /// <summary>Zeichnet die Bewegung dasselbe wie das Muster, bleibt das unbewegte weg.</summary>
    public static bool Replaces(this Motion motion, Pattern pattern) =>
        (motion, pattern) is (Motion.Grid, Pattern.Grid) or (Motion.Stripes, Pattern.Stripes) or (Motion.Clouds, Pattern.Blobs);
}
