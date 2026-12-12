import Foundation
import Observation
import RabbitEarsAPI
import SwiftUI

public typealias WatchTogether = Components.Schemas.WatchTogether
public typealias WatchTogetherMember = Components.Schemas.WatchTogetherMember
public typealias WatchTogetherHoldDevice = Components.Schemas.WatchTogetherHoldDevice

extension AppModel {
    /// Watch together on one title as the active profile, adult or kid: the
    /// server lists a kid only those on titles the kid may see.
    public func watchTogether(itemId: UID) -> WatchTogetherModel? {
        guard let client, let profile = activeProfile else { return nil }
        return WatchTogetherModel(client: client, profileId: profile.id, itemId: itemId)
    }
}

/// Watch together on one title, from its details screen through the player.
/// The server holds the shared state and answers each change at once to a
/// held poll; its answer always wins. Every play, pause and seek takes effect
/// at one instant on the server's clock, which this model estimates, and the
/// attached player follows it there. This device waits for everyone: a play
/// holds every player paused on one frame until each reports itself ready.
@MainActor
@Observable
public final class WatchTogetherModel {
    /// A playing player this far from the shared position seeks to it.
    public static let driftMs: Int64 = 500
    /// The same for a transcode, whose seek flushes its buffer and may restart the server's encoder, which
    /// drifts it further.
    public static let transcodeDriftMs: Int64 = 3000
    /// Quick answers sampled for the clock before polls are held.
    static let samples = 3
    /// A held poll answered unchanged after at least this long ran out its hold.
    static let heldAtLeast: TimeInterval = 1
    /// After a correcting seek, the player is left this long to buffer before the next.
    static let settle: TimeInterval = 3
    /// How long after the last screen showing it closes this device leaves, so a player rebuilt in place stays in.
    static let leaveGrace: Duration = .milliseconds(500)

    public let itemId: UID
    /// The one this device is a member of, in its lobby or started.
    public private(set) var current: WatchTogether?
    /// An open one on this title this device is not in, for Join.
    public private(set) var invite: WatchTogether?
    public private(set) var error: String?
    /// Set when it ends without this device leaving, as someone ending it
    /// for all: an open player closes, then says `notice` if there is one.
    public private(set) var ending: Ending?
    /// "Helga left", for a few seconds after members leave one that goes on.
    public private(set) var leftNotice: String?
    /// "Waiting for everyone": a row per device once a hold has lasted a second, each ticked for a moment
    /// once all are ready, as playback starts. Cleared at once when the start is cancelled.
    public internal(set) var waiting: [WatchTogetherHoldDevice]?
    /// Opens the player at a position. Called once when playing turns true
    /// while no player is attached, as for a member still on details.
    @ObservationIgnored public var onStart: ((Int64) -> Void)?
    /// The server's clock less this device's, in milliseconds.
    @ObservationIgnored public private(set) var offsetMs: Int64 = 0

    let client: Client
    let profileId: UID
    let now: () -> Date
    @ObservationIgnored weak var output: (any VideoOutput)?
    /// Asked at each correction: the stream in play changes when a plan entry fails.
    @ObservationIgnored private var transcoding: () -> Bool = { false }
    /// Told how far the player was from the shared position each time it is seeked there.
    @ObservationIgnored private var jumped: (Int64) -> Void = { _ in }
    /// The player is open and asks for its stream; it attaches once that loads.
    @ObservationIgnored var playerOpen = false
    @ObservationIgnored var heldSince: Date?
    @ObservationIgnored var waitingEnds: Date?
    /// The status last reported, and the hold it was for.
    @ObservationIgnored var reported: (hold: UID, status: Readiness)?
    @ObservationIgnored private var startRequested = false
    /// The screens in `run()`: details, the player, or both.
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var polling: Task<Void, Never>?
    /// Left by this viewer; the server may list one until it notices.
    @ObservationIgnored private var left: Set<UID> = []
    @ObservationIgnored private var bestRoundTrip = Int64.max
    /// The latest round trip of a request that was not held, reported so the
    /// server leads no further ahead than this device needs.
    @ObservationIgnored private var latestRoundTrip: Int?
    @ObservationIgnored private var sampled = 0
    /// The shared state's change still waiting for its instant.
    @ObservationIgnored private var due: Task<Void, Never>?
    @ObservationIgnored private var settledAt = Date.distantPast
    @ObservationIgnored private var leftNoticeEnds: Task<Void, Never>?

    public struct Ending: Equatable, Sendable {
        /// "Helga ended Watch Together", when another profile ended it for all.
        public let notice: String?
    }

    public init(client: Client, profileId: UID, itemId: UID, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.profileId = profileId
        self.itemId = itemId
        self.now = now
    }

    /// A member, alone or not: play, pause and seek go through this model.
    public var inSync: Bool { current != nil }

    /// A member of one nobody has played yet.
    public var inLobby: Bool { current?.started == false }

