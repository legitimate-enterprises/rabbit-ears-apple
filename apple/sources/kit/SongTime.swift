/// A song's length and how far in it plays, in seconds, for its scrubber and times.
public struct SongTime: Equatable, Sendable {
    /// No further than `duration` when that is known.
    public let position: Double
    /// 0 when the length is unknown.
    public let duration: Double

    public init(position: Double, duration: Double) {
        self.position = duration > 0 ? min(position, duration) : position
        self.duration = duration
    }

    /// How far through, 0 to 1; 0 with no length.
    public var fraction: Double { duration > 0 ? max(0, position / duration) : 0 }

    /// What is left, as `-1:23`.
    public var left: String { "-" + Format.clock(seconds: max(0, duration - position)) }
}

extension MusicPlayer {
    /// `song`'s time at the position playing, or at `scrubbing` while the viewer drags.
    public func time(_ song: MusicSong?, scrubbing: Double? = nil) -> SongTime {
        SongTime(position: scrubbing ?? Double(positionMs) / 1000, duration: Double(song?.durationMs ?? 0) / 1000)
    }
}
