import Foundation
import Observation
import RabbitEarsAPI

/// A title still playing on another device of the profile is asked about
/// before it plays here: Move here, Watch together or Cancel.
@MainActor
public enum Handoff {
    /// The profile's session on the title on another device, playing now.
    /// Nil when there is none, and for a request that says where to start
    /// or already watches together, and when the server has not answered
    /// within `limit`: a late answer is dropped, so the title plays unasked.
    public static func elsewhere(
        _ request: PlayRequest, client: Client, within limit: Duration = .seconds(3)
    ) async -> PlaybackSession? {
        guard request.positionMs == nil, request.together == nil else { return nil }
        let itemId = request.item.id
        return await withTaskGroup(of: PlaybackSession?.self) { group in
            group.addTask {
                let page = try? await client.listPlaybackSessions(query: .init(itemId: itemId)).ok.body.json
                return page?.items.first { !$0.thisDevice }
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            // The sleep ends first without an answer, or the check does; the loser is cancelled.
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// "Playing on Living Room at 41:12".
    public static func title(_ there: PlaybackSession) -> String {
        "Playing on \(there.deviceName) at \(Format.clock(seconds: Double(there.positionMs) / 1000))"
    }

    /// Move here: ends the session there; the answer plays here where it was.
    public static func move(
        _ there: PlaybackSession, _ request: PlayRequest, client: Client
    ) async throws -> PlayRequest {
        let moved = try await client.movePlaybackSession(path: .init(sessionId: there.id)).ok.body.json
        return PlayRequest(
            item: request.item, audioTrackId: request.audioTrackId, editionId: request.editionId,
            positionMs: moved.positionMs, queue: request.queue)
    }

    /// Watch together: opens one from the session there, which that device
    /// joins by itself; the answer plays here in it.
    public static func together(
        _ there: PlaybackSession, _ request: PlayRequest, client: Client, profileId: UID
    ) async throws -> PlayRequest {
        let model = WatchTogetherModel(client: client, profileId: profileId, itemId: request.item.id)
        try await model.open(from: there.id)
        return PlayRequest(item: request.item, positionMs: there.positionMs, together: model)
    }
}

/// What the live events ask of an open player: to close when another device
/// took its session with Move here, and to start over in the Watch together
/// another device opened from its session.
@MainActor
@Observable
public final class PlayerHandoff {
    /// The device that took the session; the player closes and says so.
    public private(set) var movedTo: String?
    /// The Watch together this player was asked into, joined.
    public private(set) var asked: WatchTogetherModel?

    private let player: PlayerModel
    private let client: Client
    private let profileId: UID
    private let itemId: UID

    public init(player: PlayerModel, client: Client, profileId: UID, itemId: UID) {
        self.player = player
        self.client = client
        self.profileId = profileId
        self.itemId = itemId
    }

    /// Follows the server's player events while the player is open.
    public func follow(_ live: LiveFeed) async {
        let events = live.events()
        live.start(client)
        defer { live.stop() }
        for await batch in events { await heard(batch) }
    }

    public func heard(_ batch: [LiveEvent]) async {
        guard player.station == nil else { return }
        for event in batch {
            guard let session = player.stream?.sessionId, event.sessionId == session else { continue }
            if event.kind == .playback, event.change == "moved" {
                let there = try? await client.getPlaybackSession(path: .init(sessionId: session)).ok.body.json
                player.taken()
                movedTo = there?.movedToDeviceName ?? "another device"
            } else if event.kind == .watchTogether, event.change == "opened", let id = event.watchTogetherId {
                let model = WatchTogetherModel(client: client, profileId: profileId, itemId: itemId)
                if await model.join(id, playingAt: player.output.positionMs) { asked = model }
            }
        }
    }
}
