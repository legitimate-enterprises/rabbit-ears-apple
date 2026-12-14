import Foundation
import RabbitEarsAPI

extension MusicPlayer {
    func wire() {
        output.onFailure = { [weak self] reason in Task { await self?.outputFailed(reason) } }
        output.onEnd = { [weak self] in Task { await self?.songEnded() } }
        output.onInterruption = { [weak self] event in Task { await self?.interrupted(event) } }
        // Between songs there is no stream, and Now Playing stays up for the next.
        output.onPlayingChange = { [weak self] in
            guard let self, stream != nil else { return }
            // The receiver's own remote plays and pauses it too.
            if let cast { playing = cast.isPaused ? false : cast.isPlaying ? true : playing }
            publish()
        }
        cast?.onStream = { [weak self] stream in self?.adopt(stream) }
    }

    /// The output while it is a Cast receiver's.
    public var cast: CastOutput? { output as? CastOutput }

    /// Plays on from here on `next`, as when casting starts or stops: a song
    /// ends its session and starts again on `next` at `positionMs`, else
    /// where it was, paused if it was; a station tunes in again there.
    public func move(to next: any AudioOutput, at positionMs: Int64? = nil) async {
        guard next !== output else { return }
        let (resume, paused) = (stream != nil, !playing)
        let position = positionMs ?? output.positionMs
        await finish()
        output = next
        wire()
        guard resume else { return }
        if let station { await retune(station) } else { await begin(queue, picked: true, at: position, paused: paused) }
    }

    /// The receiver moved to a stream itself; a station's song changed with it.
    func adopt(_ stream: PlaybackStream) {
        self.stream = stream
        publish()
        if let station { Task { await station.follow() } }
    }

    /// A session for the receiver when casting: its snapshot with this device's network group, and `chromecast`.
    func snapshot() async -> (CapabilitySnapshot, Components.Schemas.PlaybackPlatform?) {
        let own = await endpoint.snapshot(capabilities.facts(), checkedWith: client, maxBitrate: nil)
        guard let cast else { return (own, nil) }
        return (cast.receiver.snapshot(network: own), .chromecast)
    }
}
