package app.pluuu.player.design

import kotlinx.serialization.Serializable

/** Grundstil der App. Was ihn ausmacht, steht vollständig in seiner [StyleSpec]. */
@Serializable
enum class AppStyle { Cartoon, Anime, Manga, Modern, Glass, Retro, Cyber, Space, Cinema, Spooky, Candy, Sketch, Dark, UltraDark }

enum class FrameKind { Comic, Cut, Soft, Pixel, Gold, Manga, Orbit, Drip, Bubble, Glass, Sketch, Circuit }
enum class HeadingKind { Sticker, Ribbon, Plain, Terminal, Rule, Caption, Orbit, Glow, Candy, Glass, Marker, Hazard }
enum class LetteringKind { Outlined, Accent, Soft, Glow }
enum class StickerKind { Pill, Slanted, Soft, Boxed, Inverted, Glass, Marker }
enum class DiscKind { Comic, Diamond, Frosted, Square, Ring, Burst, Planet, Glow, Scalloped, Sketch, Hexagon }
enum class FontDesign { Default, Rounded, Serif, Monospaced }

@Serializable
enum class BarStyle(val title: String) { Line("Linie"), Tube("Comic-Röhre"), Energy("Energie"), Candy("Zuckerstange"), Segments("Blöcke") }

/** Überschriften und kurze Texte. Jeder Stil spricht seine eigene Sprache. In [latest] steht "{0}" für den Namen der Mediathek. */
class StyleWords(
    val resume: String, val nextUp: String, val latest: String, val cast: String, val similar: String, val empty: String, val error: String, val recent: String, val ideas: String,
)

class AreaSymbols(val home: String, val libraries: String, val search: String, val settings: String)

/** Die Werte stammen aus StyleSpec.swift. */
class StyleSpec(
    val title: String, val font: FontDesign, val frame: FrameKind, val heading: HeadingKind, val lettering: LetteringKind, val sticker: StickerKind, val disc: DiscKind,
    val bar: BarStyle, val areas: AreaSymbols, val words: StyleWords, val palette: String, val buttonShape: ButtonShape, val buttonLook: ButtonLook, val pattern: Pattern,
    val isItalic: Boolean = false, val hasThickOutlines: Boolean = false,
    /** Dunkel und ruhig: Von selbst bewegt sich nichts, und Konturen bleiben unauffällig. */
    val isQuiet: Boolean = false,
)

val AppStyle.spec: StyleSpec get() = specs.getValue(this)

/** Reihenfolge in der Auswahl. Die beiden dunklen stehen vorn, damit man sie nicht suchen muss. */
val orderedStyles: List<AppStyle> = listOf(AppStyle.Cartoon, AppStyle.Dark, AppStyle.UltraDark).let { first -> first + (AppStyle.entries - first.toSet()) }

/** Die dunklen Stile haben kein eigenes Kostüm. */
val costumeStyles: List<AppStyle> = AppStyle.entries - setOf(AppStyle.Dark, AppStyle.UltraDark)

private fun calm(title: String, palette: String) = StyleSpec(
    title, FontDesign.Default, FrameKind.Soft, HeadingKind.Plain, LetteringKind.Soft, StickerKind.Soft, DiscKind.Frosted, BarStyle.Line,
    AreaSymbols(Symbols.HomeLine, Symbols.Layers, Symbols.Search, Symbols.GearLine),
    StyleWords("Weiterschauen", "Als Nächstes", "Neu in {0}", "Besetzung", "Ähnliche Titel", "Nichts vorhanden", "Etwas ging schief", "Zuletzt gesucht", "Vorschläge"),
    palette, ButtonShape.Rounded, ButtonLook.Flat, Pattern.None, isQuiet = true,
)

