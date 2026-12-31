import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Eine Figur aus einem Anime.
public struct AnimeCharacter: Codable, Hashable, Identifiable, Sendable {
    public struct Fact: Codable, Hashable, Sendable {
        public let label: String
        public let value: String

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public struct Voice: Codable, Hashable, Sendable {
        public var name: String
        public var language: String
        public var image: URL?

        public init(name: String, language: String, image: URL? = nil) { (self.name, self.language, self.image) = (name, language, image) }
    }

    public struct StoryPart: Codable, Hashable, Sendable {
        public var text: String
        public var isSpoiler: Bool

        public init(_ text: String, isSpoiler: Bool = false) { (self.text, self.isSpoiler) = (text, isSpoiler) }
    }

    /// Wie viele Mitglieder von AniList die Figur zu ihren Lieblingen zählen.
    public var favourites: Int?
    /// Je Sprache eine Stimme, Japanisch und Deutsch zuerst.
    public var voices: [Voice] = []
    /// Der ganze Text auf Englisch, Absatz für Absatz. Verratene Wendungen sind gekennzeichnet.
    public var story: [StoryPart] = []
    public let id: Int
    public let name: String
    public let nativeName: String?
    public let image: URL?
    public let isMain: Bool
    public let voice: String?
    public let facts: [Fact]
    /// Was die Figur kann, auf Englisch. nil, wenn der Text nichts dazu sagt.
    public let powers: String?
    /// Wer die Figur ist, auf Englisch und ohne verratene Wendungen.
    public let about: String?

    public init(id: Int, name: String, nativeName: String?, image: URL?, isMain: Bool, voice: String?, facts: [Fact], powers: String?, about: String?) {
        self.id = id
        self.name = name
        self.nativeName = nativeName
        self.image = image
        self.isMain = isMain
        self.voice = voice
        self.facts = facts
        self.powers = powers
        self.about = about
    }
}

/// Liest aus dem Text einer Figur, was sie kann. AniList schreibt vorn Angaben wie „__Cursed Technique:__ Limitless" und danach Sätze.
enum CharacterText {
    struct Reading: Equatable {
        var facts: [AnimeCharacter.Fact] = []
        var powers: String?
        var about: String?
    }

    /// Längster Text auf einer Karte. Mehr liest dort niemand.
    static let longest = 320

    private static let field = "^\\s*(?:__|\\*\\*)\\s*([^:_*]{2,40}?)\\s*:?\\s*(?:__|\\*\\*)\\s*:?\\s*(.+?)\\s*$"
    /// Angaben, die eine Kraft nennen.
    private static let powerField = "technique|abilit|power|quirk|devil fruit|magic|nen\\b|haki|stand\\b|breathing|element|weapon|jutsu|kekkei|zanpakut|bankai|shikai|skill|spell|alchem|titan|"
        + "noble phantasm|class\\b|sacred gear|geass|curse|semblance|vision|affinity|talent|specialt|fighting style|ki\\b"
    private static let powerWord = "\\b(abilit(y|ies)|powers?|powerful|quirk|devil fruit|techniques?|magic(al)?|spells?|nen|haki|jutsu|sharingan|chakra|cursed energy|cursed techniques?|domain expansion|"
        + "breathing|zanpakut\\w*|bankai|alchem\\w+|titan|superhuman|strength|strongest|swords?(man|manship|woman)?|speed|reflexes|telepath\\w*|telekine\\w*|teleport\\w*|regenerat\\w*|immortal\\w*|"
        + "transform\\w*|summon\\w*|manipulat\\w+|control(s|led)? (over|the)|skilled|skills?|martial arts?|fighter|fighting|combat|sniper|marksman\\w*|genius|intellect|prodigy|weapons?|blades?|aura|"
        + "energy|elemental|flames?|lightning|psychic|geass|mages?|mana|wizards?|witch(es)?|sorcer\\w*|warriors?|knights?|archers?|assassins?|ninjas?|fights?|wield(s|ing)?)\\b"

    private static let labels = [
        "species": "Art", "race": "Art", "occupation": "Beruf", "occupations": "Beruf", "affiliation": "Zugehörigkeit", "affiliations": "Zugehörigkeit", "grade": "Grad", "rank": "Rang",
        "cursed technique": "Fluchtechnik", "cursed techniques": "Fluchtechnik", "quirk": "Macke", "devil fruit": "Teufelsfrucht", "ability": "Fähigkeit", "abilities": "Fähigkeiten",
        "power": "Kraft", "powers": "Kräfte", "weapon": "Waffe", "weapons": "Waffen", "magic": "Magie", "element": "Element", "bounty": "Kopfgeld", "class": "Klasse", "position": "Position",
        "height": "Größe", "breathing style": "Atemtechnik", "nen type": "Nen-Art", "skill": "Können", "skills": "Können", "team": "Team", "clan": "Clan", "status": "Status", "stand": "Stand",
        "haki": "Haki", "titan": "Titan",
    ]

