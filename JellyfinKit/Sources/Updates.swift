import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Die neueste veröffentlichte Version bei GitHub.
public struct AppRelease: Decodable, Equatable, Sendable {
    public static let page = URL(string: "https://github.com/vyrex3x/PluuuPlayer/releases/latest")!

    public let tag: String
    public var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

    enum CodingKeys: String, CodingKey { case tag = "tag_name" }

    public init(tag: String) { self.tag = tag }

    public func isNewer(than current: String) -> Bool {
        func numbers(_ text: String) -> [Int] { text.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let mine = numbers(version), other = numbers(current)
        for index in 0 ..< max(mine.count, other.count) {
            let a = index < mine.count ? mine[index] : 0, b = index < other.count ? other[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    public static func latest(session: URLSession = .shared) async throws -> AppRelease {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/vyrex3x/PluuuPlayer/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(AppRelease.self, from: data)
    }
}
