import Foundation
import Observation
import os

/// The work a launch names on its splash, in the order a launch meets it.
public enum LaunchStage: Sendable, Equatable, CaseIterable {
    case opening, updating, account, profile, downloading, loading, home

    public var label: String {
        switch self {
        case .opening: "Opening your library"
        case .updating: "Updating your library"
        case .account: "Checking your account"
        case .profile: "Opening your profile"
        case .downloading: "Downloading your library"
        case .loading: "Loading movies and shows"
        case .home: "Getting Home ready"
        }
    }
}

/// The splash's timings, all here for tuning.
public enum LaunchPace {
    /// The least time a row is the current one, its slide into place included.
    public static let row = Duration.milliseconds(200)
    /// A row's slide up one slot, in seconds; no longer than `row`, or slides overlap.
    public static let slide = 0.15
    /// The splash's fade in, in seconds.
    public static let fadeIn = 0.25
    /// The splash's fade out over the screen it hands off to, in seconds.
    public static let fadeOut = 0.3
    /// How long the last tick shows before the splash lifts.
    public static let settle = Duration.milliseconds(150)
    /// The least time a splash with no rows shows, as before the sign-in page.
    public static let bare = Duration.milliseconds(600)
    /// A renamed server's old name out and new name in, in seconds.
    public static let rename = 0.15
    /// The longest Home's kept rows wait under the splash for the server's.
    public static let fresh = Duration.seconds(3)
    /// The longest the splash covers browsing; past it the screen beneath shows as it is.
    public static let patience = Duration.seconds(15)
}

/// The rows of one splash and how far down them the splash shows. The work
/// reports through `begin`; the splash follows a row at a time through `tick`.
public struct LaunchSteps: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let stage: LaunchStage
        var begun = false
        var done = false
        public var id: LaunchStage { stage }
    }

    public private(set) var rows: [Row]
    /// How many rows show ticked; the row after them is the current one.
    public private(set) var ticked = 0

    public init(_ stages: [LaunchStage] = []) { rows = stages.map { Row(stage: $0) } }

    /// The work of `stage` has started, so all begun before it is done. A
    /// stage not expected goes in ahead of the rows not yet begun.
    mutating func begin(_ stage: LaunchStage) {
        guard rows.first(where: { $0.stage == stage })?.begun != true else { return }
        finish()
        let next = rows.firstIndex { !$0.begun } ?? rows.count
        if let index = rows.firstIndex(where: { $0.stage == stage }) { rows.remove(at: index) }
        rows.insert(Row(stage: stage, begun: true), at: min(next, rows.count))
    }

    /// All the work begun is done.
    mutating func finish() {
        for index in rows.indices where rows[index].begun { rows[index].done = true }
    }

    /// Adds the stages not yet listed, in order, after those that are.
    mutating func expect(_ stages: [LaunchStage]) {
        rows += stages.filter { stage in !rows.contains { $0.stage == stage } }.map { Row(stage: $0) }
    }

    /// Ends the list at the work begun: what was only expected never ran.
    mutating func end() {
        finish()
        rows.removeAll { !$0.begun }
    }

    /// The current row's work is done, so it may show ticked.
    public var canTick: Bool { ticked < rows.count && rows[ticked].done }

    mutating func tick() { if canTick { ticked += 1 } }

    /// Every row shows ticked.
    public var caughtUp: Bool { ticked == rows.count }
}

/// Paces the splash over a launch. The launch runs as fast as it can and
/// reports each stage here; the splash ticks a row only once its work is
/// done and it has been the current row for `row`, and lifts once the launch
/// has handed off and every row shows ticked.
@MainActor
@Observable
public final class LaunchProgress {
    public private(set) var steps = LaunchSteps()
    /// The splash is up, over whatever screen the launch has reached.
    public private(set) var covering = true
    /// The splash now up has faded in. What it covers is made only then:
    /// making it sooner holds the main actor, and the fade with it.
    public private(set) var introduced = false
    /// Counts the splashes put up, each one a new view that fades in.
    public private(set) var raised = 0

