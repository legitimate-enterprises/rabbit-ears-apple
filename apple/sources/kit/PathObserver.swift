import Network

/// The network path's facts, told on the main actor each time they change, until this is released.
final class PathObserver: Sendable {
    private let monitor = NWPathMonitor()

    init(_ changed: @escaping @MainActor (PathFacts) -> Void) {
        monitor.pathUpdateHandler = { path in
            let facts = PathFacts(
                expensive: path.isExpensive, constrained: path.isConstrained, vpn: path.usesInterfaceType(.other))
            Task { @MainActor in changed(facts) }
        }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }
}
