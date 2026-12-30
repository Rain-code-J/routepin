import Foundation
import Network

/// Checks only TCP reachability. Authentication is reported on real requests.
final class Probe {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "routepin.probe")
    private var done = false
    private let start = DispatchTime.now()
    private let result: (Int?) -> Void

    init(endpoint: Endpoint, result: @escaping (Int?) -> Void) {
        connection = directConnection(endpoint)
        self.result = result
    }

    func run() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                let elapsed = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                finish(max(1, Int(elapsed / 1_000_000)))
            case .failed, .cancelled: finish(nil)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.finish(nil) }
    }

    private func finish(_ latency: Int?) {
        guard !done else { return }
        done = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        result(latency)
    }
}
