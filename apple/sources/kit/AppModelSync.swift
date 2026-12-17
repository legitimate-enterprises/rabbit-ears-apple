import Foundation
import OpenAPIRuntime
import RabbitEarsAPI

/// The replica of the signed-in server, the queue of this device's actions
/// on it and the engine that keeps it in step, from sign-in to sign-out.
@MainActor
public final class SyncSession {
    public let replica: Replica
    public let queue: ActionQueue
    public let engine: SyncEngine
    /// Where the errors met while signed in go, for the server's Logs.
    let reporter: ErrorReporter
    /// The replica kept lacked what this build reads and was dropped at open.
    let outdated: Bool
    /// The launch a failed library update holds, for `retryLibraryUpdate`.
    var heldLaunch: (endpoint: ServerEndpoint, client: Client)?
    private let live: LiveFeed
    private var following: Task<Void, Never>?
    private var followers = 0
    private var pump: Task<Void, Never>?
    private var toldUnsupported = false

    /// The longest a sign-out waits for the queue to reach the server.
    static let lastFlush = Duration.seconds(3)

    private struct Unsent: Error {}

    /// What `directory` keeps, opened and checked.
    struct Opened: Sendable {
        let replica: Replica
        /// Why it did not open, for the server's Logs.
        let unopened: String?
        let outdated: Bool

        /// Off the main actor, which draws the splash while the checks read both files whole.
        static func opening(_ directory: URL) async -> Opened {
            // At the launch's own priority: it waits on this.
            await Task.detached(priority: .userInitiated) {
                let replica = Replica(directory: directory)
                var unopened: String?
                // One that does not open stays empty, and every read finds nothing until a snapshot.
                do { try replica.open() } catch { unopened = String(describing: error) }
                return Opened(
                    replica: replica, unopened: unopened ?? replica.unopened, outdated: replica.dropOutdated())
            }.value
        }
    }

    /// Catches up off the way in. Each commit to the replica moves `live`'s count for it.
    init(
        _ opened: Opened, endpoint: ServerEndpoint, token: String, transport: (any ClientTransport)?, live: LiveFeed,
        acting: @escaping @MainActor @Sendable () -> UID?, signOut: @escaping @MainActor () async -> Void
    ) {
        let (replica, unopened) = (opened.replica, opened.unopened)
        outdated = opened.outdated
        let wakes = Wakes()
        let queue = ActionQueue(
            replica: replica, client: endpoint.client(token: token, transport: transport),
            notice: { operation, code in
                if let code, Self.clientBugs.contains(code) {
                    ErrorReporter.report("\(operation) was rejected as \(code)", context: "sync.replay")
                }
                Task { @MainActor in live.say(Self.rejected(operation)) }
            },
            afterFlush: { Task { @MainActor in wakes.engine?.wake() } })
        let reporter = ErrorReporter(queue: queue, replica: replica, acting: acting)
        reporter.open()
        if let unopened { reporter.report("The replica failed to open.", context: "launch.replica", detail: unopened) }
        self.reporter = reporter
        engine = SyncEngine(
            replica: replica, endpoint: endpoint, token: token, transport: transport,
            flush: {
                // No replica yet to send against: the snapshot comes first.
                guard !replica.isEmpty else { return }
                switch await queue.flush() {
                case .done: return
                // The engine signs out on it, as on a refused read.
                case .refused(let error): throw error
                case .offline: throw Unsent()
                // The pass goes on to read the server's ranges, which stop it and say whose version is behind.
                case .unsupported: return
                }
            }, signOut: signOut)
        wakes.engine = engine
        self.replica = replica
        self.queue = queue
        self.live = live
        pump = Task {
            for await change in replica.changes {
                live.changed(change, heardBy: replica.viewer)
                await reporter.send()
            }
        }
        if replica.lostActions { live.say("Some changes made offline were lost.") }
        Task { [engine] in
            try? await engine.catchUp()
            self.check()
        }
    }

    /// Starts the one sync loop for the first view following; `unfollow` ends it with the last.
    func follow() {
        followers += 1
        guard following == nil else { return }
        following = Task {
            await engine.follow()
            check()
            // Refused or unsupported: the next view to follow tries again.
            if !Task.isCancelled { following = nil }
        }
    }

    func unfollow() {
        followers -= 1
        guard followers == 0 else { return }
        following?.cancel()
        following = nil
    }

    /// Stops syncing and closes the replica, keeping its files for the next
    /// session. `wipe`, for a replica no longer this device's, first gives
    /// the queue `lastFlush` to reach the server unless not to `flush`, then
    /// deletes the replica and whatever is still unsent.
    func end(wipe: Bool, flush: Bool = true) async {
        following?.cancel()
        following = nil
        pump?.cancel()
        reporter.close()
        guard wipe else { return replica.close() }
        if flush, !replica.isEmpty {
            let (done, finished) = AsyncStream.makeStream(of: Void.self)
            let flushing = Task { [queue] in
                _ = await queue.flush()
                finished.finish()
            }
            let limit = Task {
                try? await Task.sleep(for: Self.lastFlush)
                finished.finish()
            }
            for await _ in done {}
            flushing.cancel()
            limit.cancel()
        }
        try? replica.wipe()
    }

