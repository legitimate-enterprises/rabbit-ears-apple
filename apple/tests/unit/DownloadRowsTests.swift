import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// What a download target stands for, expanded from the replica as the
/// server expands it, of what the profile may open.
final class DownloadRowsTests: XCTestCase {
    var fixture: ReplicaFixture!

    override func setUp() { fixture = ReplicaFixture() }

    override func tearDown() { fixture.remove() }

    /// Avery an adult (1) and Kit a kid to PG and TV-Y (3). Alpha (10) has
    /// Season 2 (12) with episode 121, Season 1 (11) with episodes 112 and
    /// 111, and the special 131 in Specials (13); the R movie Heat (20) and
    /// Dune (21) are in Picks (40). Radiohead (50) has Kid A (51, 2000)
    /// with songs 2 and 1, and In Rainbows (52, 2007) with song 3; Bjork
    /// performs on Kid A's song 1. Shop (60) has videos 62, published
    /// later, and 61.
    private func library() throws -> Replica {
        try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.account(3, "Kit", kind: "kid", movies: "PG", tv: "TV-Y")
            try db.item(10, "show", "Alpha", rating: "TV-Y")
            try db.item(12, "season", "Season 2", parent: 10, season: 2)
            try db.item(121, "episode", "Two", parent: 12, season: 2, episode: 1)
            try db.item(11, "season", "Season 1", parent: 10, season: 1)
            try db.item(112, "episode", "B", parent: 11, season: 1, episode: 2)
            try db.item(111, "episode", "A", parent: 11, season: 1, episode: 1)
            try db.item(13, "season", "Specials", parent: 10, season: 0)
            try db.item(131, "episode", "Special", parent: 13, season: 0, episode: 1)
            try db.item(20, "movie", "Heat", rating: "R", year: 1995)
            try db.item(21, "movie", "Dune", rating: "PG", year: 2021)
            try db.collection(40, "Picks", movies: [21, 20])
            try db.library(3, "music")
            try db.artist(50, "Radiohead")
            try db.artist(55, "Bjork")
            try db.album(51, "Kid A", artist: 50, year: 2000)
            try db.song(2, "Two", album: 51, track: 2)
            try db.song(1, "One", album: 51, track: 1, performer: 55)
            try db.album(52, "In Rainbows", artist: 50, year: 2007)
            try db.song(3, "Three", album: 52, track: 1)
            try db.library(4, "youtube")
            try db.channel(60, "Shop")
            try db.video(61, "Old", channel: 60, published: "2026-01-01T00:00:00Z")
            try db.video(62, "New", channel: 60, published: "2026-02-01T00:00:00Z")
            try db.playlist(70, "Mix")
            try db.entry(71, in: 70, item: 21, rank: "a0")
            try db.entry(72, in: 70, item: 11, rank: "a1")
        }
    }

    private func ids(_ target: DownloadTarget, profile: UID = 1, _ replica: Replica) async throws -> [UID]? {
        try await replica.read { try DownloadRows.titles(of: target, profile: profile, $0) }?.map(\.itemId)
    }

    func testAContainerStandsForItsTitlesInPlayOrder() async throws {
        let replica = try library()
        let show = try await ids(.show(10), replica)
        XCTAssertEqual(show, [111, 112, 121, 131], "by season, specials last")
        let season = try await ids(.show(11), replica)
        XCTAssertEqual(season, [111, 112])
        let artist = try await ids(.album(50), replica)
        XCTAssertEqual(artist, [3, 1, 2], "newest album first, each by track")
        let performer = try await ids(.album(55), replica)
        XCTAssertEqual(performer, [1], "an artist's songs on another's album")
        let channel = try await ids(.init(scope: .item, id: 60, name: "Shop", standing: true), replica)
        XCTAssertEqual(channel, [61, 62], "oldest first")
        let collection = try await ids(.init(scope: .collection, id: 40, name: "Picks", standing: true), replica)
        XCTAssertEqual(collection, [20, 21], "by release")
        let playlist = try await ids(.playlist(70), replica)
        XCTAssertEqual(playlist, [21, 111, 112], "its entries in order, each container expanded")
    }

    func testATitleStandsForItselfWithTheEditionAskedFor() async throws {
        let replica = try library()
        let target = DownloadTarget(scope: .item, id: 21, name: "Dune", standing: false, editionId: 9)
        let titles = try await replica.read { try DownloadRows.titles(of: target, profile: 1, $0) }
        XCTAssertEqual(titles, [.init(itemId: 21, editionId: 9, libraryId: 1, kind: .movie)])
        let song = try await replica.read { try DownloadRows.titles(of: .album(1), profile: 1, $0) }
        XCTAssertEqual(song, [.init(itemId: 1, editionId: nil, libraryId: 3, kind: .song)])
    }

    func testOnlyWhatTheProfileMayOpenAndATargetItMayNotSeeIsGone() async throws {
        let replica = try library()
        let collection = try await ids(
            .init(scope: .collection, id: 40, name: "Picks", standing: true), profile: 3, replica)
        XCTAssertEqual(collection, [21], "Heat is over Kit's ceiling")
        let heat = try await ids(.title(20), profile: 3, replica)
        XCTAssertNil(heat)
        let playlist = try await ids(.playlist(70), profile: 3, replica)
        XCTAssertNil(playlist, "a playlist neither its nor shared with it")
        let nothing = try await ids(.show(99), replica)
        XCTAssertNil(nothing)
    }
}
