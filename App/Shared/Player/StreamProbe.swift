import Foundation
import JellyfinKit

/// Fragt jede Quelle kurz nach einem Stück aus der Mitte. Antwortet sie darauf, kann man spulen.
enum StreamProbe {
    static func support(for candidates: [StreamCandidate]) async -> [StreamCandidate: RangeSupport] {
        await withTaskGroup(of: (StreamCandidate, RangeSupport).self) { group in
            for candidate in candidates where candidate.method != .transcode {
                group.addTask { (candidate, await probe(candidate)) }
            }
            var support: [StreamCandidate: RangeSupport] = [:]
            for await (candidate, result) in group { support[candidate] = result }
            return support
        }
    }

    private static func probe(_ candidate: StreamCandidate) async -> RangeSupport {
        var request = URLRequest(url: candidate.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        for (name, value) in candidate.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=65536-65599", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else { return .unreachable }
        // Nur die Kopfzeilen zählen. Ohne Abbruch käme sonst womöglich der ganze Film.
        bytes.task.cancel()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 206: return .supported
        case 200: return .unsupported
        default: return .unreachable
        }
    }
}
