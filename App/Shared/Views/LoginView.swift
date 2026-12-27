import JellyfinKit
import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var app

    @State private var address = ""
    @State private var server: Server?
    @State private var userName = ""
    @State private var password = ""
    @State private var quickConnectCode: String?
    @State private var failure: String?
    @State private var isWorking = false

    private struct Server {
        let client: JellyfinClient
        let name: String
        let offersQuickConnect: Bool
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 6) {
                        Image("Mascot").resizable().scaledToFit().frame(height: 150).accessibilityHidden(true)
                        Text("Pluuu Player")
                            .font(.system(.largeTitle, design: .rounded, weight: .black))
                            .comicLettering()
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                if let server {
                    signInSections(server)
                } else {
                    serverSection
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle.fill") }.comicRows()
                }
            }
            .disabled(isWorking)
            .overlay { if isWorking { ProgressView().controlSize(.large) } }
            .comicPage()
        }
        .task(id: server?.client.baseURL) { await runQuickConnect() }
    }

    private var serverSection: some View {
        Section {
            TextField("Adresse, z. B. 192.168.1.5:8096", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(connect)
            Button("Verbinden", action: connect).disabled(address.isEmpty)
        } header: {
            Text("Jellyfin-Server")
        }
        .comicRows()
    }

    @ViewBuilder
    private func signInSections(_ server: Server) -> some View {
        Section {
            LabeledContent("Server", value: server.name)
            LabeledContent("Adresse", value: server.client.baseURL.absoluteString)
            Button("Anderer Server") {
                self.server = nil
                quickConnectCode = nil
                failure = nil
            }
        } footer: {
            if server.client.baseURL.scheme == "http" {
                Text("Die Verbindung ist unverschlüsselt. Im eigenen Heimnetz ist das üblich, unterwegs solltest du HTTPS verwenden.")
            }
        }
        .comicRows()
        if server.offersQuickConnect {
            Section {
                if let quickConnectCode {
                    Text(quickConnectCode)
                        .font(.system(.largeTitle, design: .monospaced).bold())
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(quickConnectCode.map(String.init).joined(separator: " "))
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text("Quick Connect")
            } footer: {
                Text("Gib den Code in Jellyfin auf einem angemeldeten Gerät unter Quick Connect ein.")
            }
            .comicRows()
        }
        Section("Mit Passwort") {
            TextField("Benutzername", text: $userName)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Passwort", text: $password)
                .textContentType(.password)
                .onSubmit { signIn(server) }
            Button("Anmelden") { signIn(server) }.disabled(userName.isEmpty)
        }
        .comicRows()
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
        while !Task.isCancelled {
            do {
                let request = try await server.client.startQuickConnect()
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
