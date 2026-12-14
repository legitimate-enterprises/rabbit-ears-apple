import Foundation
import RabbitEarsAPI

/// AirPlay and Cast receivers, which play the stream themselves.
extension PlayerModel {
    /// The output while it is a Cast receiver's.
    var cast: CastOutput? { output as? CastOutput }

    /// `chromecast` for a session a Cast receiver plays.
    var platform: Components.Schemas.PlaybackPlatform? { cast == nil ? nil : .chromecast }

    /// The picture moved onto or off an AirPlay receiver: the display goes
    /// with its target, a station's too, and the subtitles follow it there.
    public func externalChanged() async {
        guard stream != nil, cast == nil else { return }
        await send(.display)
        showRendition()
    }

    func display(_ facts: DeviceFacts) -> Components.Schemas.DisplayCapabilities {
        var display = CapabilitySnapshotBuilder.display(facts.screen)
        if output.isExternal { display.target = .airplay }
        return display
    }

    /// On AirPlay the receiver draws the subtitle shown as an HLS rendition; elsewhere none is selected.
    func showRendition() {
        guard output.isExternal, subtitleChoice != .off, let stream,
            let id = sidecar(for: subtitleChoice, in: stream)?.trackId ?? subtitleChoice.trackId
        else { return output.selectSubtitleRendition(nil) }
        output.selectSubtitleRendition(SubtitleRendition(track: id, in: file?.tracks ?? []))
    }

    /// Plays on from here on `next`, as when casting starts or stops: the
    /// session in play ends and a new one starts for `next` at `positionMs`,
    /// else where this one was.
    public func move(to next: any VideoOutput, at positionMs: Int64? = nil) async {
        guard next !== output, !stopped else { return }
        let (previous, position) = (output, positionMs ?? output.positionMs)
        await endSession()
        // Another move, as when the receiver stops as casting ends, may have won meanwhile.
        guard output === previous, !stopped else { return }
        output = next
        wire()
        if let station {
            await tune(station)
        } else {
            await start(audioTrackId: audioTrackId, editionId: editionId, positionMs: position)
        }
        attachTogether()
    }

    /// The receiver moved to a stream itself; a station's program changed with it.
    func adopt(_ stream: PlaybackStream) {
        self.stream = stream
        if let station { Task { await station.follow() } }
    }
}
