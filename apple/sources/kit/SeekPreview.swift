import Foundation
import RabbitEarsAPI

public typealias PreviewFrames = Components.Schemas.PreviewFrames

extension PreviewFrames {
    /// Frame n is the keyframe nearest n times the interval.
    public func index(at seconds: Double) -> Int {
        guard seconds.isFinite else { return 0 }
        let nearest = (seconds * 1000 / Double(intervalMs)).rounded()
        return Int(min(Double(count - 1), max(0, nearest)))
    }

    public func url(at seconds: Double, endpoint: ServerEndpoint) -> URL {
        endpoint.resolve(frameUrl.replacingOccurrences(of: "{n}", with: String(index(at: seconds))))
    }
}

/// Pointer geometry of the scrub bar.
public enum Scrub {
    public static func seconds(atX pointer: Double, width: Double, duration: Double) -> Double {
        guard width > 0, duration > 0 else { return 0 }
        return min(1, max(0, pointer / width)) * duration
    }

    /// The preview card follows the pointer but never leaves the bar.
    public static func cardCenter(atX pointer: Double, width: Double, card: Double) -> Double {
        guard width > card else { return width / 2 }
        return min(width - card / 2, max(card / 2, pointer))
    }
}

/// Where a finger or pointer is over the scrub bar. While the duration is
/// unknown (0) a drag neither scrubs nor commits: a seek then would land at
/// the start and lose the resume point.
public struct ScrubPointer: Sendable {
    /// Nil while nothing is over the bar.
    public private(set) var location: Double?
    private var dragging = false

    public init() {}

    /// The seconds to scrub to, nil while the duration is unknown.
    public mutating func drag(toX location: Double, width: Double, duration: Double) -> Double? {
        guard duration > 0 else { return nil }
        dragging = true
        self.location = location
        return Scrub.seconds(atX: location, width: width, duration: duration)
    }

    /// The seconds to seek to, nil while the duration is unknown.
    public mutating func release(atX location: Double, width: Double, duration: Double) -> Double? {
        dragging = false
        self.location = nil
        guard duration > 0 else { return nil }
        return Scrub.seconds(atX: location, width: width, duration: duration)
    }

    /// A pointer over the bar, nil once it leaves; a drag keeps its own place.
    public mutating func hover(atX location: Double?) {
        if !dragging { self.location = location }
    }
}
