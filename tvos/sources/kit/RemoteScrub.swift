import Foundation
import RabbitEarsAPI

/// How Left and Right on the Siri Remote move a scrub target. A click or
/// swipe moves one step; one within `quickGap` of the last in the same
/// direction moves a step more than it, up to `maxSteps`. A press held past
/// `holdDelay` scans every `scanInterval` by a fixed ramp that ignores the
/// step. Times are seconds on one clock; moves are signed seconds.
public struct RemoteScrub {
    public enum Direction: Sendable { case back, forward }

    public struct Stage: Equatable, Sendable {
        /// 1 to 4.
        public let number: Int
        /// Seconds moved each scan interval.
        public let move: Double
        public let speed: String
    }

    public static let backStep = Double(SkipSeconds.standard.rawValue)
    public static let forwardStep = Double(SkipSeconds.standard.rawValue)
    public static let holdDelay = 0.5
    public static let scanInterval = 0.25
    static let quickGap = 0.6
    static let maxSteps = 6
    /// How far apart a press and the move it brings may be heard.
    static let echo = 0.15
    /// Each from the seconds held it starts at.
    static let stages: [(from: Double, stage: Stage)] = [
        (0.5, Stage(number: 1, move: 10, speed: "40 s a second")),
        (2, Stage(number: 2, move: 30, speed: "2 min a second")),
        (4, Stage(number: 3, move: 60, speed: "4 min a second")),
        (8, Stage(number: 4, move: 150, speed: "10 min a second")),
    ]

    private struct Press {
        let direction: Direction
        let began: Double
        var ended: Double?
        var stepped = false
        var scanned = false
        var halted = false
    }

    private struct Click {
        let direction: Direction
        let time: Double
        let steps: Int
        var pressed: Bool
    }

    private let back: Double
    private let forward: Double
    /// The latest press, held or released.
    private var press: Press?
    private var last: Click?

    public init(back: Double = backStep, forward: Double = forwardStep) {
        self.back = back
        self.forward = forward
    }

    public static func stage(heldFor seconds: Double) -> Stage? {
        stages.last { $0.from <= seconds }?.stage
    }

    /// A move command, from a click or a swipe; nil when it belongs to a press already counted.
    public mutating func move(_ direction: Direction, at time: Double) -> Double? {
        var pressed = false
        if var held = press, held.direction == direction, time - (held.ended ?? time) <= Self.echo {
            guard !held.stepped, !held.scanned else { return nil }
            held.stepped = true
            press = held
            pressed = true
        }
        let steps = last.map {
            $0.direction == direction && time - $0.time <= Self.quickGap ? min(Self.maxSteps, $0.steps + 1) : 1
        }
        let click = Click(direction: direction, time: time, steps: steps ?? 1, pressed: pressed)
        last = click
        return signed(Double(click.steps) * step(direction), direction)
    }

    public mutating func pressBegan(_ direction: Direction, at time: Double) {
        var held = Press(direction: direction, began: time)
        if var click = last, !click.pressed, click.direction == direction, time - click.time <= Self.echo {
            click.pressed = true
            last = click
            held.stepped = true
        }
        press = held
    }

    public mutating func pressEnded(at time: Double) {
        if press?.ended == nil { press?.ended = time }
    }

    /// The scan's move at this time; nil once the press is released or halted, or before it scans.
    public mutating func scan(at time: Double) -> Double? {
        guard let stage = scanning(at: time), let direction = press?.direction else { return nil }
        press?.scanned = true
        return signed(stage.move, direction)
    }

    /// The scan reached 0:00 or the end; it stays stopped until the next press.
    public mutating func halt() { press?.halted = true }

    public func scanning(at time: Double) -> Stage? {
        guard let held = press, held.ended == nil, !held.halted else { return nil }
        return Self.stage(heldFor: time - held.began)
    }

    /// What the next quick click would move, once clicks are growing.
    public func nextStep(at time: Double) -> Double? {
        guard let last, last.steps > 1, time - last.time <= Self.quickGap, scanning(at: time) == nil else { return nil }
        return signed(Double(min(Self.maxSteps, last.steps + 1)) * step(last.direction), last.direction)
    }

    /// "40 s", "1 min", "2 min 30 s".
    public static func amount(_ seconds: Double) -> String {
        let whole = Int(abs(seconds).rounded())
        let (minutes, secs) = (whole / 60, whole % 60)
        if minutes == 0 { return "\(secs) s" }
        return secs == 0 ? "\(minutes) min" : "\(minutes) min \(secs) s"
    }

    /// "+1:00", "-0:30".
    public static func total(_ seconds: Double) -> String {
        (seconds < 0 ? "-" : "+") + Format.clock(seconds: abs(seconds))
    }

    private func step(_ direction: Direction) -> Double { direction == .back ? back : forward }

    private func signed(_ seconds: Double, _ direction: Direction) -> Double {
        direction == .back ? -seconds : seconds
    }
}
