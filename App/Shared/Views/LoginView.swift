import JellyfinKit
import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    @State private var address = ""
    @State private var server: Server?
    @State private var userName = ""
    @State private var password = ""
    @State private var quickConnectCode: String?
    @State private var failure: String?
    /// Warum es gerade keinen Code gibt. Die App versucht es trotzdem weiter.
    @State private var quickConnectFailure: String?
    @State private var isWorking = false
    @State private var accounts = SessionStore.accounts

    private struct Server {
        let client: JellyfinClient
        let name: String
        let offersQuickConnect: Bool
    }

    init() {}

    #if DEBUG
    /// Beispiel für Bilder: Der Server ist gefunden, und der Code steht da.
    init(demo client: JellyfinClient) {
        _server = State(initialValue: Server(client: client, name: "Wohnzimmer", offersQuickConnect: true))
        _quickConnectCode = State(initialValue: "482913")
    }
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 6) {
                        MascotView().frame(height: 150)
                        Text("Pluuu Player")
                            .font(.system(.largeTitle, weight: .black))
                            .themedLettering()
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                if let server {
                    signInSections(server)
                } else {
                    if !accounts.isEmpty { accountSection }
                    serverSection
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle.fill") }.themedRows()
                }
            }
            .disabled(isWorking)
            .overlay { if isWorking { ProgressView().controlSize(.large) } }
            .themedPage()
        }
        .task(id: server?.client.baseURL) { await runQuickConnect() }
        .onAppear { if let notice = app.takeLoginNotice() { failure = notice } }
    }

    /// Konten, die schon einmal angemeldet waren. Ein Tipp genügt.
    private var accountSection: some View {
        Section {
            ForEach(accounts) { account in
                Button { app.use(account) } label: { Label("\(account.credentials.userName) · \(account.serverName)", systemImage: "person.fill") }
                    .contextMenu {
                        Button("Vergessen", systemImage: "trash", role: .destructive) {
                            SessionStore.forget(account)
                            accounts = SessionStore.accounts
                        }
                    }
            }
        } header: {
            ListNote("Gemerkte Konten")
        } footer: {
            ListNote("Halte ein Konto gedrückt, um es zu vergessen.")
        }
        .themedRows()
    }

    private var serverSection: some View {
        Section {
            AppTextField("Adresse", text: $address, prompt: prompt("Adresse, z. B. 192.168.1.5:8096"), submit: connect)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Verbinden", action: connect)
                .buttonStyle(.themedProminent)
                .disabled(address.isEmpty)
                .frame(maxWidth: .infinity)
        } header: {
            ListNote("Jellyfin-Server")
        }
        .themedRows()
    }

    @ViewBuilder
    private func signInSections(_ server: Server) -> some View {
        Section {
            LabeledContent("Server", value: server.name)
            LabeledContent("Adresse", value: server.client.baseURL.absoluteString)
            Button("Anderer Server") {
                self.server = nil
                quickConnectCode = nil
                quickConnectFailure = nil
                failure = nil
            }
        } footer: {
            if server.client.baseURL.scheme == "http" {
                ListNote("Die Verbindung ist unverschlüsselt. Im eigenen Heimnetz ist das üblich, unterwegs solltest du HTTPS verwenden.")
            }
        }
        .themedRows()
        if server.offersQuickConnect {
            Section {
                if let quickConnectCode {
                    #if os(tvOS)
                    HStack(spacing: 50) {
                        if let page = server.client.quickConnectPage(code: quickConnectCode) { QRCode(text: page.absoluteString, label: "QR-Code zum Anmelden mit dem Handy") }
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Mit dem Handy anmelden").font(.headline)
                            Text("Scanne den Code mit der Kamera. Melde dich dort bei Jellyfin an und bestätige, dann geht es hier von selbst weiter.").font(.callout)
                            code(quickConnectCode)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    #else
                    code(quickConnectCode).frame(maxWidth: .infinity)
                    #endif
                } else if let quickConnectFailure {
                    Label(quickConnectFailure, systemImage: "exclamationmark.triangle.fill")
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                ListNote("Quick Connect")
            } footer: {
                #if os(tvOS)
                ListNote("Oder gib den Code in Jellyfin auf einem angemeldeten Gerät unter Quick Connect ein.")
                #else
                ListNote("Gib den Code in Jellyfin auf einem angemeldeten Gerät unter Quick Connect ein.")
                #endif
            }
            .themedRows()
        }
        Section(title: "Mit Passwort") {
            AppTextField("Benutzername", text: $userName, prompt: prompt("Benutzername"))
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            AppTextField("Passwort", text: $password, prompt: prompt("Passwort"), isSecret: true) { signIn(server) }
                .textContentType(.password)
            Button("Anmelden") { signIn(server) }
                .buttonStyle(.themedProminent)
                .disabled(userName.isEmpty)
                .frame(maxWidth: .infinity)
        }
        .themedRows()
    }

    private func code(_ code: String) -> some View {
        Text(code).font(.system(.largeTitle, design: .monospaced).bold()).accessibilityLabel(code.map(String.init).joined(separator: " "))
    }

    /// Die Standardfarbe für Hinweise ist auf farbigen Flächen kaum lesbar.
    private func prompt(_ text: String) -> Text {
        #if os(tvOS)
        // Das gewählte Feld ist dort immer hell, dazu passt nur die Systemfarbe.
        return Text(text)
        #else
        return Text(text).foregroundStyle(theme.palette.surface.text.opacity(0.65))
        #endif
    }

    private func connect() {
        run {
            let found = try await JellyfinClient.discover(address, info: app.clientInfo)
            server = Server(
                client: found.client,
                name: found.server.serverName ?? "Jellyfin",
                offersQuickConnect: await found.client.isQuickConnectEnabled()
            )
        }
    }

    private func signIn(_ server: Server) {
        run {
            let client = try await server.client.signIn(userName: userName, password: password)
            password = ""
            app.signedIn(client, serverName: server.name)
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        failure = nil
        isWorking = true
        Task {
            do { try await work() } catch { failure = error.localizedDescription }
            isWorking = false
        }
    }

    /// Fragt alle paar Sekunden, ob der Code bestätigt wurde. Läuft ein Code ab, holt es einen neuen.
    private func runQuickConnect() async {
        guard let server, server.offersQuickConnect else { return }
        #if DEBUG
        if Demo.screen != nil { return }
        #endif
        while !Task.isCancelled {
            do {
                let request: QuickConnectState
                do { request = try await server.client.startQuickConnect() } catch {
                    if !error.isCancellation { quickConnectFailure = "Der Server gibt gerade keinen Code heraus. \(error.localizedDescription)" }
                    throw error
                }
                quickConnectFailure = nil
                quickConnectCode = request.code
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(3))
                    guard try await server.client.quickConnectState(secret: request.secret).authenticated else { continue }
                    let client = try await server.client.signIn(quickConnectSecret: request.secret)
                    app.signedIn(client, serverName: server.name)
                    return
                }
            } catch {
                quickConnectCode = nil
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
