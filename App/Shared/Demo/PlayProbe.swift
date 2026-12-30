#if DEBUG
import AetherEngine
import JellyfinKit
import SwiftUI

/// Spielt im Simulator einen echten Film vom Beispielserver ab, stellt dabei das Hochskalieren um und schreibt mit, ob er weiterläuft.
/// Start mit `-probe http://127.0.0.1:8097`, siehe `Scripts/screenshots.sh`.
struct PlayProbe: View {
    static let server = UserDefaults.standard.string(forKey: "probe").flatMap { URL(string: $0) }

    @Environment(AppModel.self) private var app
    @State private var request: PlayRequest?
    @State private var showsMenu = false

    private var client: JellyfinClient {
        JellyfinClient(baseURL: Self.server!, info: app.clientInfo, credentials: Credentials(userId: "u", userName: "Demo", accessToken: "demo"))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let request, let playback = app.playback { PlayerScreen(request: request, client: client, playback: playback) }
        }
        .fullScreenCover(isPresented: $showsMenu) { if let playback = app.playback { TrackPicker(playback: playback, engine: playback.engine) } }
        .task { await run() }
    }

    private func run() async {
        guard let playback = app.playback else { return Self.say("Kein Player") }
        EngineLog.handler = { line in Self.say("  " + line) }
        guard let item = try? await client.item("m4") else { return Self.say("Der Beispielserver antwortet nicht") }
        request = PlayRequest(item: item, fromBeginning: true)
        await watch("Start", 14)
        for (name, upscaling) in [("scharf", Upscaling.sharp), ("aus", .off), ("bis 1080p", .fullHD), ("wieder scharf", .sharp)] {
            Self.say("STELLE UM: \(name)")
            // So wie im Menü: Es verdeckt den Film ganz, und der Tipp wartet nicht, bis alles neu geladen ist.
            showsMenu = true
            try? await Task.sleep(for: .seconds(2))
            Task { await playback.setUpscaling(upscaling) }
            try? await Task.sleep(for: .seconds(5))
            Self.say("Im Menü: \(playback.engine.playbackPhase), Bild \(playback.engine.hasFirstFrameReadyForDisplay)")
            showsMenu = false
            await watch(name, 16)
        }
        // Der Film kommt nach dem Umstellen nicht in Gang. Dann muss die App von selbst zurückgehen.
        await playback.setUpscaling(.off)
        await watch("wieder aus", 8)
        Self.say("STELLE UM: scharf, aber es hängt")
        _ = try? await URLSession.shared.data(from: Self.server!.appending(path: "haengen").appending(queryItems: [URLQueryItem(name: "sekunden", value: "17")]))
        Task { await playback.setUpscaling(.sharp) }
        await watch("Hänger", 32)
        Self.say("\(playback.upscaling == .off && playback.upscalingProblem != nil ? "OK" : "FEHLER") Von selbst zurück: \(playback.upscalingProblem ?? "nein")")
        playback.skip(20)
        await watch("gesprungen", 10)
        Self.say("PROBE ENDE")
    }

    /// Läuft der Film am Ende dieser Zeit und kommt er voran?
    private func watch(_ name: String, _ seconds: Int) async {
        guard let playback = app.playback else { return }
        let engine = playback.engine
        var before = 0.0
        for second in 1 ... seconds {
            try? await Task.sleep(for: .seconds(1))
            if second == seconds - 4 { before = engine.clock.currentTime }
            let time = String(format: "%.1f", engine.clock.currentTime)
            Self.say("\(name) \(second)s: \(engine.playbackPhase) bei \(time), Bild \(engine.hasFirstFrameReadyForDisplay), Weg \(engine.playbackBackend), Stufe \(engine.activeUpscale.map { "\($0.scaler) \($0.disabledReason ?? "läuft")" } ?? "keine")")
        }
        let moved = engine.clock.currentTime - before
        let runs = engine.playbackPhase == .playing && engine.hasFirstFrameReadyForDisplay && moved > 2
        Self.say("\(runs ? "OK" : "FEHLER") Film läuft nach „\(name)“ (\(String(format: "%.1f", moved)) s in den letzten vier Sekunden\(playback.failure.map { ", " + $0 } ?? ""))")
    }

    nonisolated private static func say(_ text: String) {
        print(text)
        fflush(stdout)
    }
}
#endif
