#if DEBUG
import Foundation
import JellyfinKit
import UIKit

/// Beispielinhalte für Screenshots ohne echten Server. Nur in Debug-Builds enthalten.
/// Start im Simulator mit den Argumenten `-demo home` (weitere Ansichten siehe `Screen`).
enum Demo {
    enum Screen: String {
        case login, home, libraries, detail, series, search, design, player, sources, trackers, settings, controls, menu
        case movies, series2, anime, live, guide, folders, downloads, motion, figure, discover

        var area: AppArea {
            switch self {
            case .libraries, .movies, .series2, .anime, .live, .guide, .folders: .libraries
            case .settings: .settings
            case .discover: .discover
            #if os(iOS)
            case .downloads: .downloads
            #endif
            default: .home
            }
        }

        var category: Category? {
            switch self {
            case .series2: .series
            case .anime: .anime
            case .live, .guide: .live
            case .folders: nil
            default: .movies
            }
        }
    }

    /// Startargumente der Form `-name wert` legt iOS in den UserDefaults ab.
    static let screen = UserDefaults.standard.string(forKey: "demo").flatMap(Screen.init)

    /// `-style anime` zeigt die Beispielinhalte in einem anderen Stil.
    static let style = UserDefaults.standard.string(forKey: "style").flatMap(AppStyle.init)

    static func startServer(info: ClientInfo) -> JellyfinClient {
        URLProtocol.registerClass(DemoServer.self)
        return JellyfinClient(
            baseURL: URL(string: "https://\(DemoServer.host)")!,
            info: info,
            credentials: Credentials(userId: "demo", userName: "Demo", accessToken: "demo")
        )
    }

    static func sourceRequest(_ client: JellyfinClient) -> SourceRequest {
        SourceRequest(item: movie, fromBeginning: false, versions: Task { try await client.playbackPlan(itemId: "m1").versions })
    }

    static var series: JellyfinItem { try! JellyfinItem(demoJSON: DemoServer.series[0].json) }

    #if os(iOS)
    /// Downloads in jedem Zustand.
    static var downloads: [Download] {
        func item(_ title: DemoTitle) -> JellyfinItem { try! JellyfinItem(demoJSON: title.json) }
        let gigabyte: Int64 = 1_000_000_000
        return [
            Download(item: item(DemoServer.movies[3]), sourceName: "4K kompakt", state: .loading, received: 47 * gigabyte / 10, expected: 113 * gigabyte / 10),
            Download(item: item(DemoServer.episode("x4", "Springtide", "Hafenviertel", 5, played: 0)), state: .paused, received: 6 * gigabyte / 10, expected: 14 * gigabyte / 10),
            Download(item: movie, sourceName: "Full HD", state: .finished, received: 64 * gigabyte / 10, expected: 64 * gigabyte / 10),
            Download(item: item(DemoServer.episode("x0", "Flut", "Hafenviertel", 1, played: 0)), sourceName: "1080p", state: .finished, received: 13 * gigabyte / 10, expected: 13 * gigabyte / 10),
            Download(item: item(DemoServer.episode("x1", "Strandgut", "Hafenviertel", 2, played: 0)), sourceName: "1080p", state: .finished, received: 12 * gigabyte / 10, expected: 12 * gigabyte / 10),
        ]
    }
    #endif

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
    var hasImages = true

    private var images: String {
        hasImages ? #","ImageTags":{"Primary":"1","Thumb":"1"},"BackdropImageTags":["1"]"# : ""
    }

