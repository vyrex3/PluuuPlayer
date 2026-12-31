import Foundation
import JellyfinKit

/// Fragt jede Quelle kurz nach einem Stück aus der Mitte. Antwortet sie darauf, kann man spulen.
/// Steht der beste Weg fest, warten Filme nicht mehr auf langsame Antworten der übrigen.
enum StreamProbe {
    static func support(for candidates: [StreamCandidate]) async -> [StreamCandidate: RangeSupport] {
        await withTaskGroup(of: (StreamCandidate, RangeSupport).self) { group in
            let checked = candidates.filter { $0.method != .transcode && $0.method != .local }
            for candidate in checked {
                group.addTask { (candidate, await probe(candidate)) }
            }
            var support: [StreamCandidate: RangeSupport] = [:]
            for await (candidate, result) in group {
                support[candidate] = result
                let best = checked.first { support[$0] == nil || support[$0] == .supported }
                if let best, support[best] == .supported {
                    group.cancelAll()
                    break
                }
            }
            return support
        }
    }

    /// Öffnet eine Quelle, die der Server erst dann prüft, und wartet bis zu zehn Minuten auf den Anfang der Antwort.
    static func wake(_ candidate: StreamCandidate) async {
        var request = URLRequest(url: candidate.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 600)
        for (name, value) in candidate.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        guard let (bytes, _) = try? await URLSession.shared.bytes(for: request) else { return }
        bytes.task.cancel()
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
