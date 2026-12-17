import Foundation

extension WatchTogetherModel {
    /// A playing player this far from the shared position seeks to it.
    public static let driftMs: Int64 = 500
    /// The same for a transcode, whose seek flushes its buffer and may restart the server's encoder, which
    /// drifts it further.
    public static let transcodeDriftMs: Int64 = 3000
    /// The same over AirPlay, where the receiver buffers ahead and a seek or
    /// a start lands only roughly, with no host-clock start to aim it.
    public static let externalDriftMs: Int64 = 2000

    /// How far a playing player may be from the shared position before it is seeked there.
    static func allowedDriftMs(transcoding: Bool, external: Bool) -> Int64 {
        let base = transcoding ? transcodeDriftMs : driftMs
        return external ? max(base, externalDriftMs) : base
    }

    /// A step of this device's clock, as a time server's correction, puts the
    /// offset out by as much, so the clock is sampled again from scratch.
    func sampleAgainAfterClockSteps() -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.sampleAgain() }
        }
    }

    private func sampleAgain() { (sampled, bestRoundTrip) = (0, .max) }
}
