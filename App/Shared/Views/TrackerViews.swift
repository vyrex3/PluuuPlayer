import JellyfinKit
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
    /// Am Fernseher für Dienste ohne Code: Das Handy meldet sich an und schickt es her.
    @State private var handover: Handover?
    #if os(tvOS)
    /// Seite dieses Apple TV im Heimnetz. Sie braucht auf dem Handy keine App.
    @State private var page: (address: String, code: String)?
    #endif
    @State private var showsPage = false
    @State private var hasCopied = false
    @State private var connection: Task<Void, Never>?
    @State private var failure: String?
    @State private var pasted = ""
    /// Am Apple TV bleibt die Auswahl neben dem QR-Code, wenn der gedrückte Knopf verschwindet. Sonst ginge die Leiste auf und verdeckte ihn.
    @FocusState private var isCancelSelected: Bool

    init(service: TrackerService) {
        self.service = service
        #if DEBUG
        if Demo.screen == .trackerCode {
            _code = State(initialValue: DeviceCode(deviceCode: "", userCode: "7F3K9Q2M", verificationURL: URL(string: "https://trakt.tv/activate")!, expiresIn: 600, interval: 5))
        }
        if Demo.screen == .trackerPhone { _handover = State(initialValue: Handover(service: service, deviceId: "demo", deviceName: "Wohnzimmer")) }
        #endif
    }

    var body: some View {
        Form {
            Section {
                if app.trackers.isConnected(service) {
                    connected
                } else if TrackerCenter.clientID(service) == nil {
                    Text("\(service.title) ist in dieser Version noch nicht freigeschaltet.")
                } else if let code {
                    waiting(for: code)
                } else if let handover {
                    #if os(tvOS)
                    waiting(for: handover)
                    #endif
                } else {
                    Button(action: signIn) {
                        Label("Bei \(service.title) anmelden", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .buttonStyle(.themedProminent)
                    .disabled(connection != nil)
                    .frame(maxWidth: .infinity)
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
            #if os(iOS)
            if service == .aniList, let page = TrackerCenter.aniListPage, !app.trackers.isConnected(service) { otherWay(page) }
            #endif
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

    #if os(iOS)
    /// Diese Anmeldung endet nicht in der App, sondern mit einem Text zum Kopieren. Sie geht auch, wenn der Rücksprung in die App nicht klappt.
    private func otherWay(_ page: URL) -> some View {
        Section {
            Link(destination: page) { Label("1. \(service.title) öffnen", systemImage: "safari.fill") }
            // Das Feld des Systems, denn in die Tastatur der App lässt sich nichts einsetzen.
            SecureField("2. Text einsetzen", text: $pasted)
            Button("3. Mit Text anmelden") {
                guard let text = SignInPage.token(in: pasted) else { return failure = "Das ist nicht der ganze Text. Kopiere alles, was \(service.title) anzeigt." }
                Task {
                    let token = TrackerToken(accessToken: text)
                    do {
                        if try await app.trackers.client(for: service).accepts(token) {
                            connection?.cancel()
                            (pasted, failure) = ("", nil)
                            app.trackers.connect(service, with: token)
                        } else { failure = "\(service.title) nimmt diesen Text nicht an. Kopiere ihn noch einmal ganz." }
                    } catch { failure = error.localizedDescription }
                }
            }
            .disabled(pasted.isEmpty)
        } header: { ListNote("Klappt das nicht?") } footer: {
            ListNote("Öffne \(service.title), erlaube „Pluuu Player TV“, kopiere den langen Text und setz ihn hier ein.")
        }
        .themedRows()
    }
    #endif

    #if os(tvOS)
    private func waiting(for code: DeviceCode) -> some View {
        HStack(spacing: 60) {
            QRCode(text: code.scanURL.absoluteString, label: "QR-Code zum Anmelden bei \(service.title)", size: 400)
            VStack(alignment: .leading, spacing: 18) {
                Text("Scanne den Code mit der Kamera deines Handys und bestätige dort die Anmeldung.").font(.headline)
                Text("Oder öffne \(code.shortAddress) und gib ein:")
                Text(code.userCode).font(.largeTitle.monospaced().weight(.black))
                waitingRow
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private func waiting(for handover: Handover) -> some View {
        HStack(spacing: 60) {
            QRCode(text: page.map { "http://\($0.address)/?code=\($0.code)&los=1" } ?? handover.link.absoluteString, label: "QR-Code zum Anmelden bei \(service.title)", size: 440)
            VStack(alignment: .leading, spacing: 18) {
                if let page {
                    Text("Scanne den Code mit der Kamera deines Handys. Handy und Apple TV müssen im selben WLAN sein.").font(.headline)
                    Text("Oder öffne am Handy \(page.address) und gib ein:")
                    Text(page.code).font(.largeTitle.monospaced().weight(.black))
                    waitingRow
                } else {
                    Text("Scanne den Code mit der Kamera deines Handys.").font(.headline)
                    Text("Es öffnet sich Pluuu Player auf dem Handy. Dort meldest du dich bei \(service.title) an, und der Apple TV übernimmt es.")
                    Text("Pluuu Player muss auf dem Handy installiert und am selben Jellyfin-Server angemeldet sein.").font(.callout).opacity(0.8)
                    if app.settings.values.allowsControl {
                        waitingRow
                    } else {
                        Text("Dafür müssen andere Geräte diesen Apple TV steuern dürfen.").font(.callout.bold())
                        Button("Erlauben") {
                            app.settings.values.allowsControl = true
                            app.openConnection()
                        }
                        .buttonStyle(.themedProminent)
                        cancelButton
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private var waitingRow: some View {
        HStack(spacing: 30) {
            ProgressView()
            Text("Warte auf deine Anmeldung …").font(.callout)
            cancelButton
        }
    }

    private var cancelButton: some View { Button("Abbrechen") { connection?.cancel() }.buttonStyle(.themed).focused($isCancelSelected).onAppear { isCancelSelected = true } }
    #else
    private func waiting(for code: DeviceCode) -> some View {
        VStack(spacing: 12) {
            Text("Falls die Seite nach einem Code fragt:")
            Text(code.userCode).font(.largeTitle.monospaced().weight(.black)).textSelection(.enabled)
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
            HStack {
                ProgressView()
                Text("Warte auf deine Anmeldung …").font(.callout)
            }
            Button("Anmeldeseite öffnen") { showsPage = true }.buttonStyle(.themedProminent)
            Button("Abbrechen") { connection?.cancel() }.buttonStyle(.themed)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
    #endif

    private func signIn() {
        guard connection == nil else { return }
        failure = nil
        connection = Task {
            do {
                if let token = try await token(from: app.trackers.client(for: service)) { app.trackers.connect(service, with: token) }
            } catch {
                if !Self.isCancellation(error) { failure = error.localizedDescription }
            }
            showsPage = false
            code = nil
            (handover, app.trackers.handover) = (nil, nil)
            connection = nil
        }
    }

    /// - Returns: nil, wenn die Anmeldung schon auf anderem Weg angekommen ist.
    private func token(from client: TrackerClient) async throws -> TrackerToken? {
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
        return try await webAuthenticationSession.signIn(to: client)
        #else
        let handover = Handover(service: service, deviceId: app.clientInfo.deviceId, deviceName: app.clientInfo.device)
        let server = await openPage(client, handover)
        defer {
            server?.stop()
            page = nil
        }
        (self.handover, app.trackers.handover) = (handover, handover)
        // Die Anmeldung kommt als Nachricht vom Handy, siehe `TrackerCenter.receive`.
        let end = Date.now.addingTimeInterval(900)
        while !app.trackers.isConnected(service) {
            guard Date.now < end else { throw TrackerError.expired }
            try await Task.sleep(for: .seconds(1))
        }
        return nil
        #endif
    }

    #if os(tvOS)
    /// Das Handy öffnet eine Seite dieses Apple TV. Dort meldet man sich beim Dienst an und setzt den Text ein, den er zeigt.
    private func openPage(_ client: TrackerClient, _ handover: Handover) async -> SignInServer? {
        let signIn = service == .aniList ? TrackerCenter.aniListPage?.absoluteString : nil
        let verifier = TrackerClient.makeVerifier(), state = UUID().uuidString, target = TrackerService.page
        let authorize = client.authorizationURL(verifier: verifier, state: state, returnTo: target).absoluteString
        let own = SignInPage(service: service.title, deviceName: app.clientInfo.device, authorize: authorize, signIn: signIn, appLink: handover.link.absoluteString) { [trackers = app.trackers, title = service.title, service] text in
            do {
                if service == .myAnimeList {
                    guard let answer = URL(string: "\(target)?\(text)") else { return "Die Antwort von \(title) ist unvollständig. Starte die Anmeldung am Apple TV neu." }
                    await trackers.connect(service, with: try await client.token(fromCallback: answer, verifier: verifier, state: state, returnTo: target))
                    return nil
                }
                let token = TrackerToken(accessToken: text)
                guard try await client.accepts(token) else { return "\(title) nimmt diesen Text nicht an. Kopiere ihn noch einmal ganz." }
                await trackers.connect(service, with: token)
                return nil
            } catch let error as TrackerError {
                return error.localizedDescription
            } catch {
                return "Der Apple TV erreicht \(title) gerade nicht."
            }
        }
        guard let server = await SignInServer.start(own) else { return nil }
        page = (server.address, own.code)
        return server
    }
    #endif

    private static func isCancellation(_ error: Error) -> Bool {
        #if os(iOS)
        if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return true }
        #endif
        return error.isCancellation
    }
}

#if os(iOS)
extension WebAuthenticationSession {
    /// Für Dienste, die nach der Anmeldung selbst zur App zurückkehren.
    @MainActor
    func signIn(to client: TrackerClient) async throws -> TrackerToken {
        let verifier = TrackerClient.makeVerifier(), state = UUID().uuidString
        let callback = try await authenticate(using: client.authorizationURL(verifier: verifier, state: state), callbackURLScheme: TrackerService.callbackScheme)
        return try await client.token(fromCallback: callback, verifier: verifier, state: state)
    }
}

/// Erscheint auf dem Handy, nachdem die Kamera den QR-Code eines Fernsehers gelesen hat.
struct HandoverSheet: View {
    let handover: Handover

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var isWorking = false
    @State private var isDone = false
    @State private var failure: String?

    private var service: String { handover.service.title }
    /// Dieses Handy ist schon angemeldet und kann das weitergeben.
    private var isKnown: Bool { handover.service.sharesSignIn && app.trackers.isConnected(handover.service) }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "tv.fill").font(.system(size: 60, weight: .black)).contentTransition(.symbolEffect(.replace))
            Text(isDone ? "Fertig" : "Am Fernseher anmelden").font(.system(.title, weight: .black)).themedLettering()
            Text(isDone ? "„\(handover.deviceName)“ ist jetzt bei \(service) angemeldet."
                : isKnown ? "Deine Anmeldung bei \(service) von diesem Handy auf „\(handover.deviceName)“ übernehmen?"
                : "Melde dich hier bei \(service) an. „\(handover.deviceName)“ übernimmt es dann.")
            if let failure { Label(failure, systemImage: "exclamationmark.triangle.fill").font(.callout.bold()) }
            if isDone {
                Button("Schließen") { dismiss() }.buttonStyle(.themedProminent)
            } else if app.client == nil {
                Text("Melde dich dafür zuerst in dieser App bei deinem Jellyfin-Server an.").font(.callout.bold())
            } else {
                Button(isKnown ? "Übernehmen" : "Bei \(service) anmelden", action: send).buttonStyle(.themedProminent).disabled(isWorking)
                if isWorking { ProgressView() }
                Button("Abbrechen") { dismiss() }.buttonStyle(.themed)
            }
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themedPage()
        .presentationDetents([.medium, .large])
    }

    private func send() {
        guard let client = app.client else { return }
        (isWorking, failure) = (true, nil)
        Task {
            do {
                let service = handover.service
                var token: TrackerToken?
                if !service.sharesSignIn || !app.trackers.isConnected(service) { token = try await webAuthenticationSession.signIn(to: app.trackers.client(for: service)) }
                if service.sharesSignIn {
                    if let token { app.trackers.connect(service, with: token) }
                    token = try await app.trackers.token(for: service)
                }
                guard let token else { throw TrackerError.signedOut }
                guard let device = try await client.devices().first(where: { $0.deviceId == handover.deviceId }) else {
                    throw PartyError("Der Fernseher ist gerade nicht erreichbar. Er muss am selben Jellyfin-Server angemeldet sein und den Code noch zeigen.")
                }
                try await client.command(device, "DisplayMessage", ["Header": Handover.header, "Text": try handover.seal(token), "TimeoutMs": "1000"])
                isDone = true
            } catch {
                if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin, !error.isCancellation { failure = error.localizedDescription }
            }
            isWorking = false
        }
    }
}
#endif

#if os(iOS)
/// Safari innerhalb der App. Bereits gespeicherte Passwörter lassen sich dort wie gewohnt einsetzen.
private struct WebPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context _: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}
#endif
