import CoreImage
import UIKit
import XCTest

/// Bedient die App am Apple TV mit der Fernbedienung, so wie jemand auf dem Sofa. Läuft mit den Beispielinhalten im Simulator.
@MainActor
final class RemoteTests: XCTestCase {
    private let remote = XCUIRemote.shared
    private let app = XCUIApplication()

    /// Die Zurück-Taste führt in den Einstellungen zurück, aber nicht aus der App hinaus.
    func testBackInSettings() {
        launch("settings")
        find("Aussehen")
        walk(.down, to: "Tracker")
        remote.press(.select)
        find("Über Trakt")
        remote.press(.menu)
        find("Seerr, Radarr und Sonarr")
        XCTAssertEqual(app.state, .runningForeground, "Zurück aus den Trackern hat die App verlassen.")
        remote.press(.menu)
        find("Nordlicht")
        shot("Zurück aus den Einstellungen")
        XCTAssertEqual(app.state, .runningForeground, "Zurück in den Einstellungen hat die App verlassen.")
    }

    /// Die Bereiche stehen links untereinander und lassen sich dort wechseln.
    func testAreasOnTheLeft() {
        launch("home")
        find("Nordlicht")
        // Nach dem Start ist die Leiste offen. Rechts davon liegen die Filme, dort klappt sie zu.
        walk(.right, to: "Nordlicht", first: .down)
        sleep(1)
        shot("Startseite")
        openSidebar()
        shot("Leiste links")
        let names = ["Start", "Suche", "Einstellungen"]
        let frames = names.compactMap { name in elements(name).map(\.frame).filter { !$0.isEmpty && $0.midX < 700 }.min { $0.minX < $1.minX } }
        XCTAssertEqual(frames.count, names.count, "In der Leiste fehlt ein Bereich:\n\(app.debugDescription)")
        XCTAssertTrue(zip(frames, frames.dropFirst()).allSatisfy { $0.minY < $1.minY }, "Die Bereiche stehen nicht untereinander: \(frames)")
        walk(.down, to: "Einstellungen")
        remote.press(.select)
        find("Player gestalten")
        shot("Einstellungen über die Leiste")
    }

