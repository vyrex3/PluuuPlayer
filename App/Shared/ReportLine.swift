import Foundation

/// Meldungen über die Wiedergabe gehen der Reihe nach an den Server. Sonst kann ein altes „läuft“ nach einem neuen „pausiert“ ankommen, und andere Geräte sehen
/// bis zu zehn Sekunden das Falsche.
@MainActor
final class ReportLine {
    private var last: Task<Bool, Never>?
    private var isWaiting = false

    /// Anfang und Ende. Das Ergebnis sagt, ob der Server es weiß.
    @discardableResult
    func send(_ report: @escaping @MainActor () async throws -> Void) -> Task<Bool, Never> {
        isWaiting = false
        return add(report)
    }

    /// Zwischenstand. `report` liest ihn erst, wenn es an der Reihe ist. Wartet schon einer, reicht dieser.
    func update(_ report: @escaping @MainActor () async throws -> Void) {
        guard !isWaiting else { return }
        isWaiting = true
        add { [weak self] in
            self?.isWaiting = false
            try await report()
        }
    }

    @discardableResult
    private func add(_ report: @escaping @MainActor () async throws -> Void) -> Task<Bool, Never> {
        let task = Task { [last] in
            _ = await last?.value
            // Ohne Verbindung läuft der Film trotzdem weiter.
            return (try? await report()) != nil
        }
        last = task
        return task
    }
}
