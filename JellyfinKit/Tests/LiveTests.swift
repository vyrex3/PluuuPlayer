import Foundation
import XCTest
@testable import TrackerKit

/// Fragt die echten öffentlichen Listen ab. Läuft nur mit PLUUU_LIVE=1, im Workflow über den Haken „live“.
final class LiveTests: XCTestCase {
    private actor Findings {
        var first: DiscoverItem?
        var problems: [String] = []

        func add(_ service: TrackerService, _ row: DiscoverRow, _ result: Result<DiscoverPage, any Error>) {
            let page = try? result.get()
            let items = page?.items ?? []
            let pictures = items.filter { $0.poster != nil }.count
            print("\(service.title) \(row.title): \(items.count) Titel, \(pictures) Bilder, gesamt \(page?.total ?? -1), \(items.first?.title ?? "–") \(items.first?.note ?? "")")
            if items.isEmpty || pictures < items.count / 2 { problems.append("\(row.title): \(items.count) Titel \(result)".prefix(200).description) }
            if first == nil { first = items.first }
        }
    }

    private func check(_ service: TrackerService, _ term: String) async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["PLUUU_LIVE"] == "1")
        let client = TrackerClient(service: service, clientID: environment["\(service.title.uppercased())_CLIENT_ID"] ?? "", appVersion: "0.8.0")
        let rows = DiscoverRow.all(for: service), findings = Findings()
        await client.loadAll(rows, token: nil) { row, result in await findings.add(service, row, result) }
        let problems = await findings.problems
        XCTAssertEqual(problems, [])
        let found = await findings.first
        let details = await client.details(of: try XCTUnwrap(found))
        print("\(service.title) \(details.item.title): \((details.item.overview ?? "").prefix(90)) | ähnlich \(details.related.count), \(details.item.genres)")
        XCTAssertNotNil(details.item.overview)
        if !client.searchNeedsLogin {
            let hits = try await client.searchTitles(term).items
            XCTAssertTrue(hits.contains { $0.title.localizedCaseInsensitiveContains(term) })
        }
        let next = try await client.load(try XCTUnwrap(rows.first { !$0.needsLogin && $0.hasMore }), page: 2)
        XCTAssertFalse(next.items.isEmpty)
    }

    func testTrakt() async throws { try await check(.trakt, "Matrix") }
    func testSimkl() async throws { try await check(.simkl, "Matrix") }
    func testWeTrakr() async throws { try await check(.weTrakr, "Matrix") }
    func testAniList() async throws { try await check(.aniList, "Naruto") }
}
