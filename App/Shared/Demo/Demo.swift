#if DEBUG
import Foundation
import JellyfinKit
import UIKit

/// Beispielinhalte für Screenshots ohne echten Server. Nur in Debug-Builds enthalten.
/// Start im Simulator mit den Argumenten `-demo home` (oder login, libraries, detail, settings).
enum Demo {
    enum Screen: String {
        case login, home, libraries, detail, settings

        var area: AppArea {
            switch self {
            case .libraries: .libraries
            case .settings: .settings
            default: .home
            }
        }
    }

    /// Startargumente der Form `-name wert` legt iOS in den UserDefaults ab.
    static let screen = UserDefaults.standard.string(forKey: "demo").flatMap(Screen.init)

    static func startServer(info: ClientInfo) -> JellyfinClient {
        URLProtocol.registerClass(DemoServer.self)
        return JellyfinClient(
            baseURL: URL(string: "https://\(DemoServer.host)")!,
            info: info,
            credentials: Credentials(userId: "demo", userName: "Demo", accessToken: "demo")
        )
    }

    static var movie: JellyfinItem {
        // Der eigene Beispieltext ist immer lesbar. Ein Fehler hier soll sofort auffallen.
        try! JellyfinItem(demoJSON: DemoServer.movies[0].json)
    }
}

private struct DemoTitle {
    let id: String
    let name: String
    let year: Int
    var type = "Movie"
    var extra = ""

    var json: String {
        """
        {"Id":"\(id)","Name":"\(name)","Type":"\(type)","ProductionYear":\(year),"ImageTags":{"Primary":"1","Thumb":"1"},
         "BackdropImageTags":["1"]\(extra)}
        """
    }
}

/// Beantwortet Anfragen an den Beispielserver direkt in der App.
private final class DemoServer: URLProtocol {
    static let host = "demo.invalid"

    static let movies = [
        DemoTitle(id: "m1", name: "Nordlicht", year: 2025, extra: """
        ,"RunTimeTicks":79200000000,"OfficialRating":"FSK-12","CommunityRating":8.1,
        "Overview":"Eine Funkerin auf einer abgelegenen Polarstation empfängt ein Signal, das es nicht geben dürfte. \
        Während der Winter die Station einschließt, muss sie entscheiden, wem sie davon erzählt.",
        "UserData":{"PlaybackPositionTicks":25200000000,"PlayedPercentage":32},
        "MediaSources":[{"Id":"s1","MediaStreams":[
          {"Type":"Video","Codec":"hevc","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10Plus"},
          {"Type":"Audio","Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8,"IsDefault":true}]}]
        """),
        DemoTitle(id: "m2", name: "Der letzte Zug", year: 2024),
        DemoTitle(id: "m3", name: "Salzwind", year: 2023, extra: #","UserData":{"Played":true}"#),
        DemoTitle(id: "m4", name: "Neonregen", year: 2026),
        DemoTitle(id: "m5", name: "Stille Wasser", year: 2022),
        DemoTitle(id: "m6", name: "Kometenjahr", year: 2025),
        DemoTitle(id: "m7", name: "Das Uhrwerk", year: 2021),
        DemoTitle(id: "m8", name: "Föhnsturm", year: 2024),
    ]

    private static let series = [
        DemoTitle(id: "t1", name: "Hafenviertel", year: 2024, type: "Series"),
        DemoTitle(id: "t2", name: "Orbit Neun", year: 2025, type: "Series"),
        DemoTitle(id: "t3", name: "Die Kartografin", year: 2023, type: "Series"),
        DemoTitle(id: "t4", name: "Waldgrenze", year: 2026, type: "Series"),
        DemoTitle(id: "t5", name: "Funkstille", year: 2022, type: "Series"),
    ]

    private static func episode(_ id: String, _ name: String, _ series: String, _ number: Int, played: Int) -> DemoTitle {
        DemoTitle(id: id, name: name, year: 2025, type: "Episode", extra: """
        ,"SeriesName":"\(series)","ParentIndexNumber":1,"IndexNumber":\(number),"UserData":{"PlayedPercentage":\(played)}
        """)
    }

    private static let libraries = [
        DemoTitle(id: "l1", name: "Filme", year: 2025, type: "CollectionFolder", extra: #","CollectionType":"movies""#),
        DemoTitle(id: "l2", name: "Serien", year: 2025, type: "CollectionFolder", extra: #","CollectionType":"tvshows""#),
    ]

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.answer(to: url))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func answer(to url: URL) -> Data {
        let path = url.pathComponents.dropFirst()
        if path.contains("Images") { return picture(for: path.dropFirst().first ?? "", isPoster: path.last == "Primary") }

        func page(_ titles: [DemoTitle]) -> Data {
            Data("{\"Items\":[\(titles.map(\.json).joined(separator: ","))],\"TotalRecordCount\":\(titles.count)}".utf8)
        }
        switch path.joined(separator: "/") {
        case "UserViews":
            return page(libraries)
        case "UserItems/Resume":
            return page([movies[0], episode("e1", "Ebbe", "Hafenviertel", 4, played: 61), movies[3]])
        case "Shows/NextUp":
            return page([
                episode("e2", "Andocken", "Orbit Neun", 2, played: 0),
                episode("e3", "Weiße Flecken", "Die Kartografin", 6, played: 0),
            ])
        case "Items/Latest":
            let isSeries = url.query()?.contains("parentId=l2") == true
            return Data("[\((isSeries ? series : movies).map(\.json).joined(separator: ","))]".utf8)
        case "Items/m1":
            return Data(movies[0].json.utf8)
        default:
            return page(movies)
        }
    }

    /// Farbverlauf statt Filmplakat. Die Farbe hängt am Titel und bleibt deshalb immer gleich.
    private static func picture(for id: String, isPoster: Bool) -> Data {
        let hue = CGFloat(id.unicodeScalars.reduce(0) { $0 * 31 + Int($1.value) } % 360) / 360
        let size = isPoster ? CGSize(width: 400, height: 600) : CGSize(width: 1280, height: 720)
        return UIGraphicsImageRenderer(size: size).pngData { context in
            let colors = [
                UIColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1).cgColor,
                UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.25, alpha: 1).cgColor,
            ]
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) else { return }
            context.cgContext.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: []
            )
        }
    }
}
#endif
