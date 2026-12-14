import RabbitEarsAPI

extension PlayerModel {
    /// Starts the stream the request asks for, then brings it to the
    /// request's Watch together: after the stream loads, so a title paused
    /// for both opens paused, and a pause on the other side stops this one too.
    public func start(_ request: PlayRequest) async {
        request.together?.playerOpened()
        await start(audioTrackId: request.audioTrackId, editionId: request.editionId, positionMs: request.positionMs)
        together = request.together
        attachTogether()
    }

    func attachTogether() {
        together?.attach(
            output,
            transcoding: { [weak self] in
                self?.stream?.entry.verdict == .videoTranscode || self?.stream?.entry.verdict == .audioTranscode
            },
            jumped: { [weak self] drift in Task { await self?.syncJumped(driftMs: drift) } })
    }

    /// Watch together seeked this player to its shared position, `driftMs` from it; the server discounts the
    /// stalls that follow.
    public func syncJumped(driftMs: Int64) async {
        guard let session = stream?.sessionId else { return }
        let event = Components.Schemas.PlaybackEvent(kind: .syncJump, positionMs: output.positionMs, driftMs: driftMs)
        await update(telemetry: true, positioned: true) { client in
            try await client.reportPlaybackEvent(path: .init(sessionId: session), body: .json(event)).ok.body.json
        }
    }
}
