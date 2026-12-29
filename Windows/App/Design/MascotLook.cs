using SkiaSharp;

namespace PluuuPlayer.Design;

// Was man an der Figur einstellen kann. Neue Einträge immer hinten anfügen, die Namen stehen in der gespeicherten Datei.
public enum Headwear { None, Headband, Headphones, Crown, PartyHat, WizardHat, SantaHat, Cap, Flower, Helmet }
public enum Eyewear { None, Cinema, Visor, Pixel, Hearts, Round }
public enum Extra { None, BowTie, Lollipop, Pencil, Wings, Scarf, Popcorn }
public enum EyeKind { Normal, Stars, Hearts, Happy, Sleepy, Cat }
public enum Skin { Plain, Sprinkles, Shine, Ink, Sketch, Dots, Stripes }
public enum Temper { Cheerful, Calm, Dancing, Floating, Still }

/// <summary>Farben und Kleidung, fertig zum Zeichnen.</summary>
internal sealed record Outfit(
    SKColor Body, SKColor Dark, SKColor Light, SKColor Leaf, SKColor Cheek, SKColor Beak, SKColor EyeWhite,
    Headwear Head, Eyewear Glasses, Extra Extra, EyeKind Eyes, Skin Skin)
{
    /// <summary>Hohe Hüte brauchen Platz über dem Blatt. Dann rückt die Figur etwas nach unten und wird kleiner.</summary>
    public float Headroom => Head is Headwear.PartyHat or Headwear.WizardHat or Headwear.SantaHat ? 170 : Head is Headwear.Crown ? 60 : 0;
}

/// <summary>Die Figur der App, wie sie der Benutzer gestaltet hat. null heißt überall: passend zum Kostüm.</summary>
public sealed record MascotLook
{
    public string Name { get; init; } = "Pluuu";
    /// <summary>null: passend zum Stil der App.</summary>
    public AppStyle? Costume { get; init; }
    public Headwear? Head { get; init; }
    public Eyewear? Glasses { get; init; }
    public Extra? Extra { get; init; }
    public EyeKind? Eyes { get; init; }
    public Skin? Skin { get; init; }
    public bool UsesOwnColors { get; init; }
    public Rgb Body { get; init; } = new(0x7B3FF2);
    public Rgb Leaf { get; init; } = new(0x4CD964);
    public Rgb Beak { get; init; } = new(0xFFD23F);
    public Temper Temper { get; init; } = Temper.Cheerful;
    public Level Speed { get; init; } = Level.Medium;
    public Level Size { get; init; } = Level.Medium;
    public bool FollowsMouse { get; init; } = true;
    public bool Talks { get; init; } = true;

    internal Outfit Dress(AppStyle style)
    {
        var chosen = Costume ?? style;
        // Die dunklen Stile haben kein eigenes Kostüm.
        var costume = Costumes[(int)(chosen is AppStyle.Dark or AppStyle.UltraDark ? AppStyle.Modern : chosen)];
        costume = costume with
        {
            Head = Head ?? costume.Head, Glasses = Glasses ?? costume.Glasses, Extra = Extra ?? costume.Extra, Eyes = Eyes ?? costume.Eyes, Skin = Skin ?? costume.Skin,
        };
        if (!UsesOwnColors) return costume;
        var body = Skia(Body);
        return costume with { Body = body, Dark = Mix(body, new SKColor(0xFF12062A), 0.32f), Light = Mix(body, SKColors.White, 0.38f), Leaf = Skia(Leaf), Beak = Skia(Beak) };
    }

    /// <summary>Würfelt Kleidung und Farben. Name und Verhalten bleiben.</summary>
    public MascotLook Shuffled(Random random)
    {
        T Any<T>() where T : struct, Enum => random.GetItems(Enum.GetValues<T>(), 1)[0];
        Rgb Bright(double hue)
        {
            var color = SKColor.FromHsv((float)(hue % 360), random.Next(45, 90), random.Next(80, 100));
            return new Rgb((uint)(color.Red << 16 | color.Green << 8 | color.Blue));
        }
        var hue = random.NextDouble() * 360;
        return this with
        {
            Costume = AppStyle.Cartoon, Head = Any<Headwear>(), Glasses = random.Next(2) == 0 ? Eyewear.None : Any<Eyewear>(), Extra = Any<Extra>(),
            Eyes = random.Next(2) == 0 ? EyeKind.Normal : Any<EyeKind>(), Skin = random.Next(3) == 0 ? Any<Skin>() : Design.Skin.Plain,
            UsesOwnColors = true, Body = Bright(hue), Leaf = Bright(hue + 120), Beak = Bright(hue + 190),
        };
    }

    private static SKColor Skia(Rgb color) => new(0xFF000000 | color.Hex);

    private static SKColor Mix(SKColor one, SKColor other, float part)
    {
        byte Blend(byte a, byte b) => (byte)(a + (b - a) * part);
        return new SKColor(Blend(one.Red, other.Red), Blend(one.Green, other.Green), Blend(one.Blue, other.Blue));
    }

