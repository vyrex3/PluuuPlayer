import AetherEngine
import AVFAudio
import Foundation
import Observation
import ShazamKit
import TrackerKit

/// Findet heraus, welches Lied im Film gerade läuft. Fragt nur auf Knopfdruck, und zwar zuerst Shazam.
@MainActor
@Observable
final class SongCenter {
    enum State: Equatable {
        case listening
        case found(Song)
        case failed(String)
    }

    private static let storageKey = "songs"

    /// nil: Es ist nichts zu zeigen.
    private(set) var state: State?

    /// Eigener Schlüssel bei AudD. Leer: der öffentliche zum Ausprobieren.
    var key: String {
        didSet { if key != oldValue { Keychain.save(["key": key.trimmingCharacters(in: .whitespacesAndNewlines)], Self.storageKey) } }
    }

    @ObservationIgnored private var search: Task<Void, Never>?

    init() {
        let saved: [String: String]? = Keychain.load(Self.storageKey)
        key = saved?["key"] ?? ""
    }

    func listen(to engine: AetherEngine) {
        guard state != .listening else { return }
        state = .listening
        search = Task {
            let result: State
            do {
                result = .found(try await find(engine))
            } catch {
                guard !Task.isCancelled else { return }
                result = .failed((error as? SongError ?? .failed).localizedDescription)
            }
            if !Task.isCancelled { state = result }
        }
    }

    func close() {
        search?.cancel()
        search = nil
        state = nil
    }

    private func find(_ engine: AetherEngine) async throws -> Song {
        let sound = try await record(engine)
        // Shazam geht nur, wenn die App mit einem bezahlten Entwicklerkonto unterschrieben ist. Sonst meldet es einen Fehler, und AudD übernimmt.
        if let signature = sound.signature, let song = try await Self.shazam(signature) { return song }
        try Task.checkCancellation()
        return try await SongFinder(key: key).find(SongFinder.wav(sound.samples, rate: 16000))
    }

    /// nil: Shazam steht nicht zur Verfügung.
    private nonisolated static func shazam(_ signature: Data) async throws -> Song? {
        guard let signature = try? SHSignature(dataRepresentation: signature) else { return nil }
        switch await SHSession().result(from: signature) {
        case .match(let match):
            guard let item = match.mediaItems.first, let title = item.title else { return nil }
            return Song(title: title, artist: item.artist ?? "Unbekannt", artwork: item.artworkURL, link: item.webURL ?? item.appleMusicURL)
        case .noMatch: throw SongError.unknown
        default: return nil
        }
    }

    /// Hört dem Player ein paar Sekunden zu. Die Engine liefert dafür den fertigen Ton mit einem Kanal und 48 kHz.
    private func record(_ engine: AetherEngine) async throws -> (samples: [Int16], signature: Data?) {
        let stream = engine.installAudioTap()
        defer { engine.removeAudioTap() }
        guard engine.audioTapHasDeliverySource else { throw SongError.noSound }
        // Kommt nichts, etwa in einer Pause, soll niemand ewig warten.
        let limit = Task {
            try await Task.sleep(for: .seconds(20))
            engine.removeAudioTap()
        }
        defer { limit.cancel() }

        let generator = SHSignatureGenerator()
        var sound: [Float] = []
        var isComplete = true
        for await part in stream {
            try Task.checkCancellation()
            guard let values = part.buffer.floatChannelData?[0] else { continue }
            sound.append(contentsOf: UnsafeBufferPointer(start: values, count: Int(part.buffer.frameLength)))
            do { try generator.append(part.buffer, at: nil) } catch { isComplete = false }
            if sound.count >= SongFinder.seconds * 48000 { break }
        }
        try Task.checkCancellation()
        guard sound.count >= 3 * 48000 else { throw SongError.noSound }
        // AudD reichen 16 kHz. Das ist ein Drittel der Datenmenge.
        let samples = stride(from: 0, to: sound.count - 2, by: 3).map { start in
            Int16(max(-1, min(1, (sound[start] + sound[start + 1] + sound[start + 2]) / 3)) * 32767)
        }
        return (samples, isComplete ? generator.signature().dataRepresentation : nil)
    }
}
