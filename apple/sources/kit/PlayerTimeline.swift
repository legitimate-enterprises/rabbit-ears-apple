import Foundation

/// Where the player's seek bar stands and how long it runs.
public struct PlayerTimeline: Equatable, Sendable {
    public var positionMs: Int64
    public var durationMs: Int64?

    public init(positionMs: Int64, durationMs: Int64?) {
        self.positionMs = positionMs
        self.durationMs = durationMs
    }
}

extension Catalog {
    /// What the seek bar shows before the stream loads, following the server's start rule: the position
    /// asked, else the saved one when it belongs to the edition played (the one named, else the default;
    /// with the item's editions unread, any). Nil in Watch together, which starts at its hold.
    public func expectedTimeline(_ request: PlayRequest) -> PlayerTimeline? {
        guard request.together == nil else { return nil }
        let id = request.item.id
        let editions = request.item.editions ?? []
        let played = editions.first { $0.id == request.editionId } ?? editions.first(where: \.isDefault)
        let duration = played?.runtimeMs ?? durationMs(id)
        if let asked = request.positionMs, asked >= 0 { return PlayerTimeline(positionMs: asked, durationMs: duration) }
        guard let watch = watch[id], let edition = watch.editionId,
            request.editionId.map({ $0 == edition }) ?? played.map({ $0.id == edition }) ?? true
        else { return PlayerTimeline(positionMs: 0, durationMs: duration) }
        return PlayerTimeline(positionMs: watch.positionMs, durationMs: duration)
    }
}

extension PlayerModel {
    /// The output's own once a stream is loaded, which holds a seek in flight as its target; before that,
    /// and for a duration the output has yet to read, `expected`.
    public func timeline(expected: PlayerTimeline?) -> PlayerTimeline {
        PlayerTimeline(
            positionMs: stream == nil ? expected?.positionMs ?? 0 : output.positionMs,
            durationMs: output.durationMs ?? expected?.durationMs)
    }
}
