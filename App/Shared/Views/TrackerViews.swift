import SwiftUI
import TrackerKit
#if os(iOS)
import AuthenticationServices
import SafariServices
#endif

struct TrackersView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                ForEach(TrackerService.allCases) { service in
                    NavigationLink { TrackerView(service: service) } label: { row(service) }
                }
                NavigationLink { OmniphileView() } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Omniphile").font(.headline)
                            Spacer()
                            if app.trackers.isConnected(.trakt) { Image(systemName: "checkmark.circle.fill").accessibilityLabel("Verbunden") }
                        }
                        Text("Über Trakt").font(.caption.weight(.semibold)).opacity(0.75)
                    }
                }
            } footer: {
                ListNote("Was du hier schaust, landet automatisch in deinem Verlauf. Als gesehen zählt es ab 80 %.")
            }
            .themedRows()
        }
        .themedPage()
        .navigationTitle("Tracker")
    }

    private func row(_ service: TrackerService) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(service.title).font(.headline)
                Spacer()
                if app.trackers.isConnected(service) { Image(systemName: "checkmark.circle.fill").accessibilityLabel("Verbunden") }
            }
            Text(app.trackers.messages[service] ?? (TrackerCenter.clientID(service) == nil ? "Noch nicht freigeschaltet" : service.tracksOnlyAnime ? "Nur Anime" : "Filme, Serien und Anime"))
                .font(.caption.weight(.semibold)).opacity(0.75)
        }
    }
}

/// Omniphile nimmt nichts direkt von anderen Apps an. Der Weg dorthin führt über Trakt, das sich mit Omniphile in beide Richtungen abgleicht.
struct OmniphileView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                Text("Omniphile hat keine eigene Schnittstelle für andere Apps, gleicht sich aber kostenlos mit Trakt ab. So kommt alles, was du hier schaust, auch dort an.")
                if app.trackers.isConnected(.trakt) {
                    Label("1. Trakt ist hier angemeldet", systemImage: "checkmark.circle.fill")
                } else {
                    NavigationLink { TrackerView(service: .trakt) } label: { Label("1. Bei Trakt anmelden", systemImage: "person.crop.circle.badge.checkmark") }
                }
                Text("2. Verbinde dann in der App Omniphile in den Einstellungen dasselbe Trakt-Konto.")
                Text("Deine Liste „For Later“ aus Omniphile ist die Merkliste von Trakt. Du findest sie hier unter „Erkunden“.")
                #if os(iOS)
                Link(destination: URL(string: "https://apps.apple.com/app/id6758212570")!) { Label("Omniphile im App Store", systemImage: "arrow.up.right.square") }
                #endif
            } footer: {
                ListNote("Ein kostenloses Trakt-Konto lässt seit Juli 2026 wohl nur eine verbundene App zu. Für Pluuu Player und Omniphile zugleich brauchst du dann Trakt VIP.")
            }
            .themedRows()
        }
        .themedPage()
        .navigationTitle("Omniphile")
    }
}

/// Anmelden mit einem Tipp: Die Seite des Dienstes öffnet sich in der App und schließt sich danach von selbst.
struct TrackerView: View {
    let service: TrackerService

