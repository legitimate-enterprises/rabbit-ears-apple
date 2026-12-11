import Foundation
import RabbitEarsAPI

/// Watch together from a title already playing on another device of the profile.
extension WatchTogetherModel {
    /// Opens one from the session playing on another device of the profile, at that session's position.
    func open(from sessionId: UID) async throws {
        receive(
            try await client.openWatchTogether(body: .json(.init(itemId: itemId, fromSessionId: sessionId))).created
                .body.json)
    }

    /// Joins the one another device of the profile opened from this device's
    /// session, and plays for both from where this device is.
    func join(_ id: UID, playingAt positionMs: Int64) async -> Bool {
        do {
            receive(
                try await client.joinWatchTogether(path: .init(watchTogetherId: id), query: .init(waits: true)).ok
                    .body.json)
            receive(
                try await client.setWatchTogetherState(
                    path: .init(watchTogetherId: id), query: .init(waits: true),
                    body: .json(.init(playing: true, positionMs: positionMs))
                ).ok.body.json)
            return current != nil
        } catch {
            return false
        }
    }
}
