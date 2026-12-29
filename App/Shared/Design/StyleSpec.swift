import SwiftUI

/// Grundstil der App. Was ihn ausmacht, steht vollständig in seinem `StyleSpec`.
enum AppStyle: String, Codable, CaseIterable, Identifiable {
    // Die Reihenfolge gilt auch in der Auswahl. Dunkel suchen viele, deshalb steht es vorn.
    case cartoon, dark, ultraDark, anime, manga, modern, glass, retro, cyber, space, cinema, spooky, candy, sketch

    var id: Self { self }

    var spec: StyleSpec {
        switch self {
        case .cartoon: .cartoon
        case .dark: .dark
        case .ultraDark: .ultraDark
        case .anime: .anime
        case .manga: .manga
        case .modern: .modern
        case .glass: .glass
        case .retro: .retro
        case .cyber: .cyber
        case .space: .space
        case .cinema: .cinema
        case .spooky: .spooky
        case .candy: .candy
        case .sketch: .sketch
        }
    }

    var title: String { spec.title }
    /// Dark und Ultra Dark: nichts bewegt sich, nichts leuchtet.
    var isQuiet: Bool { self == .dark || self == .ultraDark }
    /// Kostüm der Figur. Die dunklen Stile haben kein eigenes.
    var costume: AppStyle { isQuiet ? .modern : self }
}

/// Überschriften und kurze Texte. Jeder Stil spricht seine eigene Sprache.
struct StyleWords {
    let resume: String
    let nextUp: String
    /// "%@" steht für den Namen der Mediathek.
    let latest: String
    let cast: String
    let similar: String
    let empty: String
    let error: String
    let recent: String
    let ideas: String
}

struct TabSymbols {
    let home: String
    let libraries: String
    let search: String
    let settings: String
}

struct StyleSpec {
    enum Frame { case comic, cut, soft, pixel, gold, manga, orbit, drip, bubble, glass, sketch, circuit }
    enum Heading { case sticker, ribbon, plain, terminal, rule, caption, orbit, glow, candy, glass, marker, hazard }
    enum Lettering { case outlined, accent, soft, glow }
    enum StickerKind { case pill, slanted, soft, boxed, inverted, glass, marker }
    enum Disc { case comic, diamond, frosted, square, ring, burst, planet, glow, scalloped, sketch, hexagon }

    let title: String
    let fontDesign: Font.Design
    var isItalic = false
    let frame: Frame
    let heading: Heading
    let lettering: Lettering
    let sticker: StickerKind
    let disc: Disc
    let bar: PlayerLook.BarStyle
    let tabs: TabSymbols
    let words: StyleWords
    let palette: String
    let buttonShape: AppTheme.ButtonShape
    let buttonLook: AppTheme.ButtonLook
    let pattern: AppTheme.Pattern
    var hasThickOutlines = false

    static let dark = calm("Dark", palette: "Dunkel")
    /// Reines Schwarz. Auf einem OLED-Bildschirm bleiben diese Stellen ganz aus.
    static let ultraDark = calm("Ultra Dark", palette: "Tiefschwarz")

    private static func calm(_ title: String, palette: String) -> StyleSpec {
        StyleSpec(
            title: title, fontDesign: .default, frame: .soft, heading: .plain, lettering: .soft, sticker: .soft, disc: .frosted, bar: .line,
            tabs: modern.tabs, words: modern.words, palette: palette, buttonShape: .rounded, buttonLook: .flat, pattern: .none
        )
    }

    static let cartoon = StyleSpec(
            title: "Cartoon", fontDesign: .rounded, frame: .comic, heading: .sticker, lettering: .outlined,
            sticker: .pill, disc: .comic, bar: .tube,
            tabs: TabSymbols(home: "house.fill", libraries: "square.grid.2x2.fill", search: "magnifyingglass", settings: "gearshape.fill"),
            words: StyleWords(
                resume: "Weiter geht's!", nextUp: "Gleich dran!", latest: "Frisch: %@", cast: "Wer spielt mit?",
                similar: "Mehr davon!", empty: "Nix da!", error: "Oh nein!", recent: "Zuletzt gesucht",
                ideas: "Wie wär's damit?"
            ),
            palette: "Pluuu", buttonShape: .bubble, buttonLook: .comic, pattern: .dots, hasThickOutlines: true
        )