    @Environment(AppModel.self) private var app
    #if os(iOS)
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    #endif
    @State private var code: DeviceCode?
    @State private var showsPage = false
    @State private var hasCopied = false
    @State private var connection: Task<Void, Never>?
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                if app.trackers.isConnected(service) {
                    connected
                } else if TrackerCenter.clientID(service) == nil {
                    Text("\(service.title) ist in dieser Version noch nicht freigeschaltet.")
                } else if let code {
                    waiting(for: code)
                } else if service.usesDeviceCode || Self.hasBrowser {
                    Button(action: signIn) {
                        Label("Bei \(service.title) anmelden", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .buttonStyle(.themedProminent)
                    .disabled(connection != nil)
                    .frame(maxWidth: .infinity)
                } else {
                    Text("Melde dich auf dem iPhone oder iPad bei \(service.title) an.")
                }
            } footer: {
                ListNote(service.tracksOnlyAnime
                    ? "Gesehene Folgen von Anime werden automatisch in deiner Liste eingetragen."
                    : "Filme und Folgen werden beim Schauen automatisch eingetragen.")
            }
            .themedRows()
            if let failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle.fill") }.themedRows()
            }
        }
        .themedPage()
        .navigationTitle(service.title)
        .onDisappear { if !showsPage { connection?.cancel() } }
        #if os(iOS)
        .sheet(isPresented: $showsPage) {
            if let code { WebPage(url: code.verificationURL).ignoresSafeArea() }
        }
        #endif
    }

    @ViewBuilder
    private var connected: some View {
        Label("Angemeldet", systemImage: "checkmark.circle.fill")
        Toggle("Automatisch eintragen", isOn: Binding {
            app.trackers.account(service).isEnabled
        } set: {
            app.trackers.setEnabled($0, for: service)
        })
        if TrackerClient.keepsPosition(service) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Dort weiterschauen", isOn: Binding {
                    app.trackers.account(service).resumes == true
                } set: {
                    app.trackers.setResumes($0, for: service)
                })
                Text("Angefangenes von \(service.title) steht dann auf der Startseite ganz oben und geht an der gespeicherten Stelle weiter.")
                    .font(.caption.weight(.semibold)).opacity(0.75)
            }
        }
        if let message = app.trackers.messages[service] { Text(message).font(.callout) }
        Button("Abmelden", role: .destructive) { app.trackers.disconnect(service) }
    }

    private func waiting(for code: DeviceCode) -> some View {
        VStack(spacing: 12) {
            Text(Self.hasBrowser ? "Falls die Seite nach einem Code fragt:" : "Öffne \(code.verificationURL.absoluteString) und gib ein:")
            Text(code.userCode).font(.largeTitle.monospaced().weight(.black)).textSelectable()
            #if os(iOS)
            Button {
                UIPasteboard.general.string = code.userCode
                hasCopied = true
            } label: {
                Label(hasCopied ? "Kopiert" : "Code kopieren", systemImage: hasCopied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.themed)
            .task(id: hasCopied) {
                guard hasCopied else { return }
                try? await Task.sleep(for: .seconds(2))
                hasCopied = false
            }
            #endif
            HStack {
                ProgressView()
                Text("Warte auf deine Anmeldung …").font(.callout)
            }
            if Self.hasBrowser { Button("Anmeldeseite öffnen") { showsPage = true }.buttonStyle(.themedProminent) }
            Button("Abbrechen") { connection?.cancel() }.buttonStyle(.themed)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private static var hasBrowser: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    private func signIn() {
        guard connection == nil else { return }
        failure = nil
        connection = Task {
            do {
                let token = try await token(from: app.trackers.client(for: service))
                app.trackers.connect(service, with: token)
            } catch {
                if !Self.isCancellation(error) { failure = error.localizedDescription }
            }
            showsPage = false
            code = nil
            connection = nil
        }
    }

    private func token(from client: TrackerClient) async throws -> TrackerToken {
        if service.usesDeviceCode {
            let code = try await client.requestDeviceCode()
            self.code = code
            #if os(iOS)
            // Simkl füllt den Code selbst ein. Bei den anderen reicht Einsetzen.
            UIPasteboard.general.string = code.userCode
            showsPage = true
            #endif
            return try await client.waitForApproval(of: code)
        }
        #if os(iOS)
        let verifier = TrackerClient.makeVerifier()
        let state = UUID().uuidString
        let callback = try await webAuthenticationSession.authenticate(
            using: client.authorizationURL(verifier: verifier, state: state),
            callbackURLScheme: TrackerService.callbackScheme
        )
        return try await client.token(fromCallback: callback, verifier: verifier, state: state)
        #else
        throw TrackerError.signedOut
        #endif
    }

    private static func isCancellation(_ error: Error) -> Bool {
        #if os(iOS)
        if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return true }
        #endif
        return error.isCancellation
    }
}

private extension View {
    @ViewBuilder
    func textSelectable() -> some View {
        #if os(iOS)
        textSelection(.enabled)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// Safari innerhalb der App. Bereits gespeicherte Passwörter lassen sich dort wie gewohnt einsetzen.
private struct WebPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context _: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}
#endif
