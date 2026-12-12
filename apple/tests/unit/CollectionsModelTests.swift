import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Fixtures {
    static func collection(_ id: UID, _ name: String, count: Int = 0) -> String {
        #"{"id":"\#(id)","name":"\#(name)","movieCount":\#(count),"tmdbId":600,"#
            + #""unwatchedCount":\#(count),"inProgress":false,"#
            + #""overview":"Three of them.","createdAt":"2026-01-01T00:00:00Z","modifiedAt":"2026-01-01T00:00:00Z"}"#
    }
}

@MainActor
final class CollectionsModelTests: XCTestCase {
    var synced: SyncedReplica!
    var model: CollectionsModel!

    /// TMDB's Comet saga (6, three movies), Solo (5, one), Rainy days (8)
    /// and Late nights (9, nothing under R). Kit (2) is a kid under PG.
    override func setUp() async throws {
        synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.account(2, "Kit", kind: "kid", movies: "PG")
            try db.item(10, "movie", "Comet", rating: "PG", year: 2016)
            try db.item(11, "movie", "Comet II", rating: "R", year: 2019)
            try db.item(12, "movie", "Comet III", rating: "PG", year: 2012)
            try db.item(13, "movie", "Puddles", rating: "G")
            try db.item(14, "movie", "Night Owl", rating: "R")
            try db.collection(6, "Comet saga")
            try db.collection(5, "Solo")
            try db.collection(8, "Rainy days")
            try db.collection(9, "Late nights")
            for movie: UID in [10, 11, 12] { try db.collect(movie, in: 6) }
            try db.collect(13, in: 5)
            for movie: UID in [13, 11] { try db.collect(movie, in: 8) }
            for movie: UID in [11, 14] { try db.collect(movie, in: 9) }
        }
        addTeardownBlock { [synced] in await synced?.remove() }
        model = synced.collections()
        await model.load()
    }

    /// The spec's maxLength counts code points, so a playlist's and a
    /// station's name is cut to 100 of them between characters.
    func testANameIsCutToTheServersLengthInWholeCharacters() async throws {
        let family = "👨‍👩‍👧‍👦"
        let name = String(repeating: family, count: 100)
        let cut = String(repeating: family, count: 14)
        XCTAssertEqual(family.unicodeScalars.count, 7)
        XCTAssertEqual(name.prefix(scalars: 100), cut)
        XCTAssertEqual("ab".prefix(scalars: 100), "ab")

        let playlist = await synced.playlists().create(name: name, kind: .movies)
        XCTAssertEqual(playlist?.name, cut)
        var station = StationForm(kind: .movies)
        station.name = name
        XCTAssertEqual(station.input?.name, cut)
    }

    func testLoadsWhatTheProfileMaySeeByName() async {
        XCTAssertEqual(model.collections.map(\.id), [6, 9, 8], "Solo holds too few to show")
        XCTAssertEqual(model.collections.map(\.summary), ["3 movies", "2 movies", "2 movies"])
        XCTAssertEqual(model.collections.map(\.tmdbId), [600, 900, 800])
        XCTAssertEqual(model.collections.first?.overview, "Three of them.")
        XCTAssertNil(model.error)

        let kid = synced.collections(2)
        await kid.load()
        XCTAssertEqual(kid.collections.map(\.id), [6, 8], "a kid sees none without a movie it may see")
        XCTAssertEqual(kid.collections.map(\.movieCount), [2, 1])
    }

    func testACollectionCarriesWhatTheProfileHasWatchedForItsDot() async throws {
        try await synced.replica.write { db in
            try db.watch(10, for: 1, watched: true)
            try db.watch(12, for: 1, position: 600_000)
            try db.watch(13, for: 1, watched: true)
            try db.watch(11, for: 2, watched: true)
        }
        await model.load()
        let found = Dictionary(uniqueKeysWithValues: model.collections.map { ($0.id, $0) })
        func dot(_ id: UID) -> WatchStatus? {
            found[id].map { WatchStatus(unwatched: $0.unwatchedCount, of: $0.movieCount, inProgress: $0.inProgress) }
        }
        XCTAssertEqual(found[6]?.unwatchedCount, 2)
        XCTAssertEqual(found[6]?.inProgress, true)
        XCTAssertEqual(dot(6), .partial, "one watched, one in progress")
        XCTAssertEqual(found[8]?.unwatchedCount, 1, "Puddles watched, Comet II not")
        XCTAssertEqual(found[8]?.inProgress, false)
        XCTAssertEqual(dot(8), .partial)
        XCTAssertEqual(found[9]?.unwatchedCount, 2, "another profile's watch is not this one's")
        XCTAssertEqual(dot(9), .unwatched)

        let kid = synced.collections(2)
        await kid.load()
        XCTAssertEqual(kid.collections.map(\.unwatchedCount), [2, 1], "Comet and Comet III; Puddles")
        XCTAssertEqual(kid.collections.map(\.inProgress), [false, false])
        synced.replica.viewer = 1  // Avery is active again.

        try await synced.replica.write { db in
            try db.watch(11, for: 1, watched: true)
        }
        await model.load()
        XCTAssertEqual(
            model.collections.first { $0.id == 8 }.map {
                WatchStatus(unwatched: $0.unwatchedCount, of: $0.movieCount, inProgress: $0.inProgress)
            }, .watched, "every movie watched shows no mark")
    }

    func testMoviesComeInReleaseOrderAndOnlyThoseTheProfileMaySee() async throws {
        let read = await model.movies(of: 6)
        XCTAssertEqual(try XCTUnwrap(read).map(\.id), [12, 10, 11])
        let kid = synced.collections(2)
        let seen = await kid.movies(of: 6)
        XCTAssertEqual(seen?.map(\.id), [12, 10])
        let unreadable = await kid.movies(of: 9)
        XCTAssertNil(unreadable, "one the kid may not see")
        XCTAssertNotNil(kid.error)
    }

    func testACollectionReachedByALinkIsReadWithItsMovies() async {
        let fresh = synced.collections()
        let read = await fresh.movies(of: 8)
        XCTAssertEqual(read?.map(\.id), [11, 13], "one with no year last")
        XCTAssertEqual(fresh.collections.map(\.name), ["Rainy days"])
    }

    func testAMoviesCollectionsAreThoseHoldingItThatTheProfileMaySee() async {
        let named = await model.collections(of: 13)
        XCTAssertEqual(named.map(\.name), ["Rainy days"], "Solo holds too few to show")
        let comet = await model.collections(of: 11)
        XCTAssertEqual(comet.map(\.name), ["Comet saga", "Late nights", "Rainy days"])
        let kid = await synced.collections(2).collections(of: 11)
        XCTAssertEqual(kid, [], "a movie the profile may not open names none")
    }
}
