using Avalonia.Media;

namespace PluuuPlayer.Design;

/// <summary>Grundstil der App. Was ihn ausmacht, steht vollständig in seiner <see cref="StyleSpec"/>.</summary>
public enum AppStyle { Cartoon, Anime, Manga, Modern, Glass, Retro, Cyber, Space, Cinema, Spooky, Candy, Sketch, Dark, UltraDark }

public enum FrameKind { Comic, Cut, Soft, Pixel, Gold, Manga, Orbit, Drip, Bubble, Glass, Sketch, Circuit }
public enum HeadingKind { Sticker, Ribbon, Plain, Terminal, Rule, Caption, Orbit, Glow, Candy, Glass, Marker, Hazard }
public enum LetteringKind { Outlined, Accent, Soft, Glow }
public enum StickerKind { Pill, Slanted, Soft, Boxed, Inverted, Glass, Marker }
public enum DiscKind { Comic, Diamond, Frosted, Square, Ring, Burst, Planet, Glow, Scalloped, Sketch, Hexagon }
public enum FontDesign { Default, Rounded, Serif, Monospaced }
public enum BarStyle { Line, Tube, Energy, Candy, Segments }

/// <summary>Überschriften und kurze Texte. Jeder Stil spricht seine eigene Sprache. In <paramref name="Latest"/> steht "{0}" für den Namen der Mediathek.</summary>
public sealed record StyleWords(
    string Resume, string NextUp, string Latest, string Cast, string Similar, string Empty, string Error, string Recent, string Ideas);

public sealed record AreaSymbols(string Home, string Libraries, string Search, string Settings);

