import Foundation
import GRDB
import RabbitEarsAPI

extension Array where Element == PlayOrderRow {
    /// Each row's title, for a playlist's Play span.
    public var titles: [String] {
        map { $0.song?.title ?? $0.video?.title ?? $0.item.map(Catalog.title) ?? "" }
    }

    /// The entry the current-row marker sits on: the one holding play-order row `index`.
    public func entry(at index: Int?) -> UID? {
        guard let index, indices.contains(index) else { return nil }
        return self[index].entryId
    }

    /// The play-order row a tapped entry plays from: its first.
    public func firstRow(of entryId: UID) -> Int? { firstIndex { $0.entryId == entryId } }
}

extension YouTubeModel {
    /// The mark For checks on a channel's or its videos' menus: the channel's own, nil while unmarked.
    public func channelMark(_ channelId: UID) async -> Audience? {
        let raw = try? await replica.read { db in
            try String.fetchOne(db, sql: "SELECT audience FROM item WHERE id = ?", arguments: [channelId])
        }
        return raw.flatMap(Audience.init(rawValue:))
    }
}