    static func read(_ description: String?) -> Reading {
        guard let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return Reading() }
        var text = replaced(TrackerClient.plainText(description), "(?s)~!.*?(!~|$)", "")
        text = replaced(text, "\\[([^\\]]*)\\]\\([^)]*\\)", "$1")
        var facts: [AnimeCharacter.Fact] = [], powers: [AnimeCharacter.Fact] = [], sentences: [String] = []
        for line in text.components(separatedBy: "\n") {
            guard let parts = groups(line, field) else {
                sentences += self.sentences(clean(line))
                continue
            }
            let label = parts[0].trimmingCharacters(in: .whitespaces), value = clean(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "&, "))
            guard !value.isEmpty, value.count <= 160 else { continue }
            let fact = AnimeCharacter.Fact(label: labels[label.lowercased()] ?? label, value: value)
            if matches(label, powerField) { powers.append(fact) } else { facts.append(fact) }
        }
        let able = sentences.filter { matches($0, powerWord) }, about = sentences.filter { !matches($0, powerWord) }
        // Ohne einen Satz über Kräfte steht dort nichts. Erfinden darf die App nichts.
        let said = joined(powers.map { "\($0.label): \($0.value)" + (".!?".contains($0.value.last ?? " ") ? "" : ".") } + able)
        return Reading(facts: Array(facts.prefix(4)), powers: said, about: joined(about.isEmpty ? able : about))
    }

    /// Der ganze Text ohne die kurzen Angaben. Was etwas verrät, steht in eigenen Teilen.
    static func story(_ description: String?) -> [AnimeCharacter.StoryPart] {
        guard let description, let hidden = try? NSRegularExpression(pattern: "(?s)~!(.*?)(?:!~|$)") else { return [] }
        let text = replaced(TrackerClient.plainText(description), "\\[([^\\]]*)\\]\\([^)]*\\)", "$1")
        var parts: [AnimeCharacter.StoryPart] = [], label = "", start = text.startIndex
        func isText(_ line: String) -> Bool { line.contains { $0.isLetter || $0.isNumber } }
        func tell(_ shown: Substring) {
            label = ""
            for line in String(shown).components(separatedBy: "\n") {
                let plain = clean(line)
                let name = groups(line, field)?[0].trimmingCharacters(in: .whitespaces) ?? (plain.hasSuffix(":") ? plain.trimmingCharacters(in: CharacterSet(charactersIn: ": ")) : nil)
                label = name.map { "\(labels[$0.lowercased()] ?? $0): " } ?? ""
                if name == nil, isText(plain) { parts.append(.init(plain)) }
            }
        }
        for match in hidden.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text) else { continue }
            tell(text[start ..< whole.lowerBound])
            let secret = String(text[inner]).components(separatedBy: "\n").map { clean($0) }.filter { isText($0) }.joined(separator: "\n")
            // „Combat Style: Water & ~!Sun!~": Der Name der Angabe gehört auch vor den verdeckten Teil.
            if !secret.isEmpty { parts.append(.init(label + secret, isSpoiler: true)) }
            start = whole.upperBound
        }
        tell(text[start...])
        return parts
    }

    private static let languages = [
        "Japanese": "Japanisch", "German": "Deutsch", "English": "Englisch", "Spanish": "Spanisch", "French": "Französisch", "Italian": "Italienisch", "Portuguese": "Portugiesisch",
        "Korean": "Koreanisch", "Chinese": "Chinesisch", "Hungarian": "Ungarisch", "Hebrew": "Hebräisch",
    ]

    /// Je Sprache die erste Stimme. Japanisch, Deutsch und Englisch stehen vorn.
    static func voices(_ all: [AnimeCharacter.Voice]) -> [AnimeCharacter.Voice] {
        var found: [AnimeCharacter.Voice] = []
        for var voice in all {
            voice.language = languages[voice.language] ?? voice.language
            if !found.contains(where: { $0.language == voice.language }) { found.append(voice) }
        }
        let first = ["Japanisch", "Deutsch", "Englisch"]
        return first.compactMap { language in found.first { $0.language == language } } + found.filter { !first.contains($0.language) }
    }

    private static func clean(_ text: String) -> String {
        replaced(replaced(text, "__|\\*\\*|~~~|(?<!\\w)[_*](?=\\w)|(?<=\\w)[_*](?!\\w)", ""), "\\s+", " ").trimmingCharacters(in: .whitespaces)
    }

    private static func sentences(_ line: String) -> [String] {
        let start = "(?=[\"“‘(]?[A-Z0-9])"
        let marked = replaced(line, "(?<=[.!?…])\\s+\(start)|(?<=[.!?…][\"”’)])\\s+\(start)", "\u{1}")
        var found: [String] = [], waiting = ""
        for part in marked.components(separatedBy: "\u{1}") {
            waiting = waiting.isEmpty ? part : "\(waiting) \(part)"
            if matches(waiting, "\\b(Mr|Mrs|Ms|Dr|St|Jr|Sr|No|vs)\\.$") { continue }
            if !waiting.isEmpty { found.append(waiting) }
            waiting = ""
        }
        return waiting.isEmpty ? found : found + [waiting]
    }

    /// So viele ganze Sätze, wie auf die Karte passen.
    private static func joined(_ sentences: [String]) -> String? {
        var text = ""
        for sentence in sentences {
            if !text.isEmpty, text.count + sentence.count + 1 > longest { break }
            text += (text.isEmpty ? "" : " ") + sentence
        }
        if text.isEmpty { return nil }
        return text.count <= longest ? text : text.prefix(longest - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func replaced(_ text: String, _ pattern: String, _ replacement: String) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func groups(_ text: String, _ pattern: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1 ..< match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}

/// Holt die Figuren eines Anime bei AniList. Das geht ohne Anmeldung.
public struct CharacterService: Sendable {
    private let client: TrackerClient

    public init(appVersion: String, session: URLSession = .shared) {
        client = TrackerClient(service: .aniList, clientID: "", appVersion: appVersion, session: session)
    }

    private static let fields = "characters(sort:[ROLE,RELEVANCE,ID],perPage:25,page:$p){ pageInfo { hasNextPage } edges { role node { id name { full native } image { large medium } favourites "
        + "description(asHtml:false) } voiceActors(sort:[RELEVANCE,ID]) { name { full } languageV2 image { large } } } }"

    /// - Parameter ids: Kennungen des Servers, Schlüssel klein geschrieben. „anilist" und „mal" führen sicher zum richtigen Anime.
    /// - Parameter isCertain: Es ist bestimmt ein Anime. Sonst müssen auch Jahr und Art stimmen, denn auch andere Filme heißen so.
    /// - Returns: Leer, wenn der Anime nicht sicher zu finden ist.
    public func load(title: String, otherTitle: String?, year: Int?, isMovie: Bool, ids: [String: String], isCertain: Bool = true) async throws -> [AnimeCharacter] {
        var id = ids["anilist"].flatMap(Int.init)
        let mal = (ids["mal"] ?? ids["myanimelist"]).flatMap(Int.init)
        if id == nil, mal == nil {
            var first: [JSONNode]?
            for name in [title, otherTitle].compactMap({ $0 }) where !name.isEmpty && id == nil {
                let media = try await find(name)
                first = first ?? media
                id = Self.best(name, year: year, isMovie: isMovie, in: media, isCertain: isCertain)
            }
            // Deutsche Titel kennt AniList nicht immer genau. Steht fest, dass es ein Anime ist, reicht der beste Treffer aus demselben Jahr.
            if id == nil, isCertain, let first { id = Self.closest(year: year, isMovie: isMovie, in: first) }
        }
        guard let number = id ?? mal else { return [] }
        var found: [AnimeCharacter] = []
        for page in 1 ... 2 {
            let query = "query($m:Int,$p:Int){ Media(\(id != nil ? "id" : "idMal"):$m,type:ANIME){ \(Self.fields) } }"
            guard let data = try await client.graphQLData(query, ["m": .int(number), "p": .int(page)]) else { break }
            let characters = try JSONNode(data: data)["data"]["Media"]["characters"]
            for character in Self.characters(characters) where !found.contains(where: { $0.id == character.id }) { found.append(character) }
            if characters["pageInfo"]["hasNextPage"].isTrue == false { break }
        }
        return found
    }

    private func find(_ title: String) async throws -> [JSONNode] {
        let query = "query($t:String){ Page(perPage:10){ media(search:$t,type:ANIME){ id format seasonYear startDate { year } title { romaji english native } synonyms } } }"
        guard let data = try await client.graphQLData(query, ["t": .string(title)]) else { return [] }
        return try JSONNode(data: data)["data"]["Page"]["media"].list
    }

    private static func year(_ entry: JSONNode) -> Int? { entry["seasonYear"].int ?? entry["startDate"]["year"].int }

    static func closest(year: Int?, isMovie: Bool, in media: [JSONNode]) -> Int? {
        guard let year else { return nil }
        let formats = isMovie ? ["MOVIE"] : ["TV", "TV_SHORT", "ONA"]
        return media.first { Self.year($0) == year && formats.contains($0["format"].text ?? "") }?["id"].int
    }

    /// Der Anime mit genau diesem Namen. Bei mehreren zählt das Jahr, sonst der älteste, denn der stellt die Figuren vor.
    static func best(_ title: String, year: Int?, isMovie: Bool, in media: [JSONNode], isCertain: Bool = true) -> Int? {
        let wanted = AnimeMatcher.normalized(title)
        func rank(_ entry: JSONNode) -> (Int, Int, Int) {
            let own = Self.year(entry)
            let distance = year.flatMap { year in own.map { abs(year - $0) } } ?? 50
            return ((entry["format"].text == "MOVIE") == isMovie ? 0 : 1, distance, own ?? 9999)
        }
        return media.filter { entry in
            let names = ["romaji", "english", "native"].compactMap { entry["title"][$0].text } + entry["synonyms"].list.compactMap(\.text)
            guard names.contains(where: { AnimeMatcher.normalized($0) == wanted }) else { return false }
            guard !isCertain else { return true }
            guard let year, let own = Self.year(entry) else { return false }
            return (entry["format"].text == "MOVIE") == isMovie && abs(own - year) <= 1
        }.min { rank($0) < rank($1) }?["id"].int
    }

    static func characters(_ characters: JSONNode) -> [AnimeCharacter] {
        characters["edges"].list.compactMap { edge in
            let node = edge["node"]
            guard let id = node["id"].int, let name = node["name"]["full"].text else { return nil }
            let text = CharacterText.read(node["description"].text)
            // „default.jpg" ist bei AniList ein graues Fragezeichen.
            func picture(_ entry: JSONNode) -> URL? { entry.text.flatMap { $0.hasSuffix("default.jpg") ? nil : URL(string: $0) } }
            let voices = CharacterText.voices(edge["voiceActors"].list.compactMap { voice in
                voice["name"]["full"].text.map { .init(name: $0.trimmingCharacters(in: .whitespaces), language: voice["languageV2"].text ?? "Japanese", image: picture(voice["image"]["large"])) }
            })
            var character = AnimeCharacter(
                id: id, name: name.trimmingCharacters(in: .whitespaces), nativeName: node["name"]["native"].text, image: picture(node["image"]["large"]) ?? picture(node["image"]["medium"]), isMain: edge["role"].text == "MAIN",
                voice: voices.first { $0.language == "Japanisch" }?.name, facts: text.facts, powers: text.powers, about: text.about
            )
            (character.favourites, character.voices, character.story) = (node["favourites"].int, voices, CharacterText.story(node["description"].text))
            return character
        }
    }
}

/// Übersetzt den kurzen Text einer Figur ins Deutsche, über den freien Dienst MyMemory. Er bekommt nur diesen öffentlichen Text zu sehen.
/// Ohne Anmeldung sind am Tag 5000 Zeichen frei, deshalb nur auf Wunsch und nie zweimal.
public struct Translator: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    /// - Returns: nil, wenn der Dienst gerade nicht kann. Dann bleibt es beim Englischen.
    public func german(_ text: String) async -> String? {
        var parts: [String] = []
        // Der Dienst nimmt höchstens 500 Bytes auf einmal.
        for part in Self.parts(text, most: 450) {
            guard let german = await ask(part) else { return nil }
            parts.append(german)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func ask(_ text: String) async -> String? {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let term = text.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://api.mymemory.translated.net/get?q=\(term)&langpair=en%7Cde") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.read(data)
    }

    static func parts(_ text: String, most: Int) -> [String] {
        var parts: [String] = [], part = ""
        for word in text.split(separator: " ") {
            if !part.isEmpty, part.utf8.count + word.utf8.count + 1 > most {
                parts.append(part)
                part = ""
            }
            part += (part.isEmpty ? "" : " ") + word
        }
        return part.isEmpty ? parts : parts + [part]
    }

    static func read(_ data: Data) -> String? {
        // Ist das Tageskontingent verbraucht, steht die Warnung dort, wo sonst die Übersetzung steht.
        guard let answer = try? JSONNode(data: data), !answer["quotaFinished"].isTrue,
              let german = answer["responseData"]["translatedText"].text, !german.uppercased().hasPrefix("MYMEMORY WARNING") else { return nil }
        return TrackerClient.plainText(german)
    }
}
