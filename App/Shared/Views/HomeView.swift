import JellyfinKit
import SwiftUI
import TrackerKit

struct HomeView: View {
    let client: JellyfinClient

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var rows: [Shelf]?
    @State private var isComplete = false
    @State private var failure: String?
    @State private var showsMascotDesign = false

    /// Oben steht, was bei Trakt, Simkl oder WeTrakr angefangen ist, falls eingeschaltet.
    private var shelves: [Shelf] { app.resume.arranged(rows ?? []) }

    private struct ResumeState: Hashable {
        let version: Int
        let services: [TrackerService]
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                #if os(iOS)
                MascotCorner(size: 88) { showsMascotDesign = true }.padding(.horizontal).padding(.bottom, -16)
                CategoryTiles()
                #endif
                ForEach(shelves) { ShelfRow(client: client, shelf: $0) }
                if rows != nil, !isComplete {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.vertical)
            #if os(tvOS)
            // Ganz links steht der Knopf der Leiste, aufgeklappt reicht sie bis hierher. Daneben ist noch Platz, so rücken die Filme nicht nach unten.
            .overlay(alignment: .topLeading) { MascotCorner(size: 130).offset(x: 320, y: -128) }
            #endif
        }
        .themedPage()
        .overlay {
            if let failure, rows == nil {
                FailureView(message: failure) { Task { await load() } }
            } else if rows == nil {
                BusyMascot()
            } else if isComplete, shelves.isEmpty {
                MascotMessage(title: theme.style.spec.words.empty, message: "Auf dem Server gibt es noch keine Filme oder Serien.")
            }
        }
        .task(id: app.libraryVersion) { await load() }
        .task(id: ResumeState(version: app.libraryVersion, services: app.resume.services)) {
            await app.resume.load(client, version: app.libraryVersion)
        }
        #if os(iOS)
        .navigationDestination(isPresented: $showsMascotDesign) { MascotDesignView() }
        .refreshable {
            await load()
            await app.resume.load(client, version: app.libraryVersion, isForced: true)
        }
        #endif
    }

    private var cacheKey: String { client.cacheKey("start") }

    private func load() async {
        failure = nil
        // Die Seite vom letzten Mal steht sofort da. Im Hintergrund holt die App den neuen Stand.
        if rows == nil, let saved: [Shelf] = await DiskCache.load(cacheKey), rows == nil {
            rows = saved
            isComplete = true
        }
        do {
            async let resume = client.resumeItems()
            async let nextUp = client.nextUp()
            let libraries = try await client.libraries().filter(\.isVideoLibrary)
            let top = [
                Shelf(id: "resume", kind: .resume, items: try await resume, isWide: true),
                Shelf(id: "nextUp", kind: .nextUp, items: try await nextUp, isWide: true),
            ].filter { !$0.items.isEmpty }

            // Beim ersten Öffnen erscheint jede Reihe, sobald sie da ist. Beim Auffrischen bleibt die alte
            // Seite stehen, bis alles geladen ist, damit nichts springt.
            let isFirstLoad = rows == nil
            if isFirstLoad { rows = top }

            var loaded: [Int: Shelf] = [:]
            await withTaskGroup(of: (Int, Shelf).self) { group in
                for (index, library) in libraries.enumerated() {
                    group.addTask { [client] in (index, await Self.row(for: library, client: client)) }
                }
                for await (index, row) in group where !row.items.isEmpty {
                    loaded[index] = row
                    if isFirstLoad { rows = top + loaded.sorted { $0.key < $1.key }.map(\.value) }
                }
            }
            try Task.checkCancellation()
            let complete = top + loaded.sorted { $0.key < $1.key }.map(\.value)
            rows = complete
            isComplete = true
            DiskCache.save(complete, cacheKey)
        } catch {
            if !error.isCancellation { failure = error.localizedDescription }
        }
    }

    /// Mediatheken aus Plugins kennen oft kein „Neu hinzugefügt". Dann zeigt die Reihe ihre ersten Titel.
    private nonisolated static func row(for library: JellyfinItem, client: JellyfinClient) async -> Shelf {
        if let latest = try? await client.latest(in: library.id), !latest.isEmpty {
            return Shelf(id: library.id, kind: .latest(library.title), items: latest)
        }
        let titles = (try? await client.titles(in: library, limit: 20))?.items ?? []
        return Shelf(id: library.id, kind: .library(library.title), items: titles)
    }
}

extension JellyfinItem {
    /// Musik, Bücher und Live-TV zeigt die App nicht an. Gemischte Mediatheken haben keinen Typ.
    var isVideoLibrary: Bool {
        switch collectionType ?? "" {
        case "", "unknown", "movies", "tvshows", "homevideos", "musicvideos", "boxsets", "folders": true
        default: false
        }
    }
}
