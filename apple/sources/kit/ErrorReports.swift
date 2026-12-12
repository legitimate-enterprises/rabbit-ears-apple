import Foundation
import OpenAPIRuntime
import RabbitEarsAPI
import Synchronization

/// reportClientErrors' entries as the device makes them, their text as it
/// is: the server scrubs and cuts it.
enum ErrorReports {
    /// The app's M.m.N, as every request's X-Client-Version says it.
    static let appVersion = DeviceHeaders.appVersion

    /// The platform and its version, as "iOS 27.1".
    static let osVersion: String = {
        #if os(macOS)
            let platform = "macOS"
        #elseif os(tvOS)
            let platform = "tvOS"
        #else
            let platform = "iOS"
        #endif
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return "\(platform) \(version.majorVersion).\(version.minorVersion)\(patch)"
    }()

    typealias Entry = Components.Schemas.ClientError

    /// The last 10 errors this device reported this launch, newest first, for Troubleshooting.
    static let recent = Mutex<[Entry]>([])

    static func entry(at: Date, message: String, context: String, detail: String? = nil) -> Entry {
        .init(
            id: UID.new(), at: at,
            message: message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unknown error." : message,
            context: context.isEmpty ? "app" : context, detail: detail?.isEmpty == false ? detail : nil)
    }
}

/// Queues, for reportClientErrors, the errors a signed-in session meets
/// that an admin should see: each context and message once a session, and
/// at most `hourlyLimit` in any hour, well under the server's 100 a device.
/// Until the session has a replica to queue in and a profile to act as,
/// they wait in memory.
final class ErrorReporter: Sendable {
    static let hourlyLimit = 50
    /// reportClientErrors' entries maxItems.
    static let batchLimit = 25

    private struct Open {
        weak var reporter: ErrorReporter?
    }

    /// The signed-in session's; none before sign-in, when nothing is held.
    private static let current = Mutex(Open())

    private struct State {
        var seen: Set<String> = []
        var recent: [Date] = []
        var held: [ErrorReports.Entry] = []
    }

    private let queue: ActionQueue
    private let replica: Replica
    private let acting: @MainActor @Sendable () -> UID?
    private let now: @Sendable () -> Date
    private let state = Mutex(State())

    init(
        queue: ActionQueue, replica: Replica, acting: @escaping @MainActor @Sendable () -> UID?,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.queue = queue
        self.replica = replica
        self.acting = acting
        self.now = now
    }

    /// Makes this the reporter `report` and `AppError.from` reach.
    func open() { Self.current.withLock { $0.reporter = self } }

    func close() { Self.current.withLock { if $0.reporter === self { $0.reporter = nil } } }

    /// To the open session's reporter; nothing when signed out.
    static func report(_ message: String, context: String, detail: String? = nil) {
        current.withLock { $0.reporter }?.report(message, context: context, detail: detail)
    }

    /// A failure to decode a response the server gave, which shows the API
    /// drifting from this build, under its operation. False for any other error.
    @discardableResult
    static func reportUndecoded(_ error: any Error, at site: String) -> Bool {
        guard let failure = error as? ClientError, let response = failure.response, APIError.from(error) == nil
        else { return false }
        report(
            String(describing: failure.underlyingError), context: failure.operationID,
            detail: "HTTP \(response.status.code) at \(site)")
        return true
    }

    func report(_ message: String, context: String, detail: String? = nil) {
        let at = now()
        let entry = ErrorReports.entry(at: at, message: message, context: context, detail: detail)
        let taken = state.withLock { state in
            let key = entry.context + "\n" + entry.message
            state.recent.removeAll { at.timeIntervalSince($0) >= 3600 }
            guard state.recent.count < Self.hourlyLimit, state.seen.insert(key).inserted else { return false }
            state.recent.append(at)
            state.held.append(entry)
            return true
        }
        guard taken else { return }
        ErrorReports.recent.withLock { $0 = Array(([entry] + $0).prefix(10)) }
        Task { await send() }
    }

    /// Queues what is held once there is a replica and a profile to act as.
    func send() async {
        guard state.withLock({ !$0.held.isEmpty }), !replica.isEmpty, let profile = await acting() else { return }
        let held = state.withLock { state in
            defer { state.held = [] }
            return state.held
        }
        for start in stride(from: 0, to: held.count, by: Self.batchLimit) {
            try? await queue.reportClientErrors(
                Array(held[start..<min(start + Self.batchLimit, held.count)]), as: profile)
        }
    }
}

extension ActionQueue {
    static let reportOperation = "reportClientErrors"

    /// reportClientErrors: writes no replica row. A rejection drops it unheard.
    func reportClientErrors(_ entries: [ErrorReports.Entry], as profileId: UID) async throws {
        try await act(
            as: profileId, touching: [],
            call: { client, _ in
                _ = try await client.reportClientErrors(
                    body: .json(
                        .init(
                            appVersion: ErrorReports.appVersion, osVersion: ErrorReports.osVersion, entries: entries)))
            },
            apply: { _, _ in })
    }
}
