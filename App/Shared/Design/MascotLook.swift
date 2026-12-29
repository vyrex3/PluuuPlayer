import SwiftUI

/// Etwas, das man an der Figur auswählen kann.
protocol MascotPart: CaseIterable, Codable, Hashable {
    var title: String { get }
    static var choices: [Self] { get }
}

extension MascotPart {
    static var choices: [Self] { Array(allCases) }
}

extension AppStyle: MascotPart {
    static var choices: [AppStyle] { allCases.filter { !$0.isQuiet } }
}

/// Die Figur der App, wie sie der Benutzer gestaltet hat. nil heißt überall: passend zum Kostüm.
struct MascotLook: Codable, Equatable {
    enum Headwear: String, MascotPart {
        case none, headband, headphones, crown, partyHat, wizardHat, santaHat, cap, flower, helmet

        var title: String {
            switch self {
            case .none: "Nichts"
            case .headband: "Stirnband"
            case .headphones: "Kopfhörer"
            case .crown: "Krone"
            case .partyHat: "Partyhut"
            case .wizardHat: "Zauberhut"
            case .santaHat: "Wintermütze"
            case .cap: "Kappe"
            case .flower: "Blume"
            case .helmet: "Raumhelm"
            }
        }
    }

    enum Eyewear: String, MascotPart {
        case none, cinema, visor, pixel, hearts, round

        var title: String {
            switch self {
            case .none: "Keine"
            case .cinema: "3D-Brille"
            case .visor: "Visier"
            case .pixel: "Pixelbrille"
            case .hearts: "Herzbrille"
            case .round: "Runde Brille"
            }
        }
    }

    enum Extra: String, MascotPart {
        case none, bowTie, lollipop, pencil, wings, scarf, popcorn

        var title: String {
            switch self {
            case .none: "Nichts"
            case .bowTie: "Fliege"
            case .lollipop: "Lutscher"
            case .pencil: "Bleistift"
            case .wings: "Flügel"
            case .scarf: "Schal"
            case .popcorn: "Popcorn"
            }
        }
    }

    enum Eyes: String, MascotPart {
        case normal, stars, hearts, happy, sleepy, cat

        var title: String {
            switch self {
            case .normal: "Normal"
            case .stars: "Sterne"
            case .hearts: "Herzen"
            case .happy: "Fröhlich"
            case .sleepy: "Müde"
            case .cat: "Katze"
            }
        }
    }

    enum Skin: String, MascotPart {
        case plain, sprinkles, shine, ink, sketch, dots, stripes

        var title: String {
            switch self {
            case .plain: "Einfarbig"
            case .sprinkles: "Streusel"
            case .shine: "Glas"
            case .ink: "Tusche"
            case .sketch: "Skizze"
            case .dots: "Punkte"
            case .stripes: "Streifen"
            }
        }
    }

    enum Temper: String, MascotPart, Identifiable {
        case cheerful, calm, dancing, floating, still

        var id: Self { self }

        var title: String {
            switch self {
            case .cheerful: "Fröhlich"
            case .calm: "Ruhig"
            case .dancing: "Tanzt"
            case .floating: "Schwebt"
            case .still: "Steht still"
            }
        }
    }

    static let defaultName = "Pluuu"

    var name = MascotLook.defaultName
    /// nil: passend zum Stil der App.
    var costume: AppStyle?
    var head: Headwear?
    var glasses: Eyewear?
    var extra: Extra?
    var eyes: Eyes?
    var skin: Skin?
    var usesOwnColors = false
    var body = RGB(0x7B3FF2)
    var leaf = RGB(0x4CD964)
    var beak = RGB(0xFFD23F)
    var temper = Temper.cheerful
    var speed = AppTheme.Level.medium
    var talks = true

    var shownName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultName : name }

    /// Würfelt Kleidung und Farben. Name und Verhalten bleiben.
    func shuffled() -> MascotLook {
        func bright(_ hue: Double) -> RGB {
            RGB(Color(hue: hue.truncatingRemainder(dividingBy: 1), saturation: .random(in: 0.45 ... 0.9), brightness: .random(in: 0.8 ... 1)))
        }
        let hue = Double.random(in: 0 ..< 1)
        var look = self
        look.costume = .cartoon
        look.head = Headwear.allCases.randomElement()
        look.glasses = Bool.random() ? Eyewear.none : Eyewear.allCases.randomElement()
        look.extra = Extra.allCases.randomElement()
        look.eyes = Bool.random() ? .normal : Eyes.allCases.randomElement()
        look.skin = Int.random(in: 0 ..< 3) == 0 ? Skin.allCases.randomElement() : .plain
        look.usesOwnColors = true
        look.body = bright(hue)
        look.leaf = bright(hue + 0.33)
        look.beak = bright(hue + 0.53)
        return look
    }

    /// Farben und Kleidung, fertig zum Zeichnen.
    func dress(_ style: AppStyle) -> Outfit {
        var outfit = Outfit.costume(costume ?? style)
        outfit.head = head ?? outfit.head
        outfit.glasses = glasses ?? outfit.glasses
        outfit.extra = extra ?? outfit.extra
        outfit.eyes = eyes ?? outfit.eyes
        outfit.skin = skin ?? outfit.skin
        if usesOwnColors {
            outfit.body = body
            outfit.dark = body.mixed(with: RGB(0x12062A), 0.32)
            outfit.light = body.mixed(with: RGB(0xFFFFFF), 0.38)
            outfit.leaf = leaf
            outfit.beak = beak
        }
        return outfit
    }
}