    /// Eine Folge mit mehreren Quellen fragt nach, auch wenn der Server beim Abspielen nur eine nennt.
    func testSourcesOfAnEpisode() {
        launch("home")
        find("Hafenviertel")
        walk(.right, to: "Hafenviertel", first: .down)
        remote.press(.select)
        find("Weiter ab")
        walk(.down, to: "Weiter ab")
        remote.press(.select)
        find("Ebbe WEB")
        sleep(1)
        shot("Quelle bei einer Folge")
        let frame = elements("Ebbe WEB").map(\.frame).max { $0.width < $1.width } ?? .zero
        XCTAssertGreaterThan(frame.width, 1200, "Das Fenster ist wieder so schmal wie am iPhone.")
        walk(.down, to: "Ebbe OmU")
        shot("Dritte Quelle")
        remote.press(.menu)
        find("Weiter ab")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Neben den Anmeldungen steht ein QR-Code, den eine Kamera lesen kann.
    func testCodes() throws {
        for (screen, start) in [("trackerCode", "https://trakt.tv/activate/7F3K9Q2M"), ("trackerPhone", "pluuuplayer://tv?dienst=anilist&geraet=demo&name=Wohnzimmer&schluessel="), ("loginCode", "https://demo.invalid/web/#/quickconnect?code=482913")] {
            launch(screen)
            sleep(4)
            shot("QR \(screen)")
            let found = try codes()
            XCTAssertTrue(found.contains { $0.hasPrefix(start) }, "\(screen): gelesen wurde \(found)")
        }
    }

    /// Beim Anmelden bleibt die Auswahl neben dem QR-Code, und die Leiste verdeckt ihn nicht.
    func testSigningInKeepsTheCodeVisible() throws {
        launch("trackers")
        find("Über Trakt")
        walk(.down, to: "AniList")
        remote.press(.select)
        find("Bei AniList anmelden")
        walk(.down, to: "Bei AniList anmelden")
        remote.press(.select)
        find("mit der Kamera deines Handys")
        sleep(2)
        shot("QR nach dem Klick")
        // Der QR-Code führt auf eine Seite dieses Apple TV. So sieht sie das Handy.
        let found = try codes()
        let address = try XCTUnwrap(found.first { $0.hasPrefix("http://") }.flatMap { URL(string: $0) }, "Gelesen wurde \(found)")
        let page = try String(contentsOf: address, encoding: .utf8)
        XCTAssertTrue(page.contains("AniList auf") && page.contains("pluuuplayer://tv?"), page)
        XCTAssertTrue(focused.contains("Abbrechen"), "Ausgewählt ist „\(focused)“.")
        remote.press(.select)
        find("Bei AniList anmelden")
    }

    /// Die Leiste im Player steht unten, auch wenn der Film ruhig läuft.
    func testPlayerBarAtTheBottom() {
        launch("controls")
        find("Sprache, Untertitel und Bild")
        sleep(1)
        shot("Player")
        let frame = elements("Sprache, Untertitel und Bild").map(\.frame).first { !$0.isEmpty } ?? .zero
        XCTAssertGreaterThan(frame.midY, 880, "Die Leiste steht zu weit oben: \(frame)")
    }

    /// Beim Fernsehen führt ein Knopf mit Text zu den Sendern, sonst zu Folgen oder Kapiteln.
    func testPanelButtonHasText() {
        launch("controls")
        find("Sprache, Untertitel und Bild")
        walk(.right, to: "Kapitel", first: .down)
        remote.press(.select)
        find("Morgengrauen")
        shot("Kapitel im Player")
        remote.press(.menu)
        find("Sprache, Untertitel und Bild")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Mit der Tastatur der App lässt sich tippen.
    func testOwnKeyboard() {
        launch("keyboard")
        find("Leerzeichen")
        walk(.up, to: "1")
        remote.press(.select)
        find("nord1")
        shot("Tastatur der App")
    }

    /// Ein langer Druck auf ein Plakat öffnet das Schnellmenü.
    func testLongPressOnAPoster() {
        launch("home")
        find("Nordlicht")
        walk(.right, to: "Nordlicht", first: .down)
        remote.press(.select, forDuration: 1.5)
        find("Als gesehen markieren")
        find("Zu den Favoriten")
        sleep(1)
        shot("Schnellmenü")
        remote.press(.menu)
        find("Nordlicht")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Filter in einem Ordner lassen sich mit der Fernbedienung wählen und wieder aufheben.
    func testFilterInAFolder() {
        launch("folder")
        find("Neonregen")
        walk(.right, to: "Nach Stand filtern", first: .up)
        remote.press(.select)
        find("Angefangen")
        shot("Filter offen")
        walk(.down, to: "Ungesehen")
        remote.press(.select)
        find("Zurücksetzen")
        sleep(1)
        shot("Nur Ungesehenes")
        walk(.right, to: "Zurücksetzen")
        remote.press(.select)
        find("Nach Stand filtern: Gesehen?")
    }

    // MARK: - Helfer

    /// Was eine Kamera auf dem Bildschirm lesen würde.
    private func codes() throws -> [String] {
        let image = try XCTUnwrap(CIImage(image: XCUIScreen.main.screenshot().image))
        let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?.features(in: image) ?? []
        return found.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    private func launch(_ screen: String) {
        continueAfterFailure = false
        app.launchArguments = ["-demo", screen, "-style", "cartoon", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
    }

    private func elements(_ text: String) -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).allElementsBoundByIndex
    }

    private func find(_ text: String) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        if !element.waitForExistence(timeout: 20) {
            shot("Fehler")
            XCTFail("„\(text)“ nicht gefunden:\n\(app.debugDescription)")
        }
    }

    private var focused: String {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard element.exists else { return "" }
        // In der Leiste ist die ganze Zeile ausgewählt, ihr Name steht am Knopf darin.
        guard element.label.isEmpty else { return element.label }
        let inside = element.descendants(matching: .button).firstMatch
        return inside.exists ? inside.label : ""
    }

    /// Drückt eine Richtung, bis die Auswahl dort ist.
    private func walk(_ key: XCUIRemote.Button, to text: String, first: XCUIRemote.Button? = nil) {
        var seen: [String] = []
        for _ in 0 ..< 60 {
            let now = focused
            if now.contains(text) { return }
            // Steht die Auswahl noch nicht in der Reihe, führt erst die andere Richtung dorthin.
            let isStuck = seen.last == now
            seen.append(now)
            remote.press(isStuck ? first ?? key : key)
            usleep(400_000)
        }
        shot("Fehler")
        XCTFail("„\(text)“ nicht erreicht, ausgewählt waren: \(seen)\n\(app.debugDescription)")
    }

    private func openSidebar() {
        remote.press(.menu)
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground, "Zurück auf der Startseite hat die App verlassen, statt die Leiste zu öffnen.")
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        (attachment.name, attachment.lifetime) = (name, .keepAlways)
        add(attachment)
    }
}