    static let anime = StyleSpec(
            title: "Anime", fontDesign: .default, isItalic: true, frame: .cut, heading: .ribbon, lettering: .accent,
            sticker: .slanted, disc: .diamond, bar: .energy,
            tabs: TabSymbols(home: "sparkles", libraries: "books.vertical.fill", search: "magnifyingglass", settings: "slider.horizontal.3"),
            words: StyleWords(
                resume: "Nächste Mission", nextUp: "Neue Folgen", latest: "Neu erschienen: %@", cast: "Charaktere",
                similar: "Gleiche Welt", empty: "Hier ist niemand …", error: "Nani?!", recent: "Letzte Suchen",
                ideas: "Vom Schicksal bestimmt"
            ),
            palette: "Sakura", buttonShape: .slanted, buttonLook: .glow, pattern: .petals
        )

    static let manga = StyleSpec(
            title: "Manga", fontDesign: .default, frame: .manga, heading: .caption, lettering: .outlined,
            sticker: .inverted, disc: .burst, bar: .line,
            tabs: TabSymbols(home: "book.fill", libraries: "books.vertical.fill", search: "text.magnifyingglass", settings: "paintbrush.pointed.fill"),
            words: StyleWords(
                resume: "Nächstes Kapitel", nextUp: "Fortsetzung folgt", latest: "Neuer Band: %@", cast: "Figuren",
                similar: "Gleicher Zeichenstil", empty: "Leere Seite", error: "Gah!!", recent: "Rückblende",
                ideas: "Empfohlene Bände"
            ),
            palette: "Tinte", buttonShape: .angular, buttonLook: .comic, pattern: .speedLines, hasThickOutlines: true
        )

    static let modern = StyleSpec(
            title: "Modern", fontDesign: .default, frame: .soft, heading: .plain, lettering: .soft,
            sticker: .soft, disc: .frosted, bar: .line,
            tabs: TabSymbols(home: "house", libraries: "square.stack", search: "magnifyingglass", settings: "gearshape"),
            words: StyleWords(
                resume: "Weiterschauen", nextUp: "Als Nächstes", latest: "Neu in %@", cast: "Besetzung",
                similar: "Ähnliche Titel", empty: "Nichts vorhanden", error: "Etwas ging schief",
                recent: "Zuletzt gesucht", ideas: "Vorschläge"
            ),
            palette: "Graphit", buttonShape: .rounded, buttonLook: .flat, pattern: .none
        )

    static let glass = StyleSpec(
            title: "Glas", fontDesign: .rounded, frame: .glass, heading: .glass, lettering: .soft,
            sticker: .glass, disc: .frosted, bar: .line,
            tabs: TabSymbols(home: "drop.fill", libraries: "square.on.square", search: "magnifyingglass", settings: "circle.lefthalf.filled"),
            words: StyleWords(
                resume: "Weiter", nextUp: "Danach", latest: "Neu in %@", cast: "Mitwirkende", similar: "Verwandtes",
                empty: "Klar und leer", error: "Kurz getrübt", recent: "Zuletzt", ideas: "Für dich"
            ),
            palette: "Eisblau", buttonShape: .bubble, buttonLook: .glass, pattern: .blobs
        )

    static let retro = StyleSpec(
            title: "Retro", fontDesign: .monospaced, frame: .pixel, heading: .terminal, lettering: .accent,
            sticker: .boxed, disc: .square, bar: .segments,
            tabs: TabSymbols(home: "gamecontroller.fill", libraries: "opticaldisc.fill", search: "scope", settings: "wrench.adjustable.fill"),
            words: StyleWords(
                resume: "Weiterspielen", nextUp: "Nächstes Level", latest: "Neu geladen: %@", cast: "Spieler",
                similar: "Bonusrunde", empty: "Game over", error: "Fehler 404", recent: "Letzte Eingaben",
                ideas: "Highscore-Tipps"
            ),
            palette: "Arcade", buttonShape: .angular, buttonLook: .outline, pattern: .grid, hasThickOutlines: true
        )

    static let cyber = StyleSpec(
            title: "Cyber", fontDesign: .monospaced, frame: .circuit, heading: .hazard, lettering: .glow,
            sticker: .boxed, disc: .hexagon, bar: .segments,
            tabs: TabSymbols(home: "cpu.fill", libraries: "server.rack", search: "barcode.viewfinder", settings: "terminal.fill"),
            words: StyleWords(
                resume: "Sitzung fortsetzen", nextUp: "Nächster Upload", latest: "Neue Daten: %@", cast: "Identitäten",
                similar: "Gleiches Netzwerk", empty: "Keine Daten", error: "Systemfehler", recent: "Suchprotokoll",
                ideas: "Vom Netz empfohlen"
            ),
            palette: "Neon City", buttonShape: .cut, buttonLook: .flat, pattern: .circuit
        )