    private static Outfit Make(uint body, uint dark, uint light, uint leaf = 0x4CD964, uint cheek = 0xFF5FA2, uint beak = 0xFFD23F, uint eye = 0xFFFFFF)
    {
        static SKColor Color(uint hex) => new(0xFF000000 | hex);
        return new Outfit(Color(body), Color(dark), Color(light), Color(leaf), Color(cheek), Color(beak), Color(eye),
            Headwear.None, Eyewear.None, Design.Extra.None, EyeKind.Normal, Design.Skin.Plain);
    }

    private static readonly Outfit Plain = Make(0x7B3FF2, 0x5A22C8, 0xA67BFF);

    /// <summary>In der Reihenfolge von <see cref="AppStyle"/>, nachgezeichnet nach den Bildern in Art.xcassets.</summary>
    private static readonly Outfit[] Costumes =
    [
        Plain,
        Plain with { Head = Headwear.Headband, Eyes = EyeKind.Stars },
        Make(0x555555, 0x000000, 0x999999, 0xD4D4D4, 0x6D6D6D, 0xF3F3F3) with { Eyes = EyeKind.Stars, Skin = Design.Skin.Ink },
        Plain with { Head = Headwear.Headphones },
        Make(0x74B4F5, 0x59A5F0, 0xFFFFFF, cheek: 0xFFB3DD, beak: 0xFFFFFF) with { Skin = Design.Skin.Shine },
        Make(0xC22BD6, 0x7A159C, 0xFF7BF0) with { Glasses = Eyewear.Pixel },
        Make(0x23263A, 0x12141F, 0x4A5072, 0x00E5C0, 0xFF2E63, 0xFCEE0A) with { Glasses = Eyewear.Visor },
        Make(0x4A7BF3, 0x3257C0, 0x8FB4FF) with { Head = Headwear.Helmet },
        Make(0x8E2440, 0x5F1228, 0xC0566F) with { Glasses = Eyewear.Cinema, Extra = Design.Extra.BowTie },
        Make(0x5FAE3A, 0x35761F, 0xA5E06D, 0x6B3FA0, 0x3F8A2A, 0xFF7A1A, 0xFFF3A8) with { Extra = Design.Extra.Wings },
        Make(0xFF86C2, 0xE4559D, 0xFFC4E2, 0x7CF5D6, 0xFF4F8F, 0xFFF27A) with { Extra = Design.Extra.Lollipop, Skin = Design.Skin.Sprinkles },
        Make(0xFFFDF5, 0xEFE9D6, 0xFFFDF5, 0xDFF3D6, 0xFFC7D6, 0xFFE9A0) with { Extra = Design.Extra.Pencil, Skin = Design.Skin.Sketch },
    ];
}

public static class MascotTitles
{
    public static string Title(this Headwear head) => head switch
    {
        Headwear.None => "Nichts", Headwear.Headband => "Stirnband", Headwear.Headphones => "Kopfhörer", Headwear.Crown => "Krone", Headwear.PartyHat => "Partyhut",
        Headwear.WizardHat => "Zauberhut", Headwear.SantaHat => "Wintermütze", Headwear.Cap => "Kappe", Headwear.Flower => "Blume", _ => "Raumhelm",
    };

    public static string Title(this Eyewear glasses) => glasses switch
    {
        Eyewear.None => "Keine", Eyewear.Cinema => "3D-Brille", Eyewear.Visor => "Visier", Eyewear.Pixel => "Pixelbrille", Eyewear.Hearts => "Herzbrille", _ => "Runde Brille",
    };

    public static string Title(this Extra extra) => extra switch
    {
        Extra.None => "Nichts", Extra.BowTie => "Fliege", Extra.Lollipop => "Lutscher", Extra.Pencil => "Bleistift", Extra.Wings => "Flügel", Extra.Scarf => "Schal", _ => "Popcorn",
    };

    public static string Title(this EyeKind eyes) => eyes switch
    {
        EyeKind.Normal => "Normal", EyeKind.Stars => "Sterne", EyeKind.Hearts => "Herzen", EyeKind.Happy => "Fröhlich", EyeKind.Sleepy => "Müde", _ => "Katze",
    };

    public static string Title(this Skin skin) => skin switch
    {
        Skin.Plain => "Einfarbig", Skin.Sprinkles => "Streusel", Skin.Shine => "Glas", Skin.Ink => "Tusche", Skin.Sketch => "Skizze", Skin.Dots => "Punkte", _ => "Streifen",
    };

    public static string Title(this Temper temper) => temper switch
    {
        Temper.Cheerful => "Fröhlich", Temper.Calm => "Ruhig", Temper.Dancing => "Tanzt", Temper.Floating => "Schwebt", _ => "Steht still",
    };

    public static string SizeTitle(this Level level) => level switch { Level.Low => "Klein", Level.Medium => "Normal", _ => "Groß" };
}