/// <summary>Die Werte stammen aus StyleSpec.swift.</summary>
public sealed record StyleSpec(
    string Title, FontDesign Font, FrameKind Frame, HeadingKind Heading, LetteringKind Lettering, StickerKind Sticker, DiscKind Disc, BarStyle Bar,
    AreaSymbols Areas, StyleWords Words, string Palette, ButtonShape ButtonShape, ButtonLook ButtonLook, Pattern Pattern)
{
    public bool IsItalic { get; init; }
    public bool HasThickOutlines { get; init; }
    /// <summary>Dunkel und ruhig: Von selbst bewegt sich nichts, und Konturen bleiben unauffällig.</summary>
    public bool IsQuiet { get; init; }

    /// <summary>Reihenfolge in der Auswahl. Die beiden dunklen stehen vorn, damit man sie nicht suchen muss.</summary>
    public static readonly AppStyle[] InOrder = [AppStyle.Cartoon, AppStyle.Dark, AppStyle.UltraDark, .. Enum.GetValues<AppStyle>().Where(style => style is not (AppStyle.Cartoon or AppStyle.Dark or AppStyle.UltraDark))];

    public static StyleSpec For(AppStyle style) => All[(int)style];

    public FontFamily FontFamily => Families[(int)Font];

    // Auf dem iPhone sind das San Francisco, SF Rounded, New York und SF Mono. Windows bringt keine runde Schrift mit.
    private static readonly FontFamily[] Families =
    [
        new("Segoe UI"),
        new("avares://PluuuPlayer/Assets/Schrift#Nunito"),
        new("Georgia"),
        new("Cascadia Mono, Consolas"),
    ];

    private static StyleSpec Calm(string title, string palette) =>
        new(title, FontDesign.Default, FrameKind.Soft, HeadingKind.Plain, LetteringKind.Soft, StickerKind.Soft, DiscKind.Frosted, BarStyle.Line,
            new(Symbols.HomeLine, Symbols.Layers, Symbols.Search, Symbols.GearLine),
            new("Weiterschauen", "Als Nächstes", "Neu in {0}", "Besetzung", "Ähnliche Titel", "Nichts vorhanden", "Etwas ging schief", "Zuletzt gesucht", "Vorschläge"),
            palette, ButtonShape.Rounded, ButtonLook.Flat, Pattern.None) { IsQuiet = true };

    private static readonly StyleSpec[] All =
    [
        new("Cartoon", FontDesign.Rounded, FrameKind.Comic, HeadingKind.Sticker, LetteringKind.Outlined, StickerKind.Pill, DiscKind.Comic, BarStyle.Tube,
            new(Symbols.Home, Symbols.Grid, Symbols.Search, Symbols.Gear),
            new("Weiter geht's!", "Gleich dran!", "Frisch: {0}", "Wer spielt mit?", "Mehr davon!", "Nix da!", "Oh nein!", "Zuletzt gesucht", "Wie wär's damit?"),
            "Pluuu", ButtonShape.Bubble, ButtonLook.Comic, Pattern.Dots) { HasThickOutlines = true },
        new("Anime", FontDesign.Default, FrameKind.Cut, HeadingKind.Ribbon, LetteringKind.Accent, StickerKind.Slanted, DiscKind.Diamond, BarStyle.Energy,
            new(Symbols.Sparkles, Symbols.Shelf, Symbols.Search, Symbols.Sliders),
            new("Nächste Mission", "Neue Folgen", "Neu erschienen: {0}", "Charaktere", "Gleiche Welt", "Hier ist niemand …", "Nani?!", "Letzte Suchen", "Vom Schicksal bestimmt"),
            "Sakura", ButtonShape.Slanted, ButtonLook.Glow, Pattern.Petals) { IsItalic = true },
        new("Manga", FontDesign.Default, FrameKind.Manga, HeadingKind.Caption, LetteringKind.Outlined, StickerKind.Inverted, DiscKind.Burst, BarStyle.Line,
            new(Symbols.BookOpen, Symbols.Shelf, Symbols.TextSearch, Symbols.Brush),
            new("Nächstes Kapitel", "Fortsetzung folgt", "Neuer Band: {0}", "Figuren", "Gleicher Zeichenstil", "Leere Seite", "Gah!!", "Rückblende", "Empfohlene Bände"),
            "Tinte", ButtonShape.Angular, ButtonLook.Comic, Pattern.SpeedLines) { HasThickOutlines = true },
        new("Modern", FontDesign.Default, FrameKind.Soft, HeadingKind.Plain, LetteringKind.Soft, StickerKind.Soft, DiscKind.Frosted, BarStyle.Line,
            new(Symbols.HomeLine, Symbols.Layers, Symbols.Search, Symbols.GearLine),
            new("Weiterschauen", "Als Nächstes", "Neu in {0}", "Besetzung", "Ähnliche Titel", "Nichts vorhanden", "Etwas ging schief", "Zuletzt gesucht", "Vorschläge"),
            "Graphit", ButtonShape.Rounded, ButtonLook.Flat, Pattern.None),
        new("Glas", FontDesign.Rounded, FrameKind.Glass, HeadingKind.Glass, LetteringKind.Soft, StickerKind.Glass, DiscKind.Frosted, BarStyle.Line,
            new(Symbols.Drop, Symbols.Squares, Symbols.Search, Symbols.HalfCircle),
            new("Weiter", "Danach", "Neu in {0}", "Mitwirkende", "Verwandtes", "Klar und leer", "Kurz getrübt", "Zuletzt", "Für dich"),
            "Eisblau", ButtonShape.Bubble, ButtonLook.Glass, Pattern.Blobs),
        new("Retro", FontDesign.Monospaced, FrameKind.Pixel, HeadingKind.Terminal, LetteringKind.Accent, StickerKind.Boxed, DiscKind.Square, BarStyle.Segments,
            new(Symbols.Gamepad, Symbols.Disc, Symbols.Scope, Symbols.Wrench),
            new("Weiterspielen", "Nächstes Level", "Neu geladen: {0}", "Spieler", "Bonusrunde", "Game over", "Fehler 404", "Letzte Eingaben", "Highscore-Tipps"),
            "Arcade", ButtonShape.Angular, ButtonLook.Outline, Pattern.Grid) { HasThickOutlines = true },
        new("Cyber", FontDesign.Monospaced, FrameKind.Circuit, HeadingKind.Hazard, LetteringKind.Glow, StickerKind.Boxed, DiscKind.Hexagon, BarStyle.Segments,
            new(Symbols.Chip, Symbols.Server, Symbols.Barcode, Symbols.Terminal),
            new("Sitzung fortsetzen", "Nächster Upload", "Neue Daten: {0}", "Identitäten", "Gleiches Netzwerk", "Keine Daten", "Systemfehler", "Suchprotokoll", "Vom Netz empfohlen"),
            "Neon City", ButtonShape.Cut, ButtonLook.Flat, Pattern.Circuit),
        new("Weltraum", FontDesign.Rounded, FrameKind.Orbit, HeadingKind.Orbit, LetteringKind.Glow, StickerKind.Pill, DiscKind.Planet, BarStyle.Energy,
            new(Symbols.MoonStars, Symbols.Hexagons, Symbols.Scope, Symbols.Antenna),
            new("Kurs fortsetzen", "Nächster Sprung", "Neu entdeckt: {0}", "Crew", "Nachbargalaxien", "Nichts als Leere", "Houston, ein Problem!", "Logbuch", "Unerforscht"),
            "Weltall", ButtonShape.Bubble, ButtonLook.Glow, Pattern.Stars),
        new("Kino", FontDesign.Serif, FrameKind.Gold, HeadingKind.Rule, LetteringKind.Soft, StickerKind.Boxed, DiscKind.Ring, BarStyle.Line,
            new(Symbols.Popcorn, Symbols.FilmStack, Symbols.Binoculars, Symbols.Masks),
            new("Zweiter Akt", "Demnächst im Saal", "Premiere: {0}", "In den Hauptrollen", "Im selben Programm", "Der Saal ist leer", "Filmriss!", "Letzte Vorstellungen", "Unser Programm"),
            "Samt", ButtonShape.Angular, ButtonLook.Flat, Pattern.Glow),
        new("Grusel", FontDesign.Serif, FrameKind.Drip, HeadingKind.Glow, LetteringKind.Glow, StickerKind.Soft, DiscKind.Glow, BarStyle.Tube,
            new(Symbols.Moon, Symbols.Door, Symbols.Flashlight, Symbols.Eye),
            new("Weitergruseln", "Es kommt näher …", "Frisch ausgegraben: {0}", "Finstere Gestalten", "Aus derselben Gruft", "Totenstille", "Es spukt!", "Geister der Vergangenheit", "Trau dich!"),
            "Gruft", ButtonShape.Wobbly, ButtonLook.Glow, Pattern.Webs) { IsItalic = true },
        new("Candy", FontDesign.Rounded, FrameKind.Bubble, HeadingKind.Candy, LetteringKind.Accent, StickerKind.Pill, DiscKind.Scalloped, BarStyle.Candy,
            new(Symbols.Cake, Symbols.Gift, Symbols.Search, Symbols.Wand),
            new("Weiternaschen", "Nächste Leckerei", "Frisch gebacken: {0}", "Süße Stars", "Gleiche Sorte", "Naschdose leer", "Ups, verkrümelt!", "Zuletzt genascht", "Probier mal!"),
            "Zuckerwatte", ButtonShape.Bubble, ButtonLook.Comic, Pattern.Sprinkles),
        new("Skizze", FontDesign.Rounded, FrameKind.Sketch, HeadingKind.Marker, LetteringKind.Outlined, StickerKind.Marker, DiscKind.Sketch, BarStyle.Tube,
            new(Symbols.Pencil, Symbols.Notebook, Symbols.Search, Symbols.Eraser),
            new("Weiterkritzeln", "Nächste Seite", "Neu im Heft: {0}", "Die Figuren", "Ähnliche Skizzen", "Leeres Blatt", "Verzeichnet!", "Notizen", "Ideenblatt"),
            "Skizzenblock", ButtonShape.Wobbly, ButtonLook.Outline, Pattern.Paper),
        Calm("Dark", "Dunkel"),
        // Reines Schwarz: Auf OLED-Bildschirmen bleiben diese Punkte ganz aus.
        Calm("Ultra Dark", "Tiefschwarz"),
    ];
}