extension RGB {
    func mixed(with other: RGB, _ part: Double) -> RGB {
        var result = self
        result.red += (other.red - red) * part
        result.green += (other.green - green) * part
        result.blue += (other.blue - blue) * part
        return result
    }
}

struct Outfit: Equatable {
    var body, dark, light: RGB
    var leaf = RGB(0x4CD964)
    var cheek = RGB(0xFF5FA2)
    var beak = RGB(0xFFD23F)
    var eyeWhite = RGB(0xFFFFFF)
    var head = MascotLook.Headwear.none
    var glasses = MascotLook.Eyewear.none
    var extra = MascotLook.Extra.none
    var eyes = MascotLook.Eyes.normal
    var skin = MascotLook.Skin.plain

    /// Hohe Hüte brauchen Platz über dem Blatt. Dann rückt die Figur etwas nach unten und wird kleiner.
    var headroom: CGFloat {
        switch head {
        case .partyHat, .wizardHat, .santaHat: 170
        case .crown: 60
        default: 0
        }
    }

    private init(_ body: UInt32, _ dark: UInt32, _ light: UInt32) {
        self.body = RGB(body)
        self.dark = RGB(dark)
        self.light = RGB(light)
    }

    /// Nachgezeichnet nach den Bildern in Art.xcassets.
    static func costume(_ style: AppStyle) -> Outfit {
        var plain = Outfit(0x7B3FF2, 0x5A22C8, 0xA67BFF)
        switch style.costume {
        case .cartoon, .dark, .ultraDark:
            return plain
        case .anime:
            plain.head = .headband
            plain.eyes = .stars
            return plain
        case .modern:
            plain.head = .headphones
            return plain
        case .manga:
            var outfit = Outfit(0x555555, 0x000000, 0x999999)
            (outfit.leaf, outfit.cheek, outfit.beak) = (RGB(0xD4D4D4), RGB(0x6D6D6D), RGB(0xF3F3F3))
            (outfit.eyes, outfit.skin) = (.stars, .ink)
            return outfit
        case .glass:
            var outfit = Outfit(0x74B4F5, 0x59A5F0, 0xFFFFFF)
            (outfit.cheek, outfit.beak, outfit.skin) = (RGB(0xFFB3DD), RGB(0xFFFFFF), .shine)
            return outfit
        case .retro:
            var outfit = Outfit(0xC22BD6, 0x7A159C, 0xFF7BF0)
            outfit.glasses = .pixel
            return outfit
        case .cyber:
            var outfit = Outfit(0x23263A, 0x12141F, 0x4A5072)
            (outfit.leaf, outfit.cheek, outfit.beak, outfit.glasses) = (RGB(0x00E5C0), RGB(0xFF2E63), RGB(0xFCEE0A), .visor)
            return outfit
        case .space:
            var outfit = Outfit(0x4A7BF3, 0x3257C0, 0x8FB4FF)
            outfit.head = .helmet
            return outfit
        case .cinema:
            var outfit = Outfit(0x8E2440, 0x5F1228, 0xC0566F)
            (outfit.glasses, outfit.extra) = (.cinema, .bowTie)
            return outfit
        case .spooky:
            var outfit = Outfit(0x5FAE3A, 0x35761F, 0xA5E06D)
            (outfit.leaf, outfit.cheek, outfit.beak) = (RGB(0x6B3FA0), RGB(0x3F8A2A), RGB(0xFF7A1A))
            (outfit.eyeWhite, outfit.extra) = (RGB(0xFFF3A8), .wings)
            return outfit
        case .candy:
            var outfit = Outfit(0xFF86C2, 0xE4559D, 0xFFC4E2)
            (outfit.leaf, outfit.cheek, outfit.beak) = (RGB(0x7CF5D6), RGB(0xFF4F8F), RGB(0xFFF27A))
            (outfit.extra, outfit.skin) = (.lollipop, .sprinkles)
            return outfit
        case .sketch:
            var outfit = Outfit(0xFFFDF5, 0xEFE9D6, 0xFFFDF5)
            (outfit.leaf, outfit.cheek, outfit.beak) = (RGB(0xDFF3D6), RGB(0xFFC7D6), RGB(0xFFE9A0))
            (outfit.extra, outfit.skin) = (.pencil, .sketch)
            return outfit
        }
    }
}

extension EnvironmentValues {
    @Entry var mascot = MascotLook()
}
