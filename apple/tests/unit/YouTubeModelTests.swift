import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Fixtures {
    static func video(
        _ id: UID, _ title: String, channel: UID = 60, published: String = "2026-11-14",
        durationMs: Int64 = 2_520_000, watched: Bool = false, position: Int64 = 0, played: String? = nil
    ) -> String {
        #"{"id":"\#(id)","libraryId":"\#(UID.n(4))","channelId":"\#(channel)","channelTitle":"Workbench Weekly","#
            + #""title":"\#(title)","durationMs":\#(durationMs),"publishedOn":"\#(published)","height":1080,"#
            + #""watched":\#(watched),"positionMs":\#(position),"#
            + (played.map { #""lastPlayedAt":"\#($0)","# } ?? "") + #""addedAt":"2026-11-14T06:12:00Z"}"#
    }

    static func channel(_ id: UID, _ title: String, videos: Int = 214, unwatched: Int = 12) -> String {
        #"{"id":"\#(id)","libraryId":"\#(UID.n(4))","title":"\#(title)","videoCount":\#(videos),"#
            + #""unwatchedCount":\#(unwatched),"lastVideoOn":"2026-11-14","#
            + #""shownAudience":"adults","addedAt":"2026-01-01T00:00:00Z"}"#
    }
}

@MainActor
final class YouTubeModelTests: XCTestCase {
    var transport: RoutingTransport!
    var fixture: ReplicaFixture!
    let gate = Latch()

    override func setUp() async throws {
        transport = RoutingTransport()
        fixture = ReplicaFixture()
    }

    override func tearDown() async throws {
        gate.close()
        fixture.remove()
    }

    /// Avery an adult (1), Robin hiding kids' content (2) and Kit a kid (3).
    /// Workbench Weekly (60), for adults, has three videos, Clockwork Corner
    /// (61) is for kids, Empty (62) has none and Mixtapes (63) is a YouTube
    /// playlist.
    /// Avery watched 71 and is part way through 70 and 73.
    private func library(_ rows: @escaping (Database) throws -> Void = { _ in }) throws -> Replica {
        try fixture.v1 { db in
            try db.preferLocal()
            try db.account(1, "Avery")
            try db.account(2, "Robin", hidingKids: true)
            try db.account(3, "Kit", kind: "kid", movies: "PG", tv: "TV-Y")
            try db.library(4, "youtube")
            try db.channel(60, "Workbench Weekly", audience: .adults, external: "UCwork", overview: "Shop talk.")
            try db.channel(61, "Clockwork Corner", audience: .kids)
            try db.channel(62, "Empty")
            try db.channel(63, "Mixtapes", external: "PLabc")
            try db.video(
                70, "The dishwasher video", channel: 60, published: "2026-11-14T09:00:00Z", external: "vid70",
                overview: "Bosch.", durationMs: 2_520_000, height: 1080, added: "2026-11-14T06:12:00Z")
            try db.video(
                71, "How CRTs actually work", channel: 60, published: "2026-11-10T00:00:00Z", durationMs: 600_000)
            try db.video(72, "Unpublished", channel: 60, added: "2026-11-20T00:00:00Z")
            try db.video(73, "Gears", channel: 61, published: "2026-11-12T00:00:00Z", durationMs: 900_000)
            try db.video(74, "Side A", channel: 63, published: "2026-11-01T00:00:00Z")
            try db.watch(71, for: 1, watched: true)
            try db.watch(70, for: 1, position: 60_000, played: "2026-11-20T00:00:00Z")
            try db.watch(73, for: 1, position: 5_000, played: "2026-11-21T00:00:00Z")
            try rows(db)
        }
    }

    private func model(_ replica: Replica, _ profile: UID = 1) -> YouTubeModel {
        let client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport)
        let gate = gate
        return YouTubeModel(
            client: client, replica: replica,
            queue: ActionQueue(replica: replica, client: client, debounce: { await gate.wait() }), profileId: profile)
    }

    private func at(_ instant: String) -> Date { ISO8601DateFormatter().date(from: instant)! }

    func testAVideoCarriesItsChannelFileAndTheProfilesWatchState() async throws {
        let video = try await model(library()).video(70).video
        XCTAssertEqual(
            video,
            YouTubeVideo(
                id: 70, libraryId: 4, channelId: 60, channelTitle: "Workbench Weekly", title: "The dishwasher video",
                overview: "Bosch.", durationMs: 2_520_000, publishedOn: "2026-11-14", height: 1080, watched: false,
                positionMs: 60_000, lastPlayedAt: at("2026-11-20T00:00:00Z"), externalId: "vid70",
                sourceUrl: "https://www.youtube.com/watch?v=vid70", addedAt: at("2026-11-14T06:12:00Z")))
        let other = try await model(library(), 2).video(70).video
        XCTAssertEqual([other.positionMs], [0], "Robin's own state")
    }

    func testVideosSortFilterAndPageAsTheServerDoes() async throws {
        let youTube = model(try library())
        let orders: [(YouTubeVideoSort, [UID])] = [
            (.newest, [70, 73, 71, 74, 72]), (.oldest, [74, 71, 73, 70, 72]), (.title, [73, 71, 74, 70, 72]),
            (.channel, [73, 74, 70, 71, 72]), (.length, [70, 73, 71, 72, 74]), (.played, [73, 70, 71, 72, 74]),
        ]
        for (sort, ids) in orders {
            let page = try await youTube.videos(sort: sort)
            XCTAssertEqual(page.items.map(\.id), ids, sort.rawValue)
        }
        let channel = try await youTube.videos(sort: .oldest, channelId: 60, unwatched: true)
        XCTAssertEqual(channel.items.map(\.id), [70, 72])
        let found = try await youTube.videos(query: "crt")
        XCTAssertEqual(found.items.map(\.id), [71])
        let first = try await youTube.videos(limit: 2)
        XCTAssertEqual(first.items.map(\.id), [70, 73])
        XCTAssertEqual(first.nextOffset, 2)
        let last = try await youTube.videos(offset: 4, limit: 2)
        XCTAssertEqual(last.items.map(\.id), [72])
        XCTAssertNil(last.nextOffset)
    }

    func testTheDownloadedFilterKeepsWhatIsPlayableHereAlongsideUnwatched() async throws {
        let youTube = model(try library())
        let kept: Set<UID> = [70, 71, 60]
        let here = try await youTube.videos(onDevice: kept)
        XCTAssertEqual(here.items.map(\.id), [70, 71])
        let unwatched = try await youTube.videos(unwatched: true, onDevice: kept)
        XCTAssertEqual(unwatched.items.map(\.id), [70])
        let none = try await youTube.videos(onDevice: [])
        XCTAssertEqual(none.items.map(\.id), [])
        let off = try await youTube.videos()
        XCTAssertEqual(off.items.count, 5, "off, every video")
    }

    /// Avery starred Gears (73) and its channel, Clockwork Corner (61).
    func testInProgressAndFavoritesCombineAndTheCountIsOfEveryMatch() async throws {
        let youTube = model(
            try library { db in
                for item: UID in [73, 61] {
                    try db.execute(
                        sql: "INSERT INTO favorite VALUES (?, ?, ?)", arguments: [1 as UID, item, 1_800_000_000_000])
                }
            })
        let progress = try await youTube.videos(inProgress: true)
        XCTAssertEqual(progress.items.map(\.id), [70, 73])
        let starred = try await youTube.videos(favorites: true)
        XCTAssertEqual(starred.items.map(\.id), [73], "a starred channel stars none of its videos")
        let both = try await youTube.videos(channelId: 60, inProgress: true, favorites: true)
        XCTAssertEqual(both.items.map(\.id), [])
        let page = try await youTube.videos(unwatched: true, limit: 1)
        XCTAssertEqual([page.items.count, page.total], [1, 4])
        let total = try await youTube.videoTotal()
        XCTAssertEqual(total, 5)
    }

    func testChannelsWithVideosCountTheProfilesUnwatched() async throws {
        let youTube = model(try library())
        let channels = try await youTube.channels()
        XCTAssertEqual(channels.map(\.id), [61, 63, 60], "by title; Empty has no videos")
        XCTAssertEqual(
            channels[2],
            YouTubeChannel(
                id: 60, libraryId: 4, title: "Workbench Weekly", overview: "Shop talk.", videoCount: 3,
                unwatchedCount: 2, lastVideoOn: "2026-11-14", externalId: "UCwork",
                sourceUrl: "https://www.youtube.com/channel/UCwork", audience: .init(value1: .adults),
                shownAudience: .init(value1: .adults), addedAt: at("2026-01-01T00:00:00Z")))
        XCTAssertEqual(channels[1].sourceUrl, "https://www.youtube.com/playlist?list=PLabc")
        XCTAssertEqual(channels[0].audience?.value1, .kids)
        XCTAssertNil(channels[1].audience, "unmarked")
        XCTAssertEqual(channels[0].shownAudience.value1, .kids)
        XCTAssertEqual(channels[1].shownAudience.value1, .adults, "unmarked is for adults")
        let latest = try await youTube.channels(sort: .latest)
        XCTAssertEqual(latest.map(\.id), [60, 61, 63])
        let watched = model(try library { db in try db.watch(74, for: 1, watched: true) })
        let all = try await watched.channels()
        XCTAssertEqual(all.matching(.init(on: [.unwatched])).map(\.id), [61, 60], "Mixtapes' only video watched")
        XCTAssertEqual(all.matching(.init()).count, 3)
    }

    func testChannelHasItsVideosInTheChosenOrderAndAnEmptyOneIsFound() async throws {
        let youTube = model(try library())
        let detail = try await youTube.channel(60)
        XCTAssertEqual(detail.channel.title, "Workbench Weekly")
        XCTAssertEqual(detail.videos.map(\.id), [70, 71, 72])
        let oldest = try await youTube.channel(60, sort: .oldest)
        XCTAssertEqual(oldest.videos.map(\.id), [71, 70, 72])
        let empty = try await youTube.channel(62)
        XCTAssertEqual([empty.channel.videoCount, empty.videos.count], [0, 0])
    }

    func testVideoHasMoreFromItsChannelWithoutItself() async throws {
        let detail = try await model(library()).video(71)
        XCTAssertEqual(detail.moreFromChannel.map(\.id), [70, 72])
    }

    func testAVideosNeighborsAreItsChannelsVideosOldestFirstAndUnpublishedLast() async throws {
        let replica = try library()
        let first = try await model(replica).video(71)
        XCTAssertNil(first.previous)
        XCTAssertEqual(first.next?.id, 70)
        let middle = try await model(replica).video(70)
        XCTAssertEqual(middle.previous?.id, 71)
        XCTAssertEqual(middle.next?.id, 72)
        let last = try await model(replica).video(72)
        XCTAssertEqual(last.previous?.id, 70)
        XCTAssertNil(last.next)
        let alone = try await model(replica).video(74)
        XCTAssertNil(alone.previous)
        XCTAssertNil(alone.next)
    }

    func testAVideosNeighborsAreOnlyThoseTheProfileBrowses() async throws {
        let replica = try library { try $0.video(76, "Springs", channel: 61, published: "2026-11-13T00:00:00Z") }
        let avery = try await model(replica).video(73)
        XCTAssertEqual(avery.next?.id, 76)
        let robin = try await model(replica, 2).video(73)
        XCTAssertNil(robin.next, "Robin hides kids' channels, so opens 73 directly but browses neither")
    }

    func testAKidSeesOnlyChannelsForKidsAndHidingKidsBrowsesWithoutThem() async throws {
        let replica = try library()
        let kid = model(replica, 3)
        let kidChannels = try await kid.channels()
        XCTAssertEqual(kidChannels.map(\.id), [61])
        let kidVideos = try await kid.videos()
        XCTAssertEqual(kidVideos.items.map(\.id), [73])
        do {
            _ = try await kid.video(70)
            XCTFail("a video the kid may not see is not found")
        } catch {
            XCTAssertEqual(error as? AppError, .server("not found"))
        }
        let robin = model(replica, 2)
        let robinChannels = try await robin.channels()
        XCTAssertEqual(robinChannels.map(\.id), [63, 60])
        let opened = try await robin.video(73)
        XCTAssertEqual(opened.video.id, 73, "opened directly, as the server answers it")
        XCTAssertEqual(opened.moreFromChannel.map(\.id), [], "but not browsed")
    }

    func testMarkAllWatchedMarksEachVideoAtOnceAndQueuesTheChannelsCall() async throws {
        let replica = try library { db in
            // A change made after this one, on another device, stands.
            try db.execute(
                sql: "UPDATE watch_state SET changed_at = ? WHERE account_id = \(sqlID(1)) AND item_id = \(sqlID(70))",
                arguments: [Database.ms("2100-01-01T00:00:00Z")])
        }
        let youTube = model(replica)
        try await youTube.setWatched(true, channel: 60)
        XCTAssertTrue(transport.sent.isEmpty, "queued, not sent")
        let rows = try await replica.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT watched, position_ms, play_count, last_played_at = changed_at AS stamped
                    FROM watch_state WHERE account_id = \(sqlID(1))
                        AND item_id IN (\(sqlID(70)), \(sqlID(71)), \(sqlID(72))) ORDER BY item_id
                    """
            ).map { [$0["watched"], $0["position_ms"], $0["play_count"], $0["stamped"]] as [Int64] }
        }
        XCTAssertEqual(rows[0], [0, 60_000, 0, 0], "70 keeps the later change")
        XCTAssertEqual(rows[1], [1, 0, 0, 1], "an already watched one counts no play")
        XCTAssertEqual(rows[2], [1, 0, 1, 1])
        let action = try await replica.read { db in
            try Row.fetchOne(db, sql: "SELECT operation_id, path, body FROM queue.action").map {
                ($0["operation_id"] as String, $0["path"] as String, $0["body"] as Data)
            }
        }
        XCTAssertEqual(action?.0, "putYouTubeChannelWatchState")
        XCTAssertEqual(action?.1, "/profiles/\(UID.n(1))/youtube/channels/\(UID.n(60))/watch-state")
        let body = try JSONSerialization.jsonObject(with: action?.2 ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["watched"] as? Bool, true)
        XCTAssertNotNil(body?["at"])
        let touched = try await replica.read { db in
            try Row.fetchAll(db, sql: "SELECT table_name, key1, key2 FROM queue.action_touch ORDER BY key2")
                .map { "\($0["table_name"] as String) \($0["key1"] as String) \($0["key2"] as String)" }
        }
        XCTAssertEqual(touched, [70, 71, 72].map { "watch_state \(UID.n(1)) \(UID.n($0))" })
        let channel = try await youTube.channel(60).channel
        XCTAssertEqual(channel.unwatchedCount, 1)
        try await youTube.setWatched(false, channel: 60)
        let after = try await youTube.channel(60).channel
        XCTAssertEqual(after.unwatchedCount, 3, "70 was never marked; 71 and 72 are unmarked")
    }

    private let channelWatchState = "/profiles/\(UID.n(1))/youtube/channels/\(UID.n(60))/watch-state"

    /// A channel of more videos than an action may name, so marking it goes to the server at once.
    private func bigChannel() throws -> Replica {
        try library { db in
            for number in 1000..<(1000 + ActionQueue.touchedLimit) {
                try db.video(.n(number), "Clip \(number)", channel: 60)
            }
        }
    }

    func testMarkingAChannelTooBigToQueueIsSentAtOnce() async throws {
        transport.routes["PUT \(channelWatchState)"] = (.noContent, "")
        let replica = try bigChannel()
        try await model(replica).setWatched(true, channel: 60)
        XCTAssertEqual(transport.json(.put, channelWatchState)?["watched"] as? Bool, true)
        let queued = try await replica.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM queue.action") }
        XCTAssertEqual(queued, 0)
    }

    func testAForbiddenChannelMarkSentAtOnceThrowsTheServersMessage() async throws {
        transport.routes["PUT \(channelWatchState)"] = (
            .forbidden, Fixtures.error("forbidden", "Kids see no YouTube.")
        )
        do {
            try await model(bigChannel()).setWatched(true, channel: 60)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? AppError, .server("Kids see no YouTube."))
        }
    }

    func testTheAudienceIsSetOnTheChannelThroughTheQueue() async throws {
        let replica = try library()
        let model = model(replica)
        try await model.setAudience(.everyone, channel: 60)
        let detail = try await model.channel(60)
        XCTAssertEqual(detail.channel.audience?.value1, .everyone)
        let queued = try await replica.read {
            try String.fetchAll($0, sql: "SELECT operation_id || ' ' || path FROM queue.action")
        }
        XCTAssertEqual(queued, ["setAudience /items/\(UID.n(60))/audience"])
        let kidChannels = try await self.model(replica, 3).channels()
        XCTAssertEqual(kidChannels.map(\.id), [61, 60], "a kid sees a channel for everyone")
        let robinChannels = try await self.model(replica, 2).channels()
        XCTAssertEqual(robinChannels.map(\.id), [63, 60], "hiding kids' content still browses it")
    }

    func testAVideoPlaysAsAnItemWithItsTitleAndLength() {
        let item = Item(video: Fixtures.decode(Fixtures.video(70, "The dishwasher video"), as: YouTubeVideo.self))
        XCTAssertEqual(item.id, 70)
        XCTAssertEqual(Catalog.title(item), "The dishwasher video")
        XCTAssertEqual(item.metadata?.runtimeMinutes, 42)
    }

    func testPublishedReadsAsTheBoardsSay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-11-14T18:00:00Z")!
        let cases = [
            "2026-11-14": "today", "2026-11-13": "yesterday", "2026-11-11": "3 days ago", "2026-11-07": "last week",
            "2026-10-31": "2 weeks ago", "2026-10-10": "last month", "2026-08-01": "3 months ago",
            "2025-10-01": "last year", "2023-01-01": "3 years ago", "2026-11-20": "today", "garbage": "",
        ]
        for (day, want) in cases {
            XCTAssertEqual(Format.published(day, now: now, calendar: calendar), want, day)
        }
        let video = Fixtures.decode(Fixtures.video(70, "x", published: "2026-11-13"), as: YouTubeVideo.self)
        XCTAssertEqual(Format.video(video, now: now, calendar: calendar), "42m · yesterday · Workbench Weekly")
    }
}

extension YouTubeModelTests {
    /// A second Gears (75), on Workbench Weekly, shares 73's day published, day added and length.
    func testEveryVideoSortReversesWholePageByPageWithThoseLackingItsValueLast() async throws {
        let youTube = model(
            try library { db in
                try db.video(75, "Gears", channel: 60, published: "2026-11-12T00:00:00Z", durationMs: 900_000)
            })
        let orders: KeyValuePairs<LibrarySort, ([UID], [UID])> = [
            .newest: ([70, 75, 73, 71, 74, 72], [74, 71, 73, 75, 70, 72]),
            .title: ([73, 75, 71, 74, 70, 72], [72, 70, 74, 71, 75, 73]),
            .channel: ([73, 74, 70, 75, 71, 72], [71, 75, 70, 72, 74, 73]),
            .length: ([70, 73, 75, 71, 72, 74], [71, 75, 73, 70, 74, 72]),
            .recentlyPlayed: ([73, 70, 71, 72, 74, 75], [70, 73, 75, 74, 72, 71]),
        ]
        for (sort, (forward, backward)) in orders {
            let all = try await youTube.videos(sort: YouTubeVideoSort(sort))
            XCTAssertEqual(all.items.map(\.id), forward, "\(sort)")
            let paged = try await pagedIDs { offset in
                let page = try await youTube.videos(
                    sort: YouTubeVideoSort(sort), reversed: true, offset: offset, limit: 4)
                return (page.items.map(\.id), page.nextOffset)
            }
            XCTAssertEqual(paged, backward, "\(sort) reversed")
        }
        let oldest = try await youTube.videos(sort: .oldest)
        XCTAssertEqual(oldest.items.map(\.id), [74, 71, 73, 75, 70, 72], "Newest reversed is the listing's Oldest")
    }

    /// A second Mixtapes (64) shares 63's latest video day.
    func testEveryChannelSortReverses() async throws {
        let youTube = model(
            try library { db in
                try db.channel(64, "Mixtapes")
                try db.video(76, "Side B", channel: 64, published: "2026-11-01T00:00:00Z")
            })
        let orders: KeyValuePairs<LibrarySort, ([UID], [UID])> = [
            .title: ([61, 63, 64, 60], [60, 64, 63, 61]),
            .latestVideo: ([60, 61, 63, 64], [64, 63, 61, 60]),
        ]
        for (sort, (forward, backward)) in orders {
            let all = try await youTube.channels(sort: YouTubeChannelSort(sort))
            XCTAssertEqual(all.map(\.id), forward, "\(sort)")
            let reversed = try await youTube.channels(sort: YouTubeChannelSort(sort), reversed: true)
            XCTAssertEqual(reversed.map(\.id), backward, "\(sort) reversed")
        }
    }
}