    var json: String {
        """
        {"Id":"\(id)","Name":"\(name)","Type":"\(type)","ProductionYear":\(year)\(images)\(extra)}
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
        "People":[{"Id":"p1","Name":"Mara Lindqvist","Role":"Signe","Type":"Actor","PrimaryImageTag":"1"},
         {"Id":"p2","Name":"Jonas Feld","Role":"Der Techniker","Type":"Actor"},
         {"Id":"p3","Name":"Ada Okoro","Role":"Dr. Hale","Type":"Actor","PrimaryImageTag":"1"},
         {"Id":"p4","Name":"Theo Brandt","Role":"Stimme im Funk","Type":"Actor","PrimaryImageTag":"1"}],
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

    static let series = [
        DemoTitle(id: "t1", name: "Hafenviertel", year: 2024, type: "Series", extra: """
        ,"CommunityRating":7.9,"OfficialRating":"FSK-16","Overview":"Zwischen Kränen und Containern sucht eine \
        Zöllnerin nach einer verschwundenen Ladung. Doch im Hafen schuldet jeder jemandem einen Gefallen."
        """),
        DemoTitle(id: "t2", name: "Orbit Neun", year: 2025, type: "Series"),
        DemoTitle(id: "t3", name: "Die Kartografin", year: 2023, type: "Series"),
        DemoTitle(id: "t4", name: "Waldgrenze", year: 2026, type: "Series"),
        DemoTitle(id: "t5", name: "Funkstille", year: 2022, type: "Series"),
    ]

    static let anime = [
        ("a1", "Klingen im Nebel", 2025), ("a2", "Sternenpostamt", 2024), ("a3", "Mecha Garten", 2026),
        ("a4", "Die letzte Teezeremonie", 2023), ("a5", "Fuchsfeuer", 2025), ("a6", "Turbo Ramen", 2022),
    ].map { DemoTitle(id: $0.0, name: $0.1, year: $0.2, type: "Series", extra: #","Genres":["Anime"]"#) }

    static let channels = ["Nordfunk 1", "Kanal Blau", "Kino Eins", "Sport Direkt", "Kinderwelle", "Doku Plus", "Nachtmusik", "Küste TV", "Regional 3", "Serienzeit"]
        .enumerated().map { index, name in
            DemoTitle(id: "c\(index)", name: name, year: 2026, type: "TvChannel", extra: ",\"ChannelNumber\":\"\(index + 1)\"", hasImages: false)
        }

    /// Sendungen von gestern bis morgen. Jeder Sender hat andere Längen, der vorletzte gar kein Programm.
    static func programs(on channel: String) -> [String] {
        guard let number = Int(channel.dropFirst()), number != 8 else { return [] }
        let names = ["Abendnachrichten", "Küstenwache Ost", "Salzwind", "Handball: Finale", "Pluuu und die Sterne", "Unter dem Eis", "Klaviernacht", "Wetter", "Spätfilm: Neonregen"]
        let lengths = [15, 45, 90, 105, 25, 50, 60, 10, 110]
        var start = -12 - number * 7
        return (0 ..< 12).map { index in
            let pick = (number + index) % names.count
            defer { start += lengths[pick] }
            return program("\(channel)-\(index)", names[pick], start: start, minutes: lengths[pick], channel: channel)
        }
    }

    static func program(_ id: String, _ name: String, start: Int, minutes: Int, channel: String) -> String {
        let begin = Date.now.addingTimeInterval(Double(start) * 60)
        let end = begin.addingTimeInterval(Double(minutes) * 60)
        return """
        {"Id":"\(id)","ChannelId":"\(channel)","Name":"\(name)","StartDate":"\(begin.formatted(.iso8601))","EndDate":"\(end.formatted(.iso8601))"}
        """
    }

    static func episode(_ id: String, _ name: String, _ series: String, _ number: Int, played: Int) -> DemoTitle {
        DemoTitle(id: id, name: name, year: 2025, type: "Episode", extra: """
        ,"SeriesName":"\(series)","ParentIndexNumber":1,"IndexNumber":\(number),"RunTimeTicks":27600000000,"UserData":{"PlayedPercentage":\(played)}
        """)
    }

    private static let libraries = [
        DemoTitle(id: "l1", name: "Filme", year: 2025, type: "CollectionFolder", extra: #","CollectionType":"movies""#),
        DemoTitle(id: "l2", name: "Serien", year: 2025, type: "CollectionFolder", extra: #","CollectionType":"tvshows""#),
        // Ohne eigenes Bild, wie bei Mediatheken aus Plugins.
        DemoTitle(id: "l3", name: "Beliebte Filme", year: 2025, type: "CollectionFolder", hasImages: false),
        DemoTitle(id: "l4", name: "Neue Serien", year: 2025, type: "CollectionFolder", hasImages: false),
        DemoTitle(id: "l5", name: "Familienabend", year: 2025, type: "CollectionFolder", hasImages: false),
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
        if path.last == "Similar" { return page(Array(movies.dropFirst(3))) }
        let query = url.query() ?? ""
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
        case "Items/m1/PlaybackInfo":
            return Data(#"""
            {"PlaySessionId":"p","MediaSources":[
             {"Id":"a","Size":24800000000,"Name":"4K Fassung\nNordlicht.2025.2160p.German.DL.DV.HDR10+.HEVC\n🗣️ 🇩🇪 🇬🇧"},
             {"Id":"b","Size":11300000000,"Name":"4K kompakt\nNordlicht.2025.2160p.German.HDR10.HEVC.Atmos\n🗣️ 🇩🇪"},
             {"Id":"c","Size":6400000000,"Name":"Full HD\nNordlicht.2025.1080p.German.DL.H.264.DTS\n🗣️ 🇩🇪 🇬🇧"},
             {"Id":"d","Size":2100000000,"Name":"Für unterwegs\nNordlicht.2025.720p.English.H.264\n🗣️ 🇬🇧"}]}
            """#.utf8)
        case "Users/Me":
            return Data(#"{"Policy":{"EnableContentDownloading":true}}"#.utf8)
        case "Genres":
            return page(["Abenteuer", "Drama", "Familie", "Komödie", "Krimi", "Science-Fiction"].map { DemoTitle(id: $0, name: $0, year: 2025, type: "Genre", hasImages: false) })
        case "Persons":
            return page([DemoTitle(id: "p1", name: "Nela Brandt", year: 1990, type: "Person"), DemoTitle(id: "p4", name: "Theo Nebel", year: 1984, type: "Person")])
        case "LiveTv/Channels":
            return page(channels)
        case "LiveTv/Programs":
            let wanted = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "channelIds" }?.value ?? "c0"
            return Data("{\"Items\":[\(wanted.split(separator: ",").flatMap { programs(on: String($0)) }.joined(separator: ","))]}".utf8)
        case "Items" where query.contains("genres=Anime"):
            return page(anime)
        case "Items" where query.contains("tags=anime"):
            return page([])
        case "Items" where query.contains("includeItemTypes=Series") && !query.contains("Movie"):
            return page(series)
        case "Items/Suggestions":
            return page(Array(series.prefix(3) + movies.suffix(3)))
        case "Shows/t1/Seasons":
            return page([
                DemoTitle(id: "s1", name: "Staffel 1", year: 2024, type: "Season", extra: #","IndexNumber":1"#),
                DemoTitle(id: "s2", name: "Staffel 2", year: 2025, type: "Season", extra: #","IndexNumber":2"#),
            ])
        case "Shows/t1/Episodes":
            let names = ["Flut", "Strandgut", "Lotsen", "Ebbe", "Springtide", "Anker"]
            return page(names.enumerated().map { index, name in
                episode("x\(index)", name, "Hafenviertel", index + 1, played: index == 3 ? 61 : 0)
            })
        case "Items/t1":
            return Data(series[0].json.utf8)
        case "Items" where url.query()?.contains("searchTerm") == true:
            return page([movies[3], series[0], movies[0], movies[4]])
        case "Items" where url.query()?.contains("parentId=l4") == true:
            return page(series)
        case "Items" where url.query()?.contains("parentId=l5") == true:
            return page(Array(movies.reversed()))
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
