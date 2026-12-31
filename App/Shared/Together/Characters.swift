import Foundation
import JellyfinKit
import Observation
import TrackerKit

/// Figuren eines Anime samt deutscher Übersetzung. Einmal geladen, bleiben sie eine Woche gemerkt.
@MainActor
@Observable
final class CharacterCenter {
    private struct Usage: Codable {
        var day = ""
        var letters = 0
    }

    /// MyMemory erlaubt 5000 Zeichen am Tag. Ein Rest bleibt für Figuren, die man selbst öffnet.
    private static let automaticPerDay = 3000
    private static let usageKey = "uebersetzt", textKey = "uebersetzungen"

    private var german: [String: String] = Preferences.load(CharacterCenter.textKey, default: [:])
    @ObservationIgnored private let service: CharacterService
    @ObservationIgnored private let translator = Translator()
    @ObservationIgnored private var known: [String: [AnimeCharacter]] = [:]
    @ObservationIgnored private var asking: Set<String> = []

    init(version: String) { service = CharacterService(appVersion: version) }

    @ObservationIgnored private var isAnime: [String: Bool] = [:]

    /// Kennzeichnet den Titel, falls er ein Anime ist: am Titel selbst, an seiner Mediathek oder, ohne brauchbares Genre, über AniList.
    func recognize(_ item: JellyfinItem, client: JellyfinClient) async -> JellyfinItem {
        guard !item.isAnime, item.kind == .movie || item.kind == .series else { return item }
        if let known = isAnime[item.id] { return known ? item.asAnime() : item }
        var found = await client.recognized(item).isAnime
        if !found, item.couldBeAnime {
            guard let figures = try? await load(item, isCertain: false) else { return item }
            found = !figures.isEmpty
        }
        isAnime[item.id] = found
        return found ? item.asAnime() : item
    }

    func load(_ item: JellyfinItem, isCertain: Bool = true) async throws -> [AnimeCharacter] {
        if let found = known[item.id] { return found }
        let key = "figuren2-\(item.id)"
        if DiskCache.age(key) < 604_800, let saved: [AnimeCharacter] = await DiskCache.load(key), !saved.isEmpty {
            known[item.id] = saved
            return saved
        }
        var ids: [String: String] = [:]
        for (name, id) in item.providerIds ?? [:] { if let id, !id.isEmpty { ids[name.lowercased()] = id } }
        let found = try await service.load(
            title: discoverSeriesTitle(item.title), otherTitle: item.originalTitle, year: item.productionYear, isMovie: item.kind == .movie, ids: ids, isCertain: isCertain
        )
        if !found.isEmpty { DiskCache.save(found, key) }
        // Ein leeres Ergebnis der vorsichtigen Suche gilt nicht für die genaue.
        if !found.isEmpty || isCertain { known[item.id] = found }
        return found
    }

    #if DEBUG
    /// Beispielfiguren für Screenshots.
    func remember(_ characters: [AnimeCharacter], for item: JellyfinItem) {
        known[item.id] = characters
        for text in characters.flatMap({ [$0.powers, $0.about] }).compactMap({ $0 }) { german[Self.key(text)] = text }
    }
    #endif

    /// Deutsch, wenn die Übersetzung schon da ist, sonst der englische Text.
    func text(_ english: String) -> String { german[Self.key(english)] ?? english }

    /// - Parameter isAutomatic: Von der App selbst angestoßen. Dafür gibt es am Tag nur einen Teil des Kontingents.
    func translate(_ english: String?, isAutomatic: Bool) async {
        guard let english, german[Self.key(english)] == nil, asking.insert(english).inserted else { return }
        defer { asking.remove(english) }
        let today = Date.now.formatted(.iso8601.year().month().day())
        var usage = Preferences.load(Self.usageKey, default: Usage())
        if usage.day != today { usage = Usage(day: today) }
        guard !isAutomatic || usage.letters + english.count <= Self.automaticPerDay else { return }
        usage.letters += english.count
        Preferences.save(usage, Self.usageKey)
        guard let text = await translator.german(english) else { return }
        german[Self.key(english)] = text
        Preferences.save(german, Self.textKey)
    }

    /// Kurze Prüfsumme, die nach jedem Start gleich ist (FNV-1a). Der ganze Text als Schlüssel wäre unnötig lang.
    private static func key(_ text: String) -> String {
        String(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16)
    }
}
