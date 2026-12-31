import Foundation
import XCTest
@testable import TrackerKit

/// Figuren im Anime. Dieselben Prüfungen gibt es in C# und Kotlin.
final class CharacterTests: XCTestCase {
    private func json(_ text: String) throws -> JSONNode { try JSONNode(data: Data(text.utf8)) }

    func testReadsPowersFromFields() {
        let text = CharacterText.read("""
        __Occupation:__ Jujutsu Sorcerer, Teacher
        __Grade:__ Special Grade
        __Cursed Technique:__ Six Eyes, Limitless

        Mika Sato is one of the main characters. He is widely recognized as the strongest in the world. He likes cake.
        ~!He dies at the end.!~
        """)
        XCTAssertEqual(text.facts, [.init(label: "Beruf", value: "Jujutsu Sorcerer, Teacher"), .init(label: "Grad", value: "Special Grade")])
        XCTAssertEqual(text.powers, "Fluchtechnik: Six Eyes, Limitless. He is widely recognized as the strongest in the world.")
        XCTAssertEqual(text.about, "Mika Sato is one of the main characters. He likes cake.")
    }

    func testHidesSpoilersAndMarkup() {
        let text = CharacterText.read("**Species:** Human\nShe is the sister of [Mai](https://anilist.co/character/1). She can control the _wind_. ~!Her powers were stolen by Dr. Kuro.")
        XCTAssertEqual(text.facts, [.init(label: "Art", value: "Human")])
        XCTAssertEqual(text.powers, "She can control the wind.")
        XCTAssertEqual(text.about, "She is the sister of Mai.")
    }

    func testNeverInventsPowers() {
        let text = CharacterText.read("A cheerful student. She works in a bakery with Mr. Tanaka.")
        XCTAssertNil(text.powers)
        XCTAssertEqual(CharacterText.read("Fern is the young mage apprentice of Frieren. She is an orphan.").powers, "Fern is the young mage apprentice of Frieren.")
        XCTAssertEqual(text.about, "A cheerful student. She works in a bakery with Mr. Tanaka.")
        for empty in [nil, "", "  "] { XCTAssertEqual(CharacterText.read(empty), CharacterText.Reading()) }
    }

    func testTheStoryKeepsSpoilersApart() {
        let text = "__Combat Style:__ Water Breathing & ~!Sun Breathing!~\n\nTanjirou is kind. He wants to cure [Nezuko](https://anilist.co/character/127518).\n__Race:__ ~!Demon!~\nHe never gives up.\n\n~!Eventually he __wins__.\nEveryone cheers.!~"
        XCTAssertEqual(CharacterText.story(text), [
            .init("Combat Style: Sun Breathing", isSpoiler: true), .init("Tanjirou is kind. He wants to cure Nezuko."), .init("Art: Demon", isSpoiler: true),
            .init("He never gives up."), .init("Eventually he wins.\nEveryone cheers.", isSpoiler: true),
        ])
        XCTAssertEqual(CharacterText.read(text).facts.map(\.value), ["Water Breathing"])
        XCTAssertEqual(CharacterText.story("~!Ohne Ende"), [.init("Ohne Ende", isSpoiler: true)])
        XCTAssertEqual(CharacterText.story(nil), [])
    }

    func testOneVoiceForEachLanguage() throws {
        let found = CharacterService.characters(try json("""
        {"edges":[{"role":"MAIN","node":{"id":5,"name":{"full":"Mika"},"favourites":16614},"voiceActors":[{"name":{"full":"E"},"languageV2":"English"},{"name":{"full":"I"},"languageV2":"Italian"},
         {"name":{"full":"J"},"languageV2":"Japanese","image":{"large":"https://s4.anilist.co/j.png"}},{"name":{"full":"J2"},"languageV2":"Japanese"},{"name":{"full":"D"},"languageV2":"German","image":{"large":"https://s4.anilist.co/default.jpg"}}]}]}
        """))
        XCTAssertEqual(found.first?.voices.map(\.name), ["J", "D", "E", "I"])
        XCTAssertEqual(found.first?.voices.map(\.language), ["Japanisch", "Deutsch", "Englisch", "Italienisch"])
        XCTAssertEqual(found.first?.voices.map { $0.image?.absoluteString }, ["https://s4.anilist.co/j.png", nil, nil, nil])
        XCTAssertEqual(found.first?.favourites, 16614)
        XCTAssertEqual(found.first?.voice, "J")
    }

    func testKeepsWholeSentences() throws {
        let powers = try XCTUnwrap(CharacterText.read((1 ... 20).map { "Sword technique number \($0) is strong." }.joined(separator: " ")).powers)
        XCTAssertTrue((200 ... CharacterText.longest).contains(powers.count))
        XCTAssertTrue(powers.hasSuffix("is strong."))
        XCTAssertEqual(CharacterText.read("Magic " + String(repeating: "a", count: 900)).powers?.count, CharacterText.longest)
    }