    @ObservationIgnored private let row: Duration
    @ObservationIgnored private let settle: Duration
    @ObservationIgnored private let bare: Duration
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private let clock = ContinuousClock()
    /// The launch has reached the screen it opens on.
    @ObservationIgnored private var handedOff = false
    @ObservationIgnored private var started: ContinuousClock.Instant
    /// When the current row became the current one.
    @ObservationIgnored private var currentSince: ContinuousClock.Instant
    @ObservationIgnored private var pacing: Task<Void, Never>?
    /// Counts splashes, so one's patience never lifts the next.
    @ObservationIgnored private var run = 0
    /// Each stage's and each tick's time since the splash went up, for setting `LaunchPace`.
    @ObservationIgnored private let log = Logger(subsystem: "enterprises.legitimate.rabbit-ears", category: "launch")

    public init(
        row: Duration = LaunchPace.row, settle: Duration = LaunchPace.settle, bare: Duration = LaunchPace.bare,
        patience: Duration = LaunchPace.patience
    ) {
        (self.row, self.settle, self.bare, self.patience) = (row, settle, bare, patience)
        started = clock.now
        currentSince = clock.now
    }

    /// Puts the splash up over a launch expected to run `stages`.
    func start(_ stages: [LaunchStage]) {
        run += 1
        steps = LaunchSteps(stages)
        handedOff = false
        // A splash already up stays as it is, faded in or not.
        if !covering { (introduced, raised) = (false, raised + 1) }
        covering = true
        started = clock.now
        currentSince = clock.now
        say("up")
        pace()
    }

    private func say(_ what: String) {
        let ms = (clock.now - started) / .milliseconds(1)
        log.info("\(what, privacy: .public) at \(ms, format: .fixed(precision: 0)) ms")
    }

    /// The splash's view has faded in.
    public func introduce() { introduced = true }

    /// The work of `stage` has started; said outside a splash, it is nothing.
    public func begin(_ stage: LaunchStage) {
        guard covering, !handedOff else { return }
        let before = steps
        steps.begin(stage)
        if steps != before { say("began \(stage)") }
        pace()
    }

    /// Browsing has begun: the splash still up goes on to `stages`, and one
    /// that had lifted comes back for them. `patience` bounds it either way.
    func browse(_ stages: [LaunchStage] = [.loading, .home]) {
        if covering, !handedOff { steps.expect(stages) } else { start(stages) }
        let mine = run
        Task { [weak self, patience, clock] in
            try? await clock.sleep(for: patience)
            guard let self, self.run == mine, self.covering else { return }
            self.steps.end()
            self.covering = false
        }
    }

    /// The launch has reached the screen it opens on. The splash lifts once
    /// every row begun shows ticked; rows only expected are dropped.
    public func handOff() {
        guard covering, !handedOff else { return }
        handedOff = true
        steps.end()
        say("handed off")
        pace()
    }

    private func pace() {
        guard pacing == nil else { return }
        pacing = Task { [weak self] in await self?.follow() }
    }

    /// Ticks each row as it comes due, then lifts. Returns when there is
    /// nothing to wait on but the launch, whose next report starts it again.
    private func follow() async {
        defer { pacing = nil }
        while covering {
            if steps.canTick {
                if await waited(until: currentSince + row) { continue }
                steps.tick()
                currentSince = clock.now
                say("ticked \(steps.ticked) of \(steps.rows.count)")
                continue
            }
            guard handedOff, steps.caughtUp else { return }
            if await waited(until: steps.rows.isEmpty ? started + bare : currentSince + settle) { continue }
            covering = false
            say("lifted")
        }
    }

    /// True after sleeping to `due`, for the caller to look again at what changed meanwhile.
    private func waited(until due: ContinuousClock.Instant) async -> Bool {
        guard clock.now < due else { return false }
        try? await clock.sleep(until: due)
        return true
    }
}
