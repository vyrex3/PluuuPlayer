import Foundation
import XCTest
@testable import JellyfinKit
@testable import TrackerKit

/// Anmeldung am Fernseher mit dem QR-Code. Das feste Beispiel prüft auch die Android-App, damit beide dieselbe Sprache sprechen.
final class HandoverTests: XCTestCase {
    private let key = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
    private let sealed = "AQIDBAUGBwgJCgsMfsgpsJ7imeUpgFllcX2DRCswldy7TySqyjqXBqSUF6fnyt-aKJjdrYOOlsewtYw08tR10eypBkEGTTz9X3xB30hHtuO1HwsLj4KG5Zf0"

    func testReadsTheSharedExample() throws {
        let link = "pluuuplayer://tv?dienst=anilist&geraet=tv-1&name=Wohnzimmer%20TV&schluessel=\(key)"
        let handover = try XCTUnwrap(Handover(link: XCTUnwrap(URL(string: link))))
        XCTAssertEqual(handover.service, .aniList)
        XCTAssertEqual([handover.deviceId, handover.deviceName], ["tv-1", "Wohnzimmer TV"])
        XCTAssertEqual(handover.link.absoluteString, link)
        XCTAssertEqual(handover.open(sealed), TrackerToken(accessToken: "abc.DEF-123", expiresAt: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    func testOnlyTheRightScreenCanReadIt() throws {
        let screen = Handover(service: .aniList, deviceId: "tv-1", deviceName: "Küche & Flur")
        let phone = try XCTUnwrap(Handover(link: screen.link))
        XCTAssertEqual(phone, screen)
        let message = try phone.seal(TrackerToken(accessToken: "geheim", expiresAt: Date(timeIntervalSince1970: 5)))
        XCTAssertFalse(message.contains("geheim"))
        XCTAssertEqual(screen.open(message)?.accessToken, "geheim")
        XCTAssertNil(Handover(service: .aniList, deviceId: "tv-1", deviceName: "Küche").open(message))
        for broken in ["", "abc", "kein Base64!", String(message.dropLast(4)), String(message.reversed())] { XCTAssertNil(screen.open(broken), broken) }
    }

    func testMyAnimeListCanRenewItself() throws {
        let screen = Handover(service: .myAnimeList, deviceId: "tv-1", deviceName: "Küche")
        let token = TrackerToken(accessToken: "kurz", refreshToken: "lang", expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(screen.open(try XCTUnwrap(Handover(link: screen.link)).seal(token)), token)
        XCTAssertEqual([TrackerService.aniList, .myAnimeList].map(\.sharesSignIn), [true, false])
    }

    func testIgnoresOtherLinks() throws {
        for link in ["pluuuplayer://anilist#access_token=x", "https://tv?dienst=anilist", "pluuuplayer://tv?dienst=anilist&geraet=tv&schluessel=kurz", "pluuuplayer://tv?dienst=netflix&geraet=tv&schluessel=\(key)"] {
            XCTAssertNil(Handover(link: try XCTUnwrap(URL(string: link))), link)
        }
    }

    func testCodesCarryTheNumberWhereTheServiceAllowsIt() throws {
        func check(_ address: String, scan: String, short: String) throws {
            let code = DeviceCode(deviceCode: "d", userCode: "5055CC52", verificationURL: try XCTUnwrap(URL(string: address)), expiresIn: 600, interval: 5)
            XCTAssertEqual(code.scanURL.absoluteString, scan)
            XCTAssertEqual(code.shortAddress, short)
        }
        try check("https://trakt.tv/activate", scan: "https://trakt.tv/activate/5055CC52", short: "trakt.tv/activate")
        try check("https://simkl.com/pin/5055CC52", scan: "https://simkl.com/pin/5055CC52", short: "simkl.com/pin")
        try check("https://wetrakr.com/link?code=5055CC52", scan: "https://wetrakr.com/link?code=5055CC52", short: "wetrakr.com/link")
    }

    func testQuickConnectPage() throws {
        for address in ["https://film.example/jellyfin", "https://film.example/jellyfin/"] {
            let client = JellyfinClient(baseURL: try XCTUnwrap(URL(string: address)), info: ClientInfo(client: "P", device: "D", deviceId: "d", version: "1"))
            XCTAssertEqual(client.quickConnectPage(code: "482913")?.absoluteString, "https://film.example/jellyfin/web/#/quickconnect?code=482913")
        }
    }
}
