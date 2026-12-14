import Foundation
import RabbitEarsAPI

public typealias Chapter = Components.Schemas.Chapter

/// A file's chapters by the rules every Rabbit Ears client shares. A title
/// with fewer than two chapters has none, so it shows no chapter interface.
/// Positions are seconds into the file.
public struct Chapters: Equatable, Sendable {
    /// In start order.
    public let list: [Chapter]

    public init(_ chapters: [Chapter]) {
        let sorted = chapters.sorted { ($0.startMs, $0.position) < ($1.startMs, $1.position) }
        list = sorted.count < 2 ? [] : sorted
    }

    public var isEmpty: Bool { list.isEmpty }
    public var count: Int { list.count }

    public func start(_ index: Int) -> Double { Double(list[index].startMs) / 1000 }

    /// The last chapter to start at or before the position; nil before the first starts.
    public func index(at seconds: Double) -> Int? {
        list.indices.last { start($0) <= seconds }
    }

    /// The start of the first chapter to start after the position; nil on the last.
    public func next(after seconds: Double) -> Double? {
        list.indices.first { start($0) > seconds }.map(start)
    }

    /// More than 3 s into a chapter restarts it; otherwise the chapter
    /// before. Nil in the first 3 s of the first chapter and before it.
    public func previous(before seconds: Double) -> Double? {
        guard let current = index(at: seconds) else { return nil }
        if seconds - start(current) > 3 { return start(current) }
        return current == 0 ? nil : start(current - 1)
    }

    /// "3 · Lighthouse Keeper", or "Chapter 3" without a title.
    public func label(_ index: Int) -> String {
        let title = list[index].title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Chapter \(index + 1)" : "\(index + 1) · \(title)"
    }

    /// The chapter at the position, or "Chapters" before the first starts.
    public func line(at seconds: Double) -> String {
        index(at: seconds).map(label) ?? "Chapters"
    }
}

extension Chapters {
    /// Where a chapter step from `seconds` goes, as Shift with an arrow
    /// does: nil where the step has nowhere to go, and 30 s either way for
    /// a title without chapters.
    public func step(from seconds: Double, forward: Bool) -> Double? {
        if isEmpty { return max(0, seconds + (forward ? 30 : -30)) }
        return forward ? next(after: seconds) : previous(before: seconds)
    }
}

extension PlayerModel {
    /// None until the file in play has been read, and none for a file on the device.
    public var chapters: Chapters { Chapters(file?.chapters ?? []) }
}
