import Foundation
import JellyfinKit

/// Stand eines Titels, den der Server noch nicht kennt. `revision` ändert sich bei jedem neuen Stand.
struct OfflineMark: Codable, Equatable {
    var position = 0.0
    var isWatched = false
    var revision = UUID().uuidString
}

/// Server und Benutzer. Beide zusammen sind ein Konto.
enum Account {
    static func of(_ client: JellyfinClient?) -> String? {
        guard let client, let user = client.credentials?.userId, !user.isEmpty else { return nil }
        return "\(client.baseURL.absoluteString) \(user)"
    }

    /// Ob ein Download zu diesem Konto gehört. Aus Fassungen bis 0.16 fehlt die Angabe, bis sich wieder jemand anmeldet.
    static func owns(_ owner: String?, _ client: JellyfinClient?) -> Bool { owner == nil || owner == of(client) }
}

/// Merkt sich, wie weit geladene Titel ohne Verbindung geschaut wurden, und meldet es dem richtigen Konto nach.
@MainActor
final class OfflineProgress {
    struct Entry {
        let id: String
        let sourceID: String?
        let marks: [String: OfflineMark]
    }

    private let all: () -> [Entry]
    private let change: (String, @escaping (inout [String: OfflineMark]) -> Void) -> Void
    private let client: () -> JellyfinClient?
    private var isSending = false

    init(all: @escaping () -> [Entry], change: @escaping (String, @escaping (inout [String: OfflineMark]) -> Void) -> Void, client: @escaping () -> JellyfinClient?) {
        self.all = all
        self.change = change
        self.client = client
    }

    private func owner(_ client: JellyfinClient?) -> String? { Account.of(client) }

    private func mark(_ id: String, _ owner: String?) -> OfflineMark? { owner.flatMap { all().first { $0.id == id }?.marks[$0] } }

    /// Stelle des angemeldeten Kontos.
    func position(_ id: String) -> Double? { mark(id, owner(client()))?.position }

    /// Kurz vor dem Ende gilt der Titel als gesehen und beginnt beim nächsten Mal von vorn.
    /// - Returns: Kennung dieses Standes für `markSynced`.
    func remember(_ position: Double, of duration: Double, id: String, client: JellyfinClient) -> String? {
        guard let owner = owner(client) else { return nil }
        let isWatched = duration > 0 && position / duration > 0.92
        let mark = OfflineMark(position: isWatched ? 0 : position, isWatched: isWatched)
        change(id) { $0[owner] = mark }
        return mark.revision
    }

    /// Der Server hat genau diesen Stand übernommen. Ein neuerer bleibt stehen.
    func markSynced(_ id: String, client: JellyfinClient, revision: String?) {
        guard let revision, let owner = owner(client), mark(id, owner)?.revision == revision else { return }
        change(id) { $0[owner] = nil }
    }

    /// Meldet dem Server nach, was dieses Konto ohne Verbindung geschaut hat.
    func sync() async {
        guard !isSending, let client = client(), let owner = owner(client) else { return }
        isSending = true
        defer { isSending = false }
        for entry in all() {
            guard self.owner(self.client()) == owner else { return }
            guard let mark = mark(entry.id, owner), mark.isWatched || mark.position > 0 else { continue }
            do {
                if mark.isWatched {
                    try await client.setPlayed(true, itemId: entry.id)
                } else {
                    try await client.reportOffline(itemId: entry.id, mediaSourceId: entry.sourceID, seconds: mark.position)
                }
            } catch { return }
            markSynced(entry.id, client: client, revision: mark.revision)
        }
    }
}
