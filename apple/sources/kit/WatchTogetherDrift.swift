extension WatchTogetherModel {
    /// The same over AirPlay, where the receiver buffers ahead and a seek or
    /// a start lands only roughly, with no host-clock start to aim it.
    public static let externalDriftMs: Int64 = 2000

    /// How far a playing player may be from the shared position before it is seeked there.
    static func allowedDriftMs(transcoding: Bool, external: Bool) -> Int64 {
        let base = transcoding ? transcodeDriftMs : driftMs
        return external ? max(base, externalDriftMs) : base
    }
}
