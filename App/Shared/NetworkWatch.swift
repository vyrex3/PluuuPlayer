import Network
import Observation

/// Weiß, ob das Gerät gerade über Mobilfunk oder den Hotspot eines Handys im Netz ist.
@MainActor
@Observable
final class NetworkWatch {
    private(set) var isMobile = false
    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let isMobile = path.status == .satisfied && path.isExpensive
            Task { @MainActor in if self?.isMobile != isMobile { self?.isMobile = isMobile } }
        }
        monitor.start(queue: .global(qos: .utility))
    }
}