    /// The shared position at a moment on this device's clock: as of the
    /// latest change, run on from its instant while playing.
    public func sharedPositionMs(at date: Date) -> Int64 {
        guard let current else { return 0 }
        let since = serverMs(date) - current.effectiveAtMs
        return current.effectivePositionMs + (current.playing ? max(0, since) : 0)
    }

    /// Details and the player each call this for as long as they show; one
    /// loop polls while either does. Once the last closes, however it closes,
    /// this device leaves as `leave()` does.
    public func run() async {
        viewers += 1
        if polling == nil { polling = Task { await keepPolling() } }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        viewers -= 1
        guard viewers == 0 else { return }
        Task {
            try? await Task.sleep(for: Self.leaveGrace)
            guard viewers == 0 else { return }
            polling?.cancel()
            polling = nil
            await leave()
        }
    }

    /// Lists the title until this profile is in one, then samples the clock
    /// and holds a poll for each change while a second loop corrects drift.
    private func keepPolling() async {
        async let corrections: Void = correcting()
        async let holds: Void = holding()
        while !Task.isCancelled {
            if current == nil {
                await refresh()
                try? await Task.sleep(for: .seconds(5))
            } else if sampled < Self.samples {
                sampled += 1
                await poll()
            } else {
                let version = current?.version
                let began = now()
                let answered = await poll(held: true)
                // A hold that ran out is asked again at once: a change in the gap would be heard late. A
                // failure, or an answer that came back unchanged and quick, waits.
                if current?.version == version && !(answered && now().timeIntervalSince(began) >= Self.heldAtLeast) {
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        await corrections
        await holds
    }

    public func refresh() async {
        guard let page = try? await client.listWatchTogethers(query: .init(itemId: itemId)).ok.body.json else { return }
        let open = page.items.filter { $0.status != .ended && !left.contains($0.id) }
        if let mine = open.first(where: isMember) { receive(mine) }
        invite = current == nil ? open.first { !isMember($0) } : nil
    }

    public func open() async {
        await act { try await client.openWatchTogether(body: .json(.init(itemId: itemId))).created.body.json }
    }

    public func join() async {
        guard let invite else { return }
        await act {
            try await client.joinWatchTogether(path: .init(watchTogetherId: invite.id), query: .init(waits: true)).ok
                .body.json
        }
    }

    /// Takes this device out; the rest go on, and the last to leave ends it.
    /// A failed request still leaves, since the server drops a member that stops polling.
    public func leave() async { await leave(._self) }

    /// Ends it for every member, whose players close.
    public func endForAll() async { await leave(.everyone) }

    private func leave(_ scope: Operations.LeaveWatchTogether.Input.Query.ScopePayload) async {
        guard let id = current?.id else { return }
        left.insert(id)
        end()
        _ = try? await client.leaveWatchTogether(path: .init(watchTogetherId: id), query: .init(scope: scope))
            .noContent
    }

    /// A quick poll samples the clock; a held one waits for the next change.
    /// Returns whether the server answered.
    @discardableResult
    public func poll(held: Bool = false) async -> Bool {
        guard let id = current?.id else { return false }
        do {
            let sent = now()
            let next = try await client.getWatchTogether(
                path: .init(watchTogetherId: id),
                query: .init(after: held ? current?.version : nil, rttMs: latestRoundTrip, waits: true)
            ).ok.body.json
            if !held { clock(next, sent: sent) }
            receive(next)
            return true
        } catch {
            // Gone means ended; any other failure waits for the next poll.
            if APIError.from(error)?.status == 404, !left.contains(id) {
                end()
                ending = Ending(notice: nil)
            }
            return false
        }
    }

    /// The player this device shows; it is brought to the shared state at once.
    public func attach(
        _ output: any VideoOutput, transcoding: @escaping () -> Bool = { false },
        jumped: @escaping (Int64) -> Void = { _ in }
    ) {
        self.output = output
        self.transcoding = transcoding
        self.jumped = jumped
        if let current { follow(current) }
    }

    public func detach() {
        output = nil
        playerOpen = false
        due?.cancel()
    }

    /// Play together: every member starts at the shared position, each
    /// opening its player if it has none.
    public func playTogether() async { await send(playing: true, positionMs: sharedPositionMs(at: now())) }

    /// Plays for every member; this player waits for the instant they start at.
    public func play() async { await send(playing: true, positionMs: position) }

    /// Pauses here at once and for the others at the instant it takes effect.
    public func pause() async {
        let at = position
        output?.pause()
        await send(playing: false, positionMs: at)
    }

    /// During a hold it plays from there, which holds again.
    public func seek(toMs ms: Int64) async {
        output?.seek(toMs: ms)
        await send(playing: current?.playing == true || held, positionMs: ms)
    }

    private var position: Int64 { output?.positionMs ?? sharedPositionMs(at: now()) }

    private func send(playing: Bool, positionMs: Int64) async {
        guard let id = current?.id else { return }
        let sent = now()
        await act {
            let next = try await client.setWatchTogetherState(
                path: .init(watchTogetherId: id), query: .init(rttMs: latestRoundTrip, waits: true),
                body: .json(.init(playing: playing, positionMs: positionMs))
            ).ok.body.json
            clock(next, sent: sent)
            return next
        }
    }

    private func act(_ request: () async throws -> WatchTogether) async {
        do {
            receive(try await request())
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
    }

    /// Takes the server's clock as of the round trip's midpoint, from the
    /// quickest round trip yet.
    private func clock(_ answer: WatchTogether, sent: Date) {
        let back = now()
        let trip = milliseconds(since: sent, at: back)
        latestRoundTrip = Int(trip)
        guard trip < bestRoundTrip else { return }
        bestRoundTrip = trip
        offsetMs = answer.serverTimeMs - Int64((sent.timeIntervalSince1970 * 1000).rounded()) - trip / 2
    }

    private func serverMs(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) + offsetMs }

    /// An answer older than one already applied is dropped: polls and
    /// actions overlap, and `version` orders them. So is one for a Watch
    /// together this viewer left while the request was in flight.
    func receive(_ next: WatchTogether) {
        if left.contains(next.id) { return }
        if let current, current.id == next.id, next.version < current.version { return }
        guard next.status != .ended else {
            end()
            let notice = next.endedById == profileId ? nil : next.endedByName.map { "\($0) ended Watch Together" }
            ending = Ending(notice: notice)
            return
        }
        if let current, current.id == next.id { heardLeaving(from: current, to: next) }
        current = next
        invite = nil
        ending = nil
        heardHold(next)
        follow(next)
    }

    /// Members gone from one that goes on, named for a few seconds.
    private func heardLeaving(from before: WatchTogether, to after: WatchTogether) {
        let gone = before.members.filter { member in
            !isThisDevice(member)
                && !after.members.contains { $0.accountId == member.accountId && $0.joinedAt == member.joinedAt }
        }
        guard !gone.isEmpty else { return }
        leftNotice = "\(Self.names(gone.map(name))) left"
        leftNoticeEnds?.cancel()
        leftNoticeEnds = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.leftNotice = nil }
        }
    }

    /// Applies the state at its instant, or at once if that has passed. A hold opens the player as a play does.
    private func follow(_ state: WatchTogether) {
        if !state.playing && state.hold == nil { startRequested = false }
        guard let output else {
            if (state.playing || state.hold != nil) && !startRequested {
                startRequested = true
                onStart?(state.hold?.positionMs ?? sharedPositionMs(at: now()))
            }
            return
        }
        due?.cancel()
        due = nil
        let wait = state.effectiveAtMs - serverMs(now())
        guard wait > 0 else { return apply(state, to: output) }
        if state.playing {
            output.play(atMs: state.effectivePositionMs, after: Double(wait) / 1000)
            settledAt = now().addingTimeInterval(Double(wait) / 1000 + Self.settle)
            return
        }
        due = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, let self, let output = self.output, let current = self.current,
                current.version == state.version
            else { return }
            self.due = nil
            self.apply(current, to: output)
        }
    }

