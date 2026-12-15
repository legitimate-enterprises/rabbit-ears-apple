import RabbitEarsAPI

extension PlayerModel {
    /// Whether a tick belongs to a pause, which is reported once, when its toggle has not. The first tick after
    /// it ends finds whether the server ended the session meanwhile, as it does after 30 minutes with no
    /// report, and starts a new one where it stood.
    func tickedWhilePaused(_ session: UID) async -> Bool {
        if output.isPaused {
            if !pauseReported { await reportPosition() }
            return true
        }
        guard pauseReported else { return false }
        pauseReported = false
        do {
            _ = try await client.reportPlaybackPosition(
                path: .init(sessionId: session), body: .json(.init(positionMs: output.positionMs, paused: false))
            ).noContent
        } catch  where APIError.from(error)?.status == 404 {
            if let station {
                await tune(station)
            } else {
                await start(audioTrackId: audioTrackId, editionId: editionId, positionMs: output.positionMs)
            }
        } catch {}
        return true
    }
}
