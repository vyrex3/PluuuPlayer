import Foundation
import Network
import TrackerKit

/// Stellt die Anmeldeseite im Heimnetz bereit, solange der QR-Code zu sehen ist. Das Handy öffnet sie im Browser.
final class SignInServer {
    /// Adresse zum Eintippen, zum Beispiel „192.168.1.20:8765“.
    let address: String
    private let listener: NWListener

    private init(address: String, listener: NWListener) {
        self.address = address
        self.listener = listener
    }

    /// - Returns: nil ohne Heimnetz.
    static func start(_ page: SignInPage) async -> SignInServer? {
        guard let host = localAddress() else { return nil }
        // Ist der gewohnte Anschluss belegt, tut es jeder andere.
        for port in [NWEndpoint.Port(integerLiteral: 8765), .any] {
            if let (listener, number) = await open(port, page) {
                await page.opened(at: "\(host):\(number)")
                return SignInServer(address: "\(host):\(number)", listener: listener)
            }
        }
        return nil
    }

    func stop() { listener.cancel() }

    private static func open(_ port: NWEndpoint.Port, _ page: SignInPage) async -> (NWListener, UInt16)? {
        guard let listener = try? NWListener(using: .tcp, on: port) else { return nil }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            receive(connection, Data(), page)
            // Wer nichts schickt, hält keine Leitung offen.
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { connection.cancel() }
        }
        let states = AsyncStream<NWListener.State> { stream in
            listener.stateUpdateHandler = { stream.yield($0) }
        }
        listener.start(queue: .global())
        for await state in states {
            switch state {
            case .ready: return listener.port.map { (listener, $0.rawValue) }
            case .failed, .cancelled: return nil
            default: continue
            }
        }
        return nil
    }

    private static func receive(_ connection: NWConnection, _ known: Data, _ page: SignInPage) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, isEnd, error in
            let all = known + (data ?? Data())
            guard error == nil, !all.isEmpty else { return connection.cancel() }
            guard SignInPage.isComplete(all) || isEnd else { return receive(connection, all, page) }
            Task {
                let answer = await page.respond(to: all)
                connection.send(content: answer, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    /// Adresse dieses Geräts im Heimnetz.
    private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [String: String] = [:]
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found[String(cString: entry.pointee.ifa_name)] = String(cString: host)
        }
        return found.filter { $0.key.hasPrefix("en") && !$0.value.hasPrefix("169.254") }.min { $0.key < $1.key }?.value
    }
}