    static let space = StyleSpec(
            title: "Weltraum", fontDesign: .rounded, frame: .orbit, heading: .orbit, lettering: .glow,
            sticker: .pill, disc: .planet, bar: .energy,
            tabs: TabSymbols(home: "moon.stars.fill", libraries: "circle.hexagongrid.fill", search: "scope", settings: "antenna.radiowaves.left.and.right"),
            words: StyleWords(
                resume: "Kurs fortsetzen", nextUp: "Nächster Sprung", latest: "Neu entdeckt: %@", cast: "Crew",
                similar: "Nachbargalaxien", empty: "Nichts als Leere", error: "Houston, ein Problem!", recent: "Logbuch",
                ideas: "Unerforscht"
            ),
            palette: "Weltall", buttonShape: .bubble, buttonLook: .glow, pattern: .stars
        )

    static let cinema = StyleSpec(
            title: "Kino", fontDesign: .serif, frame: .gold, heading: .rule, lettering: .soft,
            sticker: .boxed, disc: .ring, bar: .line,
            tabs: TabSymbols(home: "popcorn.fill", libraries: "film.stack.fill", search: "binoculars.fill", settings: "theatermasks.fill"),
            words: StyleWords(
                resume: "Zweiter Akt", nextUp: "Demnächst im Saal", latest: "Premiere: %@", cast: "In den Hauptrollen",
                similar: "Im selben Programm", empty: "Der Saal ist leer", error: "Filmriss!",
                recent: "Letzte Vorstellungen", ideas: "Unser Programm"
            ),
            palette: "Samt", buttonShape: .angular, buttonLook: .flat, pattern: .glow
        )

    static let spooky = StyleSpec(
            title: "Grusel", fontDesign: .serif, isItalic: true, frame: .drip, heading: .glow, lettering: .glow,
            sticker: .soft, disc: .glow, bar: .tube,
            tabs: TabSymbols(home: "moon.fill", libraries: "door.left.hand.closed", search: "flashlight.on.fill", settings: "eye.fill"),
            words: StyleWords(
                resume: "Weitergruseln", nextUp: "Es kommt näher …", latest: "Frisch ausgegraben: %@",
                cast: "Finstere Gestalten", similar: "Aus derselben Gruft", empty: "Totenstille", error: "Es spukt!",
                recent: "Geister der Vergangenheit", ideas: "Trau dich!"
            ),
            palette: "Gruft", buttonShape: .wobbly, buttonLook: .glow, pattern: .webs
        )

    static let candy = StyleSpec(
            title: "Candy", fontDesign: .rounded, frame: .bubble, heading: .candy, lettering: .accent,
            sticker: .pill, disc: .scalloped, bar: .candy,
            tabs: TabSymbols(home: "birthday.cake.fill", libraries: "gift.fill", search: "magnifyingglass", settings: "wand.and.stars"),
            words: StyleWords(
                resume: "Weiternaschen", nextUp: "Nächste Leckerei", latest: "Frisch gebacken: %@", cast: "Süße Stars",
                similar: "Gleiche Sorte", empty: "Naschdose leer", error: "Ups, verkrümelt!", recent: "Zuletzt genascht",
                ideas: "Probier mal!"
            ),
            palette: "Zuckerwatte", buttonShape: .bubble, buttonLook: .comic, pattern: .sprinkles
        )

    static let sketch = StyleSpec(
            title: "Skizze", fontDesign: .rounded, frame: .sketch, heading: .marker, lettering: .outlined,
            sticker: .marker, disc: .sketch, bar: .tube,
            tabs: TabSymbols(home: "pencil.and.outline", libraries: "book.closed", search: "magnifyingglass", settings: "eraser.fill"),
            words: StyleWords(
                resume: "Weiterkritzeln", nextUp: "Nächste Seite", latest: "Neu im Heft: %@", cast: "Die Figuren",
                similar: "Ähnliche Skizzen", empty: "Leeres Blatt", error: "Verzeichnet!", recent: "Notizen",
                ideas: "Ideenblatt"
            ),
            palette: "Skizzenblock", buttonShape: .wobbly, buttonLook: .outline, pattern: .paper
        )
}
