/// The wait before a failing request is tried again: a second, doubling to
/// thirty at most, and a second again once one succeeds.
struct Backoff {
    static let first = Duration.seconds(1)
    static let longest = Duration.seconds(30)

    private(set) var wait = Self.first

    mutating func succeeded() { wait = Self.first }

    /// The wait for this failure; the next one waits twice as long.
    mutating func failed() -> Duration {
        defer { wait = min(wait * 2, Self.longest) }
        return wait
    }
}
