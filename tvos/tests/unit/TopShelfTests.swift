import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class TopShelfTests: XCTestCase {
    let adult = Fixtures.decode(Fixtures.adult, as: Account.self)
    let kid = Fixtures.decode(Fixtures.kid, as: Account.self)

    func testOwnerIsTheActiveProfileUnlessItHasAPin() {
        let profiles = [adult, kid]
        XCTAssertEqual(TopShelf.owner(phase: .browsing, active: adult, profiles: profiles, shown: nil), adult.id)
        XCTAssertNil(TopShelf.owner(phase: .browsing, active: kid, profiles: profiles, shown: adult.id), "PIN")
    }

    func testOwnerWithNoActiveProfileIsTheOneShownWhileItIsHereWithoutAPin() {
        let profiles = [adult, kid]
        XCTAssertEqual(
            TopShelf.owner(phase: .choosingProfile, active: nil, profiles: profiles, shown: adult.id), adult.id)
        XCTAssertNil(TopShelf.owner(phase: .choosingProfile, active: nil, profiles: profiles, shown: nil))
        XCTAssertNil(
            TopShelf.owner(phase: .choosingProfile, active: nil, profiles: [kid], shown: adult.id), "moved household")
        var pinned = adult
        pinned.hasPin = true
        XCTAssertNil(
            TopShelf.owner(phase: .choosingProfile, active: nil, profiles: [pinned], shown: adult.id), "PIN set")
    }

    func testSignedOutShowsNothingAndStartingOrUnreachableKeepsWhatShows() {
        XCTAssertNil(TopShelf.owner(phase: .signedOut, active: nil, profiles: [adult], shown: adult.id))
        XCTAssertEqual(TopShelf.owner(phase: .starting, active: nil, profiles: [], shown: adult.id), adult.id)
        XCTAssertEqual(TopShelf.owner(phase: .unreachable, active: nil, profiles: [], shown: adult.id), adult.id)
    }

    private func item(_ id: UID, _ kind: String, _ title: String, parent: UID? = nil) -> Item {
        Fixtures.decode(Fixtures.item(id, kind, title, parent: parent), as: Item.self)
    }

    func testSnapshotIsHomesTwoRowsInOrderWithLinksForTheProfile() throws {
        let show = item(10, "show", "Show")
        let season = item(11, "season", "Season 1", parent: 10)
        let episode = item(12, "episode", "Pilot", parent: 11)
        let movie = item(20, "movie", "Movie")
        let other = item(21, "movie", "Other")
        let catalog = Catalog(items: [show, season, episode, movie, other])
        let video = Fixtures.decode(Fixtures.video(30, "Video"), as: YouTubeVideo.self)
        let rows = [
            HomeRow(kind: .continueWatching, entries: [.init(item: movie), .init(video: video), .init(item: episode)]),
            HomeRow(kind: .recentlyAdded, entries: [.init(item: other)]),
            HomeRow(kind: .nextUp, entries: [.init(item: episode)]),
        ]
        let snapshot = try XCTUnwrap(TopShelf.snapshot(rows, catalog, profile: adult))
        XCTAssertEqual(snapshot.profileId, adult.id.description)
        XCTAssertEqual(snapshot.sections.map(\.title), ["Continue Watching", "Up Next"])
        XCTAssertEqual(snapshot.sections[0].entries.map(\.title), ["Movie", "Show"])
        XCTAssertEqual(snapshot.sections[0].entries.map(\.art), ["backdrop", "poster"])
        let pilot = snapshot.sections[1].entries[0]
        XCTAssertEqual(pilot.itemId, UID.n(12).description)
        XCTAssertEqual(pilot.play.absoluteString, "rabbit-ears://play/\(UID.n(12))?profile=\(adult.id)")
        XCTAssertEqual(pilot.open.absoluteString, "rabbit-ears://item/\(UID.n(12))?profile=\(adult.id)")
    }

    func testSnapshotOfAProfileWithAPinIsNothingAndEmptyRowsAreLeftOut() {
        let movie = item(20, "movie", "Movie")
        XCTAssertNil(
            TopShelf.snapshot([HomeRow(kind: .nextUp, entries: [.init(item: movie)])], Catalog(), profile: kid))
        XCTAssertEqual(TopShelf.snapshot([], Catalog(), profile: adult)?.sections, [])
    }
}

@MainActor
final class TopShelfStoreTests: XCTestCase {
    var folder: URL!
    var changes = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "TopShelf \(UUID().uuidString)")
        changes = 0
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func store() -> TopShelfStore { TopShelfStore(folder: folder) { [weak self] in self?.changes += 1 } }

    private func snapshot(_ profile: UID, _ items: [UID]) -> TopShelfSnapshot {
        TopShelfSnapshot(
            profileId: profile.description,
            sections: [
                .init(
                    title: "Up Next",
                    entries: items.map {
                        .init(
                            itemId: $0.description, title: "T", art: "backdrop",
                            play: DeepLink(route: .play, itemId: $0, profileId: profile).url,
                            open: DeepLink(route: .item, itemId: $0, profileId: profile).url)
                    })
            ])
    }

    private func files() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    func testPublishWritesTheOwnersSnapshotAndArtAndDropsArtNoLongerNamed() async {
        let shelf = store()
        shelf.keep(only: 1)
        await shelf.publish(snapshot(1, [20, 21])) { _, _ in Data([1]) }
        XCTAssertEqual(TopShelfSnapshot.read(from: folder), snapshot(1, [20, 21]))
        XCTAssertEqual(files(), ["snapshot.json", "\(UID.n(20))-backdrop.jpg", "\(UID.n(21))-backdrop.jpg"])
        // Unreachable: no art comes, and what was saved stays.
        await shelf.publish(snapshot(1, [21])) { _, _ in nil }
        XCTAssertEqual(files(), ["snapshot.json", "\(UID.n(21))-backdrop.jpg"])
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(store().shown, UID.n(1), "read back on the next launch")
    }

    func testAnotherProfilesSnapshotIsNeverWrittenAndIsClearedAtOnce() async {
        let shelf = store()
        shelf.keep(only: 1)
        await shelf.publish(snapshot(2, [20])) { _, _ in Data([1]) }
        XCTAssertNil(TopShelfSnapshot.read(from: folder))
        await shelf.publish(snapshot(1, [20])) { _, _ in Data([1]) }
        shelf.keep(only: nil)
        XCTAssertEqual(files(), [])
        XCTAssertNil(shelf.shown)
        XCTAssertEqual(changes, 2)
        shelf.keep(only: nil)
        XCTAssertEqual(changes, 2, "nothing to clear")
    }
}
