import Foundation
import GRDB
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class PlaylistSharesTests: XCTestCase {
    func testASharedPlaylistSaysWhoAndWhatTheProfileMayDo() {
        let decode = { (json: String) in Fixtures.decode(json, as: Playlist.self) }
        let own = decode(Fixtures.playlist(3, "Mine"))
        XCTAssertTrue(own.isOwned)
        XCTAssertTrue(own.isEditable)
        XCTAssertNil(own.sharedBy)
        let read = decode(Fixtures.playlist(4, "Theirs", access: "read", ownerName: "Ann"))
        XCTAssertFalse(read.isOwned)
        XCTAssertFalse(read.isEditable)
        XCTAssertEqual(read.sharedBy, "Shared by Ann")
        let write = decode(Fixtures.playlist(5, "Ours", access: "write", ownerName: "Ann"))
        XCTAssertFalse(write.isOwned)
        XCTAssertTrue(write.isEditable)
        let unknown = decode(Fixtures.playlist(6, "Theirs", access: "comment", ownerName: "Ann"))
        XCTAssertFalse(unknown.isEditable, "an access it does not know edits nothing")
        XCTAssertEqual(PlaylistShareAccess.unknown("comment").label, "")
    }

    func testAProfileOfAKindThisClientDoesNotKnowIsOfferedViewAlone() {
        let profile = ShareProfile(
            id: 4, name: "Sam", kind: .init(serverValue: "teen"), color: nil, household: nil, avatarUrl: nil)
        XCTAssertEqual(profile.choices, [.read])
        XCTAssertNil(profile.subtitle, "not called a kid either")
    }

    func testAKidGetsAPlaylistsViewOnlyForWhatIsSharedAndAddsToNone() async throws {
        let synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.account(2, "Kit", kind: "kid", movies: "PG")
            try db.card(9, "Ann")
            try db.playlist(3, "Theirs", owner: 9)
            try db.playlist(4, "Ours", owner: 9)
            try db.playlist(5, "Mine")
            try db.item(20, "movie", "Puddles", rating: "G")
            try db.edition(120, of: 20, ms: 60_000)
            try db.entry(30, in: 3, item: 20, rank: "a0")
            try db.share(3, with: 1, "read")
            try db.share(3, with: 2, "read")
            try db.share(4, with: 1, "write")
        }
        addTeardownBlock { await synced.remove() }
        let kid = synced.playlists(2, adult: false)
        await kid.load()
        XCTAssertTrue(kid.offersView(.movies))
        XCTAssertFalse(kid.offersView(.music))
        XCTAssertEqual(kid.editable(.movies).map(\.id), [])

        let adult = synced.playlists(1)
        await adult.load()
        XCTAssertTrue(adult.offersView(.music))
        XCTAssertEqual(adult.editable(.movies).map(\.id), [5, 4])
    }

    /// As the server's Access and listing, a share reaches a kid only while
    /// the playlist plays something the kid may see, and a kid only reads.
    func testAKidReadsOnlyASharedPlaylistOfSomethingItMaySee() async throws {
        let synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.account(2, "Kit", kind: "kid", movies: "PG")
            try db.card(9, "Ann")
            try db.item(20, "movie", "Puddles", rating: "G")
            try db.item(21, "movie", "Heat", rating: "R")
            try db.edition(120, of: 20, ms: 60_000)
            try db.edition(121, of: 21, ms: 60_000)
            try db.sees(2, 9)
            try db.playlist(3, "Late", owner: 9)
            try db.playlist(4, "Early", owner: 9)
            try db.entry(30, in: 3, item: 21, rank: "a0")
            try db.entry(31, in: 4, item: 20, rank: "a0")
            for playlist: UID in [3, 4] { try db.share(playlist, with: 1, "read") }
            try db.share(3, with: 2, "read")
            try db.share(4, with: 2, "write")
        }
        addTeardownBlock { await synced.remove() }
        let kid = synced.playlists(2, adult: false)
        await kid.load()
        XCTAssertEqual(kid.playlists.map(\.id), [4])
        XCTAssertEqual(kid.playlists.map(\.access), [.read], "whatever its share says")
        XCTAssertEqual(kid.playlists.map(\.ownerName), ["Ann"])
        let entries = await kid.entries(of: 3)
        XCTAssertNil(entries)
        let adult = synced.playlists(1)
        await adult.load()
        XCTAssertEqual(adult.playlists.map(\.id), [4, 3])
    }

    private var synced: SyncedReplica?

    override func tearDown() async throws { await synced?.remove() }

    /// Avery's playlist 3, Mix, in household 7, with `rows` added.
    private func model(
        _ routes: [String: (HTTPResponse.Status, String)], _ rows: @escaping (Database) throws -> Void = { _ in }
    ) throws -> (PlaylistSharesModel, RoutingTransport) {
        let synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.playlist(3, "Mix")
            try rows(db)
        }
        self.synced = synced
        synced.transport.routes = routes
        return (synced.playlists().shares(of: 3), synced.transport)
    }

    private static func household(_ id: UID, _ name: String, profiles: Int) -> String {
        #"{"id":"\#(id)","name":"\#(name)","profiles":\#(profiles)}"#
    }

    /// In household 7, Home, unless told otherwise.
    private static func candidate(
        _ id: UID, _ name: String, kind: String = "adult", household: UID = 7, householdName: String = "Home",
        color: String = "#2E6B5B", avatarUrl: String? = nil
    ) -> String {
        #"{"profileId":"\#(id)","name":"\#(name)","kind":"\#(kind)","householdId":"\#(household)","#
            + #""householdName":"\#(householdName)","color":"\#(color)""#
            + (avatarUrl.map { #","avatarUrl":"\#($0)""# } ?? "") + "}"
    }

    func testListsHouseholdsAndProfilesWithWhatEachMayDo() async throws {
        let (model, transport) = try model(
            [
                "GET /profiles/\(UID.n(1))/share-households": (
                    .ok,
                    Fixtures.page([
                        Self.household(7, "Mark’s household", profiles: 4),
                        Self.household(8, "Helga’s household", profiles: 1),
                    ])
                ),
                "GET /profiles/\(UID.n(1))/share-candidates": (
                    .ok,
                    Fixtures.page([
                        Self.candidate(
                            2, "Helga", household: 8, householdName: "Helga’s household", color: "#6B3A2E",
                            avatarUrl: "/api/v2/profiles/x/avatar"),
                        Self.candidate(4, "Jason", kind: "kid", household: 8, householdName: "Helga’s household"),
                        Self.candidate(5, "Pat", household: 9, householdName: "Helga’s household"),
                    ])
                ),
            ],
            { db in
                try db.household(7, "Mark’s household")
                try db.household(8, "Helga’s household")
                try db.householdShare(3, with: 7, "read")
                try db.shareCard(2, "Helga", household: 8, color: "#6B3A2E")
                try db.shareCard(9, "Gone", kind: "kid", household: 8)
                try db.share(3, with: 2, "write")
                try db.share(3, with: 9, "read")
                try db.sees(1, 2, 9)
            })
        await model.load()
        XCTAssertNil(model.error)
        XCTAssertEqual(
            transport.paths(.get),
            ["/profiles/\(UID.n(1))/share-households", "/profiles/\(UID.n(1))/share-candidates"],
            "the shares are the replica’s")
        XCTAssertEqual(model.households.map(\.name), ["Mark’s household", "Helga’s household"])
        XCTAssertEqual(model.households.map(\.profilesLabel), ["4 profiles", "1 profile"])
        XCTAssertEqual(model.households.map { model.access($0) }, [.read, nil])
        XCTAssertEqual(model.householdShares.map(\.name), ["Mark’s household"])
        XCTAssertEqual(
            model.profiles.map(\.name), ["Helga", "Jason", "Pat", "Gone"], "a share outside the candidates stays")
        XCTAssertEqual(
            model.profiles.map(\.subtitle),
            ["Helga’s household", "Helga’s household · Kid", nil, "Helga’s household · Kid"],
            "only a household of the owner’s is named, by id")
        XCTAssertEqual(
            model.profiles.map(\.rgb), [0x6B3A2E, 0x2E6B5B, 0x2E6B5B, ProfilePalette.placeholder(UID.n(9))],
            "a share with no color of its own wears its id’s, as the server’s")
        XCTAssertEqual(model.profiles.first?.face.avatarUrl, "/api/v2/profiles/x/avatar")
        XCTAssertEqual(model.profiles.map { model.access($0) }, [.write, nil, nil, .read])
        XCTAssertEqual(model.profiles.map(\.choices), [[.read, .write], [.read], [.read, .write], [.read]])
        XCTAssertEqual(PlaylistShareAccess?.none.label, "Not shared")
        XCTAssertEqual(PlaylistShareAccess?.some(.write).label, "Can edit")
    }

    /// As the server's labels: the household a profile shares with the owner, the owner's own first, else its own.
    func testOfflineTheCurrentSharesStillShowLabeledByTheHouseholdTheyShare() async throws {
        let (model, transport) = try model([:]) { db in
            try db.household(7, "Home")
            try db.household(8, "Away")
            try db.shareCard(2, "Sam", household: 8)
            try db.execute(sql: "INSERT INTO household_member VALUES (?, ?)", arguments: [UID.n(7), UID.n(2)])
            try db.shareCard(4, "Ann", household: 8)
            try db.share(3, with: 4, "read")
            try db.share(3, with: 2, "write")
            try db.householdShare(3, with: 8, "write")
            try db.sees(1, 2, 4)
        }
        transport.failure = URLError(.notConnectedToInternet)
        await model.load()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.shares.map(\.name), ["Ann", "Sam"])
        XCTAssertEqual(model.shares.map(\.householdId), [UID.n(8), UID.n(7)])
        XCTAssertEqual(model.shares.map(\.access), [.read, .write])
        XCTAssertEqual(model.profiles.map(\.name), ["Ann", "Sam"])
        XCTAssertEqual(model.householdShares.map(\.householdId), [UID.n(8)])
        XCTAssertEqual(model.householdShares.map(\.access), [.write])
    }

    func testOneHouseholdGoesUnnamed() async throws {
        let (model, _) = try model([
            "GET /profiles/\(UID.n(1))/share-households": (
                .ok, Fixtures.page([Self.household(7, "Home", profiles: 3)])
            ),
            "GET /profiles/\(UID.n(1))/share-candidates": (
                .ok,
                Fixtures.page([
                    Self.candidate(2, "Sam"),
                    Self.candidate(4, "Jason", kind: "kid"),
                ])
            ),
        ])
        await model.load()
        XCTAssertEqual(model.profiles.map(\.subtitle), [nil, "Kid"])
    }

    func testEachChangeIsQueuedAndShowsAtOnce() async throws {
        let (model, transport) = try model([
            "GET /profiles/\(UID.n(1))/share-households": (
                .ok, Fixtures.page([Self.household(7, "Home", profiles: 3)])
            ),
            "GET /profiles/\(UID.n(1))/share-candidates": (
                .ok, Fixtures.page([Self.candidate(2, "Sam", color: "#6B3A2E")])
            ),
        ]) { try $0.sees(1, 2) }
        await model.load()
        let synced = try XCTUnwrap(synced)
        let home = model.households[0]
        let sam = model.profiles[0]
        let loaded = transport.sent.count

        await model.set(home, to: .read)
        XCTAssertEqual(model.access(home), .read)
        XCTAssertEqual(try synced.lastBody()?["householdId"] as? String, UID.n(7).description)
        XCTAssertEqual(try synced.lastBody()?["access"] as? String, "read")
        XCTAssertEqual(try synced.lastTouched(), ["playlist_household_share \(UID.n(3)) \(UID.n(7))"])
        await model.set(home, to: .write)
        XCTAssertEqual(model.access(home), .write)
        XCTAssertEqual(try synced.lastBody()?["access"] as? String, "write")
        await model.set(home, to: nil)
        XCTAssertNil(model.access(home))

        await model.set(sam, to: .read)
        XCTAssertEqual(model.access(sam), .read)
        XCTAssertEqual(try synced.lastBody()?["profileId"] as? String, UID.n(2).description)
        XCTAssertEqual(model.shares.map(\.name), ["Sam"])
        XCTAssertEqual(model.shares.map(\.color), ["#6B3A2E"])
        let local: [String] = try await synced.read(
            "SELECT access FROM playlist_share WHERE playlist_id = \(sqlID(3)) AND account_id = \(sqlID(2))")
        XCTAssertEqual(local, ["read"])
        await model.set(sam, to: .write)
        XCTAssertEqual(model.access(sam), .write)
        await model.set(sam, to: nil)
        XCTAssertNil(model.access(sam))
        XCTAssertEqual(model.profiles.map(\.name), ["Sam"], "still a candidate")

        let queued = try synced.queued()
        let path = "/profiles/\(UID.n(1))/playlists/\(UID.n(3))"
        XCTAssertEqual(
            queued,
            [
                "createPlaylistHouseholdShare POST \(path)/household-shares",
                "replacePlaylistHouseholdShare PUT \(path)/household-shares/\(UID.n(7))",
                "deletePlaylistHouseholdShare DELETE \(path)/household-shares/\(UID.n(7))",
                "createPlaylistShare POST \(path)/shares",
                "replacePlaylistShare PUT \(path)/shares/\(UID.n(2))",
                "deletePlaylistShare DELETE \(path)/shares/\(UID.n(2))",
            ])
        XCTAssertEqual(transport.sent.count, loaded, "nothing goes until the queue flushes")
        XCTAssertNil(model.error)
    }
}

extension Database {
    func household(_ id: UID, _ name: String) throws {
        try execute(
            sql: "INSERT INTO household(id, name, adult_id, created_at, modified_at) VALUES (?, ?, ?, 0, 0)",
            arguments: [id, name, UID.n(1)])
    }

    /// Another profile a playlist is shared with, at home in `household`, with `color` as the server stores it.
    func shareCard(_ id: UID, _ name: String, kind: String = "adult", household: UID, color: String? = nil) throws {
        try execute(
            sql: "INSERT INTO account_card(id, name, kind, color, household_id, pending) VALUES (?, ?, ?, ?, ?, 0)",
            arguments: [id, name, kind, color, household])
    }
}