private val specs: Map<AppStyle, StyleSpec> = mapOf(
    AppStyle.Cartoon to StyleSpec(
        "Cartoon", FontDesign.Rounded, FrameKind.Comic, HeadingKind.Sticker, LetteringKind.Outlined, StickerKind.Pill, DiscKind.Comic, BarStyle.Tube,
        AreaSymbols(Symbols.Home, Symbols.Grid, Symbols.Search, Symbols.Gear),
        StyleWords("Weiter geht's!", "Gleich dran!", "Frisch: {0}", "Wer spielt mit?", "Mehr davon!", "Nix da!", "Oh nein!", "Zuletzt gesucht", "Wie wär's damit?"),
        "Pluuu", ButtonShape.Bubble, ButtonLook.Comic, Pattern.Dots, hasThickOutlines = true,
    ),
    AppStyle.Anime to StyleSpec(
        "Anime", FontDesign.Default, FrameKind.Cut, HeadingKind.Ribbon, LetteringKind.Accent, StickerKind.Slanted, DiscKind.Diamond, BarStyle.Energy,
        AreaSymbols(Symbols.Sparkles, Symbols.Shelf, Symbols.Search, Symbols.Sliders),
        StyleWords("Nächste Mission", "Neue Folgen", "Neu erschienen: {0}", "Charaktere", "Gleiche Welt", "Hier ist niemand …", "Nani?!", "Letzte Suchen", "Vom Schicksal bestimmt"),
        "Sakura", ButtonShape.Slanted, ButtonLook.Glow, Pattern.Petals, isItalic = true,
    ),
    AppStyle.Manga to StyleSpec(
        "Manga", FontDesign.Default, FrameKind.Manga, HeadingKind.Caption, LetteringKind.Outlined, StickerKind.Inverted, DiscKind.Burst, BarStyle.Line,
        AreaSymbols(Symbols.BookOpen, Symbols.Shelf, Symbols.TextSearch, Symbols.Brush),
        StyleWords("Nächstes Kapitel", "Fortsetzung folgt", "Neuer Band: {0}", "Figuren", "Gleicher Zeichenstil", "Leere Seite", "Gah!!", "Rückblende", "Empfohlene Bände"),
        "Tinte", ButtonShape.Angular, ButtonLook.Comic, Pattern.SpeedLines, hasThickOutlines = true,
    ),
    AppStyle.Modern to StyleSpec(
        "Modern", FontDesign.Default, FrameKind.Soft, HeadingKind.Plain, LetteringKind.Soft, StickerKind.Soft, DiscKind.Frosted, BarStyle.Line,
        AreaSymbols(Symbols.HomeLine, Symbols.Layers, Symbols.Search, Symbols.GearLine),
        StyleWords("Weiterschauen", "Als Nächstes", "Neu in {0}", "Besetzung", "Ähnliche Titel", "Nichts vorhanden", "Etwas ging schief", "Zuletzt gesucht", "Vorschläge"),
        "Graphit", ButtonShape.Rounded, ButtonLook.Flat, Pattern.None,
    ),
    AppStyle.Glass to StyleSpec(
        "Glas", FontDesign.Rounded, FrameKind.Glass, HeadingKind.Glass, LetteringKind.Soft, StickerKind.Glass, DiscKind.Frosted, BarStyle.Line,
        AreaSymbols(Symbols.Drop, Symbols.Squares, Symbols.Search, Symbols.HalfCircle),
        StyleWords("Weiter", "Danach", "Neu in {0}", "Mitwirkende", "Verwandtes", "Klar und leer", "Kurz getrübt", "Zuletzt", "Für dich"),
        "Eisblau", ButtonShape.Bubble, ButtonLook.Glass, Pattern.Blobs,
    ),
    AppStyle.Retro to StyleSpec(
        "Retro", FontDesign.Monospaced, FrameKind.Pixel, HeadingKind.Terminal, LetteringKind.Accent, StickerKind.Boxed, DiscKind.Square, BarStyle.Segments,
        AreaSymbols(Symbols.Gamepad, Symbols.Disc, Symbols.Scope, Symbols.Wrench),
        StyleWords("Weiterspielen", "Nächstes Level", "Neu geladen: {0}", "Spieler", "Bonusrunde", "Game over", "Fehler 404", "Letzte Eingaben", "Highscore-Tipps"),
        "Arcade", ButtonShape.Angular, ButtonLook.Outline, Pattern.Grid, hasThickOutlines = true,
    ),
    AppStyle.Cyber to StyleSpec(
        "Cyber", FontDesign.Monospaced, FrameKind.Circuit, HeadingKind.Hazard, LetteringKind.Glow, StickerKind.Boxed, DiscKind.Hexagon, BarStyle.Segments,
        AreaSymbols(Symbols.Chip, Symbols.Server, Symbols.Barcode, Symbols.Terminal),
        StyleWords("Sitzung fortsetzen", "Nächster Upload", "Neue Daten: {0}", "Identitäten", "Gleiches Netzwerk", "Keine Daten", "Systemfehler", "Suchprotokoll", "Vom Netz empfohlen"),
        "Neon City", ButtonShape.Cut, ButtonLook.Flat, Pattern.Circuit,
    ),
    AppStyle.Space to StyleSpec(
        "Weltraum", FontDesign.Rounded, FrameKind.Orbit, HeadingKind.Orbit, LetteringKind.Glow, StickerKind.Pill, DiscKind.Planet, BarStyle.Energy,
        AreaSymbols(Symbols.MoonStars, Symbols.Hexagons, Symbols.Scope, Symbols.Antenna),
        StyleWords("Kurs fortsetzen", "Nächster Sprung", "Neu entdeckt: {0}", "Crew", "Nachbargalaxien", "Nichts als Leere", "Houston, ein Problem!", "Logbuch", "Unerforscht"),
        "Weltall", ButtonShape.Bubble, ButtonLook.Glow, Pattern.Stars,
    ),
    AppStyle.Cinema to StyleSpec(
        "Kino", FontDesign.Serif, FrameKind.Gold, HeadingKind.Rule, LetteringKind.Soft, StickerKind.Boxed, DiscKind.Ring, BarStyle.Line,
        AreaSymbols(Symbols.Popcorn, Symbols.FilmStack, Symbols.Binoculars, Symbols.Masks),
        StyleWords("Zweiter Akt", "Demnächst im Saal", "Premiere: {0}", "In den Hauptrollen", "Im selben Programm", "Der Saal ist leer", "Filmriss!", "Letzte Vorstellungen", "Unser Programm"),
        "Samt", ButtonShape.Angular, ButtonLook.Flat, Pattern.Glow,
    ),
    AppStyle.Spooky to StyleSpec(
        "Grusel", FontDesign.Serif, FrameKind.Drip, HeadingKind.Glow, LetteringKind.Glow, StickerKind.Soft, DiscKind.Glow, BarStyle.Tube,
        AreaSymbols(Symbols.Moon, Symbols.Door, Symbols.Flashlight, Symbols.Eye),
        StyleWords("Weitergruseln", "Es kommt näher …", "Frisch ausgegraben: {0}", "Finstere Gestalten", "Aus derselben Gruft", "Totenstille", "Es spukt!", "Geister der Vergangenheit", "Trau dich!"),
        "Gruft", ButtonShape.Wobbly, ButtonLook.Glow, Pattern.Webs, isItalic = true,
    ),
    AppStyle.Candy to StyleSpec(
        "Candy", FontDesign.Rounded, FrameKind.Bubble, HeadingKind.Candy, LetteringKind.Accent, StickerKind.Pill, DiscKind.Scalloped, BarStyle.Candy,
        AreaSymbols(Symbols.Cake, Symbols.Gift, Symbols.Search, Symbols.Wand),
        StyleWords("Weiternaschen", "Nächste Leckerei", "Frisch gebacken: {0}", "Süße Stars", "Gleiche Sorte", "Naschdose leer", "Ups, verkrümelt!", "Zuletzt genascht", "Probier mal!"),
        "Zuckerwatte", ButtonShape.Bubble, ButtonLook.Comic, Pattern.Sprinkles,
    ),
    AppStyle.Sketch to StyleSpec(
        "Skizze", FontDesign.Rounded, FrameKind.Sketch, HeadingKind.Marker, LetteringKind.Outlined, StickerKind.Marker, DiscKind.Sketch, BarStyle.Tube,
        AreaSymbols(Symbols.Pencil, Symbols.Notebook, Symbols.Search, Symbols.Eraser),
        StyleWords("Weiterkritzeln", "Nächste Seite", "Neu im Heft: {0}", "Die Figuren", "Ähnliche Skizzen", "Leeres Blatt", "Verzeichnet!", "Notizen", "Ideenblatt"),
        "Skizzenblock", ButtonShape.Wobbly, ButtonLook.Outline, Pattern.Paper,
    ),
    AppStyle.Dark to calm("Dark", "Dunkel"),
    // Reines Schwarz: Auf OLED-Bildschirmen bleiben diese Punkte ganz aus.
    AppStyle.UltraDark to calm("Ultra Dark", "Tiefschwarz"),
)