    private func apply(_ state: WatchTogether, to output: any VideoOutput) {
        if state.playing && output.isPaused { output.play() }
        if !state.playing && !output.isPaused { output.pause() }
        correct(output, force: true)
    }

    /// Never while buffering: the shared position runs on during a seek, so
    /// seeking again then would never let the player catch up. A held player
    /// waits on the hold's frame.
    private func correct(_ output: any VideoOutput, force: Bool = false) {
        guard let current, due == nil, !output.isBuffering else { return }
        let target: Int64
        let allowed: Int64
        if let hold = current.hold {
            (target, allowed) = (hold.positionMs, Self.heldDriftMs)
        } else {
            if !force && (!current.playing || output.isPaused || now() < settledAt) { return }
            (target, allowed) = (sharedPositionMs(at: now()), transcoding() ? Self.transcodeDriftMs : Self.driftMs)
        }
        let drift = output.positionMs - target
        guard abs(drift) > allowed else { return }
        output.seek(toMs: target)
        settledAt = now().addingTimeInterval(Self.settle)
        jumped(drift)
    }

    private func correcting() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if let output { correct(output) }
        }
    }

    private func end() {
        current = nil
        startRequested = false
        heldSince = nil
        waitingEnds = nil
        waiting = nil
        reported = nil
        due?.cancel()
        due = nil
    }

    /// Whether this device takes part: the profile's other device may, in one this device is not in.
    private func isMember(_ together: WatchTogether) -> Bool { together.members.contains(where: isThisDevice) }

    func isThisDevice(_ member: WatchTogetherMember) -> Bool {
        member.accountId == profileId && member.thisDevice != false
    }

    /// The profile's own other device goes by that device's name.
    func name(_ member: WatchTogetherMember) -> String {
        member.accountId == profileId ? member.deviceName : member.name
    }

    private func milliseconds(since start: Date, at date: Date) -> Int64 {
        Int64((date.timeIntervalSince(start) * 1000).rounded())
    }
}