    private func check() {
        guard engine.unsupported, !toldUnsupported else { return }
        toldUnsupported = true
        live.say(
            engine.serverBehind
                ? "Update the Rabbit Ears server to keep this device in sync."
                : "Update Rabbit Ears to keep this device in sync.")
    }

    /// Replay rejection codes that mean this build sent what the server never takes.
    nonisolated static let clientBugs: Set<String> = ["not_replayable", "bad_request"]

    /// The line a user reads when the server refused one of their changes.
    static func rejected(_ operation: String) -> String {
        let named: [(String, String)] = [
            ("Share", "a playlist share"), ("Playlist", "a playlist"), ("Collection", "a collection"),
            ("Station", "a station"), ("WatchState", "watch progress"), ("Kids", "a kids’ content setting"),
            ("recordPlay", "a play"), ("Preferences", "profile settings"), ("llowItem", "an allow list"),
            ("Favorite", "a favorite"),
        ]
        return "Couldn’t save \(named.first { operation.contains($0.0) }?.1 ?? "a change")."
    }
}

extension AppModel {
    /// The client of a session, and its sync opened. A `fresh` sign-in, as
    /// to another server or household, starts from no replica.
    func connect(_ endpoint: ServerEndpoint, token: String, fresh: Bool) async -> Client {
        end(wipe: fresh)
        await ending?.value
        if fresh { try? Replica(directory: replicaDirectory).wipe() }
        sync = SyncSession(
            await .opening(replicaDirectory), endpoint: endpoint, token: token, transport: transport, live: live,
            acting: { [weak self] in self?.activeProfile?.id ?? self?.me?.account.id },
            signOut: { [weak self] in await self?.signOut() })
        let changes = live.changes()
        sections = Task { [weak self] in
            for await change in changes where change.group == .library {
                await self?.loadLibrarySections()
                await self?.downloads?.loadLibraries()
            }
        }
        let client = endpoint.client(token: token, transport: transport, offline: downloads) { [weak self] in
            self?.lockedOut()
        }
        let plays = sync.map { session in
            let queue = session.queue
            // A position is saved at the queue's own instant, which is the report's.
            return LocalPlays(
                progress: { profile, item, edition, positionMs, watched, _ in
                    try? await queue.putWatchState(
                        watched, positionMs: positionMs, edition: edition, item: item, as: profile)
                },
                finished: { profile, item, edition, at in
                    try? await queue.recordPlay(item: item, edition: edition, as: profile, at: at)
                })
        }
        downloads?.connect(client: client, endpoint: endpoint, token: token, replica: sync?.replica, plays: plays)
        return client
    }

    public enum LibraryUpdate: Equatable, Sendable {
        /// A snapshot is on its way in place of a replica this build cannot read.
        case updating
        /// The server can't be reached to send one; the launch waits for `retryLibraryUpdate`.
        case unreachable
    }

    /// A launch whose replica was dropped at open as outdated waits for its
    /// snapshot before any view reads the replica. A refusal, as a device
    /// locked at Who's watching, or a server that no longer syncs with this
    /// build lets it go on with no replica, as after a sign-in. False holds
    /// the launch while the server can't be reached.
    func updateLibrary(_ endpoint: ServerEndpoint, _ client: Client) async -> Bool {
        guard let sync, sync.outdated, sync.replica.isEmpty else { return true }
        libraryUpdate = .updating
        launching.begin(.updating)
        do {
            try await sync.engine.catchUp()
        } catch let error where sync.replica.isEmpty && (APIError.from(error).map { $0.status >= 500 } ?? true) {
            libraryUpdate = .unreachable
            sync.heldLaunch = (endpoint, client)
            return false
        } catch {}
        libraryUpdate = nil
        return true
    }

    /// Tries the update a launch is held on again, then goes on with the launch.
    public func retryLibraryUpdate() async {
        guard let held = sync?.heldLaunch else { return }
        sync?.heldLaunch = nil
        libraryUpdate = nil
        await launch(held.endpoint, held.client)
    }

    /// Ends the open session, if any, in the background, as `SyncSession.end`.
    func end(wipe: Bool, flush: Bool = true) {
        guard let sync else { return }
        self.sync = nil
        libraryUpdate = nil
        sections?.cancel()
        let before = ending
        ending = Task {
            await before?.value
            await sync.end(wipe: wipe, flush: flush)
        }
    }

    /// The address the replica names for a key's art as the active profile is shown it.
    func artAddress(_ key: ArtKey) async -> String? {
        guard let profile = activeProfile?.id, let replica = sync?.replica else { return nil }
        return (try? await replica.read { try key.address(for: profile, $0) }) ?? nil
    }

    static func keptMe(_ endpoint: ServerEndpoint) -> String { "me \(endpoint.baseURL.absoluteString)" }

    static func keptHome(_ endpoint: ServerEndpoint, _ profile: UID) -> String {
        "home \(profile) \(endpoint.baseURL.absoluteString)"
    }
}

/// The engine the queue wakes after a flush, set once both exist.
@MainActor
private final class Wakes {
    weak var engine: SyncEngine?
}
