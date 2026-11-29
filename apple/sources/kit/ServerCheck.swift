import Foundation
import Observation

/// The Server field before sign-in: what is typed, and what checking it found.
@MainActor
@Observable
public final class ServerCheck {
    public enum State: Equatable, Sendable {
        case idle, checking
        /// Only plain http answered, and this device has not been told to use it.
        case asking(ServerEndpoint)
        case found(ServerEndpoint)
        case failed(AppError)
    }

    /// An edit forgets the last check; a check that finds the server tidies this to its host.
    public var text = "" {
        didSet { if text != oldValue { state = .idle } }
    }
    public private(set) var state = State.idle

    public init() {}

    /// The server to sign in at, once it is found and any plain http agreed to.
    public var server: ServerEndpoint? {
        if case .found(let server) = state { server } else { nil }
    }

    public var asking: ServerEndpoint? {
        if case .asking(let server) = state { server } else { nil }
    }

    /// Whether the failure is one Try again can fix: nothing in the address is wrong.
    public var retryable: Bool {
        if case .failed(.notAnswering) = state { true } else { false }
    }

    /// Checks what is typed, unless it is empty or already checked. An edit
    /// made meanwhile drops the answer, and a cancelled check leaves the
    /// address unchecked.
    public func run(with app: AppModel) async {
        guard state == .idle, !text.isEmpty else { return }
        let asked = text
        state = .checking
        do {
            let server = try await app.check(asked)
            guard text == asked else { return }
            text = server.display
            state = app.needsOptIn(server) ? .asking(server) : .found(server)
        } catch {
            guard text == asked else { return }
            state = Task.isCancelled ? .idle : .failed(AppError.from(error))
        }
    }

    /// Try again, after a failure.
    public func retry(with app: AppModel) async {
        state = .idle
        await run(with: app)
    }

    /// The person's yes to plain http, which this device remembers for the server.
    public func connectUnencrypted(with app: AppModel) {
        guard let asking else { return }
        app.connectUnencrypted(to: asking)
        state = .found(asking)
    }

    /// The person's no: the address stays, unchecked.
    public func decline() {
        if asking != nil { state = .idle }
    }
}