    func testReadsCharacters() throws {
        let found = CharacterService.characters(try json("""
        {"edges":[{"role":"MAIN","node":{"id":5,"name":{"full":"Mika Sato","native":"佐藤"},"image":{"large":"https://s4.anilist.co/a.png"},"description":null},"voiceActors":[{"name":{"full":"A B"}}]},
         {"role":"SUPPORTING","node":{"id":6,"name":{"full":"Ren","native":null},"image":{"large":"https://s4.anilist.co/default.jpg"},"description":"Ren wields a sword."},"voiceActors":[]},
         {"role":"MAIN","node":{"id":7,"name":{"full":null}}}]}
        """))
        XCTAssertEqual(found.map(\.name), ["Mika Sato", "Ren"])
        XCTAssertEqual(found.map(\.nativeName), ["佐藤", nil])
        XCTAssertEqual(found.map(\.isMain), [true, false])
        XCTAssertEqual(found.map(\.voice), ["A B", nil])
        XCTAssertEqual(found.map { $0.image?.absoluteString }, ["https://s4.anilist.co/a.png", nil])
        XCTAssertEqual(found.last?.powers, "Ren wields a sword.")
    }

    func testFindsTheRightAnime() throws {
        let media = try json("""
        [{"id":3,"format":"MOVIE","seasonYear":2021,"title":{"romaji":"Fuchsfeuer","english":null,"native":null},"synonyms":[]},
         {"id":1,"format":"TV","seasonYear":2020,"title":{"romaji":"Kitsunebi","english":"Fuchsfeuer","native":null},"synonyms":[]},
         {"id":2,"format":"TV","seasonYear":null,"startDate":{"year":1999},"title":{"romaji":"Alt","english":null,"native":null},"synonyms":["Fuchs-Feuer"]},
         {"id":4,"format":"TV","seasonYear":2020,"title":{"romaji":"Fuchsfeuer 2","english":null,"native":null},"synonyms":null}]
        """).list
        XCTAssertEqual(CharacterService.best("Fuchsfeuer", year: 2020, isMovie: false, in: media), 1)
        XCTAssertEqual(CharacterService.best("Fuchsfeuer", year: nil, isMovie: false, in: media), 2)
        XCTAssertEqual(CharacterService.best("Fuchsfeuer", year: 2021, isMovie: true, in: media), 3)
        XCTAssertNil(CharacterService.best("Etwas anderes", year: nil, isMovie: false, in: media))
    }

    func testWithoutAGenreNameYearAndKindMustFit() throws {
        let media = try json("""
        [{"id":1,"format":"TV","seasonYear":2018,"title":{"romaji":"Tensei Shitara","english":"Reincarnated","native":null},"synonyms":[]},
         {"id":2,"format":"MOVIE","seasonYear":2018,"title":{"romaji":"Kino","english":null,"native":null},"synonyms":[]},
         {"id":3,"format":"SPECIAL","seasonYear":2016,"title":{"romaji":"Kleeblatt","english":null,"native":null},"synonyms":[]},
         {"id":4,"format":"TV","seasonYear":2017,"title":{"romaji":"Kleeblatt","english":null,"native":null},"synonyms":[]}]
        """).list
        func strict(_ year: Int?, isMovie: Bool = false) -> Int? { CharacterService.best("Kleeblatt", year: year, isMovie: isMovie, in: media, isCertain: false) }
        XCTAssertEqual([strict(2017), strict(2018), strict(2003), strict(nil), strict(2017, isMovie: true)], [4, 4, nil, nil, nil])
        // Steht fest, dass es ein Anime ist, reicht der beste Treffer aus demselben Jahr.
        XCTAssertEqual([CharacterService.closest(year: 2018, isMovie: false, in: media), CharacterService.closest(year: 2018, isMovie: true, in: media),
                        CharacterService.closest(year: 2016, isMovie: false, in: media), CharacterService.closest(year: nil, isMovie: false, in: media)], [1, 2, nil, nil])
    }

    func testReadsTranslations() {
        func read(_ text: String) -> String? { Translator.read(Data(text.utf8)) }
        XCTAssertEqual(read(#"{"responseData":{"translatedText":"Er ist &bdquo;stark&ldquo;."},"quotaFinished":false}"#), "Er ist „stark“.")
        XCTAssertNil(read(#"{"responseData":{"translatedText":"Er"},"quotaFinished":true}"#))
        XCTAssertNil(read(#"{"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY."}}"#))
        XCTAssertNil(read("<html>"))
        XCTAssertEqual(Translator.parts("aa bb cc", most: 5), ["aa bb", "cc"])
    }
}
