import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Each list's sort, kept per profile across launches, and its filters, kept until the app quits.
@MainActor
final class ListControlsTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "ListControlsTests \(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testEachListOffersItsSortsDefaultFirstAndArtistsNone() {
        XCTAssertEqual(LibraryList.movies.sorts.map(\.title), ["Recently added", "Title", "Released", "Last watched"])
        XCTAssertEqual(LibraryList.albums.sorts.map(\.title), ["Recently added", "Title", "Artist", "Year"])
        XCTAssertEqual(LibraryList.artists.sorts, [])
        XCTAssertEqual(LibraryList.songs.sorts.map(\.title), ["Title", "Artist", "Album", "Recently added"])
        XCTAssertEqual(
            LibraryList.videos.sorts.map(\.title), ["Newest", "Title", "Channel", "Length", "Recently played"])
        XCTAssertEqual(LibraryList.channels.sorts.map(\.title), ["Title", "Latest video"])
    }

    func testOnlyTheNamedSortsRunAToZByDefault() {
        let ascending = LibrarySort.allCases.filter(\.ascending)
        XCTAssertEqual(ascending, [.title, .artist, .album, .channel])
    }

    func testTheDirectionIsRememberedPerProfileAndListAcrossLaunches() {
        let controls = ListControls(defaults: defaults)
        XCTAssertFalse(controls.reversed(.movies, profile: 1))
        controls.choose(.recentlyAdded, .movies, profile: 1)
        XCTAssertEqual(controls.sort(.movies, profile: 1), .recentlyAdded)
        XCTAssertTrue(controls.reversed(.movies, profile: 1), "choosing the current sort flips it")
        XCTAssertFalse(controls.reversed(.shows, profile: 1), "another list keeps its own")
        XCTAssertFalse(controls.reversed(.movies, profile: 2), "another profile keeps its own")
        let relaunched = ListControls(defaults: defaults)
        XCTAssertEqual(relaunched.sort(.movies, profile: 1), .recentlyAdded)
        XCTAssertTrue(relaunched.reversed(.movies, profile: 1))
        relaunched.choose(.title, .movies, profile: 1)
        XCTAssertEqual(relaunched.sort(.movies, profile: 1), .title)
        XCTAssertFalse(relaunched.reversed(.movies, profile: 1), "another sort starts in its own direction")
        relaunched.choose(.title, .movies, profile: 1)
        relaunched.choose(.title, .movies, profile: 1)
        XCTAssertFalse(relaunched.reversed(.movies, profile: 1), "flipped twice")
        relaunched.choose(.title, .movies, profile: 1)
        relaunched.setSort(.title, .movies, profile: 1)
        XCTAssertFalse(ListControls(defaults: defaults).reversed(.movies, profile: 1), "setting a sort resets it")
    }

    func testAStoredOldestReadsAsNewestReversed() {
        defaults.set("oldest", forKey: ListControls.key(.videos, 1))
        defaults.set("oldest", forKey: ListControls.key(.albums, 1))
        let controls = ListControls(defaults: defaults)
        XCTAssertEqual(controls.sort(.videos, profile: 1), .newest)
        XCTAssertTrue(controls.reversed(.videos, profile: 1))
        XCTAssertEqual(controls.sort(.albums, profile: 1), .recentlyAdded, "no list but Videos offered it")
        XCTAssertFalse(controls.reversed(.albums, profile: 1))
        controls.choose(.newest, .videos, profile: 1)
        XCTAssertFalse(ListControls(defaults: defaults).reversed(.videos, profile: 1), "flipped back, and kept")
    }

    func testASortTheListDoesNotOfferReadsInItsDefaultDirection() {
        let controls = ListControls(defaults: defaults)
        controls.choose(.title, .songs, profile: 1)
        XCTAssertTrue(controls.reversed(.songs, profile: 1), "Title is Songs' default, so the tap flips it")
        defaults.set("gone", forKey: ListControls.key(.songs, 1))
        let relaunched = ListControls(defaults: defaults)
        XCTAssertEqual(relaunched.sort(.songs, profile: 1), .title)
        XCTAssertFalse(relaunched.reversed(.songs, profile: 1))
    }

    func testEachSortIsTheListingsOwnKey() {
        XCTAssertEqual(MusicAlbumSort(.recentlyAdded), .added)
        XCTAssertEqual(MusicAlbumSort(.year), .year)
        XCTAssertEqual(MusicSongSort(.album), .album)
        XCTAssertEqual(YouTubeVideoSort(.recentlyPlayed), .played)
        XCTAssertEqual(YouTubeVideoSort(.length), .length)
        XCTAssertEqual(YouTubeChannelSort(.latestVideo), .latest)
        for list in LibraryList.allCases where list != .movies && list != .shows {
            for sort in list.sorts {
                let known: Bool =
                    switch list {
                    case .albums: MusicAlbumSort(rawValue: sort.key) != nil
                    case .songs: MusicSongSort(rawValue: sort.key) != nil
                    case .videos: YouTubeVideoSort(rawValue: sort.key) != nil
                    default: YouTubeChannelSort(rawValue: sort.key) != nil
                    }
                XCTAssertTrue(known, "\(list) \(sort)")
            }
        }
    }

    func testEachListOffersItsFiltersAndDownloadedWhereKept() {
        XCTAssertEqual(
            LibraryList.movies.filters(downloads: true), [.unwatched, .inProgress, .favorites, .downloaded])
        XCTAssertEqual(LibraryList.shows.filters(downloads: false), [.unwatched, .inProgress, .favorites])
        XCTAssertEqual(LibraryList.songs.filters(downloads: true), [.favorites, .downloaded])
        XCTAssertEqual(LibraryList.videos.filters(downloads: false), [.unwatched, .inProgress, .favorites])
        XCTAssertEqual(LibraryList.channels.filters(downloads: true), [.unwatched], "no star on a channel")
        XCTAssertEqual(LibraryList.artists.pick, .genre)
        XCTAssertEqual(LibraryList.videos.pick, .channel)
        XCTAssertNil(LibraryList.channels.pick)
        XCTAssertEqual(ListPick.genre.any, "Any genre")
        XCTAssertEqual(ListPick.channel.any, "Any channel")
        XCTAssertEqual(ListPick.genre.label("Comedy"), "Genre: Comedy")
        XCTAssertEqual(ListPick.genre.label(nil), "Genre")
    }

    func testTheForPickOffersEachAudienceAndIsAnAdultsOnMoviesAndShows() {
        XCTAssertEqual(ListFor.options, [nil, .adults, .everyone, .kids])
        XCTAssertEqual(ListFor.options.map(ListFor.name), ["Anyone", "Adults", "Everyone", "Kids"])
        XCTAssertEqual(ListFor.label(nil), "For")
        XCTAssertEqual(ListFor.label(.kids), "For: Kids")
        for list in LibraryList.allCases {
            let offered = list == .movies || list == .shows
            XCTAssertEqual(list.offersAudience(adult: true), offered, "\(list)")
            XCTAssertFalse(list.offersAudience(adult: false), "\(list) for a kid")
        }
    }

    func testForCountsAndSummarizesWithTheOtherFilters() {
        var filters = ListFilters(on: [.unwatched], pick: 7, audience: .kids)
        XCTAssertEqual(filters.count, 3)
        XCTAssertEqual(filters.summary([.unwatched], pickName: "Comedy"), "Unwatched · Comedy · Kids")
        filters.pick = nil
        filters.on = []
        XCTAssertEqual(filters.summary([.unwatched], pickName: nil), "Kids")
        filters.audience = nil
        XCTAssertTrue(filters.isEmpty)
    }

    func testTheSortIsRememberedPerProfileAndListAcrossLaunches() {
        let controls = ListControls(defaults: defaults)
        XCTAssertEqual(controls.sort(.movies, profile: 1), .recentlyAdded)
        XCTAssertEqual(controls.sort(.songs, profile: 1), .title)
        controls.setSort(.title, .movies, profile: 1)
        XCTAssertEqual(controls.sort(.movies, profile: 1), .title)
        XCTAssertEqual(controls.sort(.shows, profile: 1), .recentlyAdded, "another list keeps its own")
        XCTAssertEqual(controls.sort(.movies, profile: 2), .recentlyAdded, "another profile keeps its own")
        let relaunched = ListControls(defaults: defaults)
        XCTAssertEqual(relaunched.sort(.movies, profile: 1), .title)
    }

    func testASortTheListDoesNotOfferReadsAsItsDefault() {
        defaults.set("newest", forKey: ListControls.key(.albums, 1))
        defaults.set("gone", forKey: ListControls.key(.songs, 1))
        let controls = ListControls(defaults: defaults)
        XCTAssertEqual(controls.sort(.albums, profile: 1), .recentlyAdded)
        XCTAssertEqual(controls.sort(.songs, profile: 1), .title)
    }

    func testFiltersLastUntilTheAppQuits() {
        let controls = ListControls(defaults: defaults)
        controls.setFilters(.init(on: [.unwatched], pick: 5), .movies, profile: 1)
        XCTAssertEqual(controls.filters(.movies, profile: 1), .init(on: [.unwatched], pick: 5))
        XCTAssertEqual(controls.filters(.shows, profile: 1), .init())
        XCTAssertEqual(controls.filters(.movies, profile: 2), .init())
        XCTAssertEqual(ListControls(defaults: defaults).filters(.movies, profile: 1), .init(), "the next launch")
    }

    func testTheyCombineAndCountAndSummarizeWhatIsOn() {
        var filters = ListFilters()
        XCTAssertTrue(filters.isEmpty)
        XCTAssertEqual(filters.summary([.unwatched], pickName: nil), "None")
        filters.toggle(.favorites)
        filters.toggle(.unwatched)
        filters.pick = 7
        XCTAssertEqual(filters.count, 3)
        XCTAssertEqual(
            filters.summary([.unwatched, .inProgress, .favorites], pickName: "Comedy"), "Unwatched · Favorites · Comedy"
        )
        filters.toggle(.favorites)
        XCTAssertEqual(filters.on, [.unwatched])
    }

    func testTheCountSaysHowManyOfHowMany() {
        XCTAssertEqual(LibraryList.movies.count(412, of: 412, filtered: false), "412 movies")
        XCTAssertEqual(LibraryList.movies.count(38, of: 412, filtered: true), "38 of 412 movies")
        XCTAssertEqual(LibraryList.songs.count(1, of: 1, filtered: false), "1 song")
        XCTAssertEqual(LibraryList.albums.count(3, of: 1_210, filtered: true, noun: false), "3 of 1,210")
        XCTAssertEqual(LibraryList.albums.count(1_210, of: 1_210, filtered: false, noun: false), "1,210")
    }

    func testDownloadedIsOneFilterEveryListOfferingItShares() async throws {
        let harness = DownloadHarness()
        let model = try await signedIn(downloads: harness.store)
        XCTAssertEqual(model.filtersOffered(.movies), [.unwatched, .inProgress, .favorites, .downloaded])
        model.setFilters(.init(on: [.unwatched, .downloaded]), for: .movies)
        XCTAssertTrue(harness.store.downloadedOnly)
        XCTAssertEqual(model.filters(.movies).on, [.unwatched, .downloaded])
        XCTAssertEqual(model.filters(.albums).on, [.downloaded])
        XCTAssertEqual(model.filters(.channels).on, [], "where it is not offered it is not on")
        model.setFilters(.init(), for: .albums)
        XCTAssertFalse(harness.store.downloadedOnly)
        XCTAssertEqual(model.filters(.movies).on, [.unwatched])
    }

    func testADeviceWithoutDownloadsOffersNoDownloaded() async throws {
        let model = try await signedIn(downloads: nil)
        XCTAssertEqual(model.filtersOffered(.movies), [.unwatched, .inProgress, .favorites])
        model.setFilters(.init(on: [.downloaded, .favorites]), for: .movies)
        XCTAssertEqual(model.filters(.movies).on, [.favorites])
    }

    func testAnAdultPicksForAndItCombinesWithTheOtherFiltersOnMoviesAndShows() async throws {
        let model = try await signedIn(downloads: nil)
        let key = ListControls.key(.movies, try XCTUnwrap(model.activeProfile?.id))
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertTrue(model.offersAudience(.movies))
        XCTAssertTrue(model.offersAudience(.shows))
        XCTAssertFalse(model.offersAudience(.albums))
        XCTAssertNil(model.filters(.movies).audience, "Anyone to begin with")
        let filters = model.filtersBinding(.movies)
        filters.audience.wrappedValue = .kids
        filters.pick.wrappedValue = 5
        filters.isOn(.favorites).wrappedValue = true
        XCTAssertEqual(model.filters(.movies), .init(on: [.favorites], pick: 5, audience: .kids))
        XCTAssertNil(model.filters(.shows).audience, "each list keeps its own")
        filters.audience.wrappedValue = nil
        XCTAssertEqual(model.filters(.movies), .init(on: [.favorites], pick: 5, audience: nil))
    }

    func testAKidIsOfferedNoForPickAndKeepsNoAudience() async throws {
        let model = try await signedIn(downloads: nil, asKid: true)
        XCTAssertFalse(model.offersAudience(.movies))
        XCTAssertFalse(model.offersAudience(.shows))
        model.setFilters(.init(audience: .kids), for: .movies)
        XCTAssertNil(model.filters(.movies).audience, "a stored audience is not applied")
        XCTAssertTrue(model.filters(.movies).isEmpty)
    }

    func testThePickersKeepTheDirectionOfTheSortAlreadyChosen() async throws {
        let model = try await signedIn(downloads: nil)
        // AppModel keeps its sorts in the standard defaults, which outlive the test.
        let key = ListControls.key(.movies, try XCTUnwrap(model.activeProfile?.id))
        addTeardownBlock { [key] in
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: "\(key).reversed")
        }
        model.setSort(.recentlyAdded, for: .movies)
        model.reversedBinding(.movies).wrappedValue = true
        XCTAssertEqual(model.sort(.movies), .recentlyAdded)
        XCTAssertTrue(model.reversed(.movies))
        model.sortBinding(.movies).wrappedValue = .recentlyAdded
        XCTAssertTrue(model.reversed(.movies), "picking the current sort again keeps its direction")
        model.sortBinding(.movies).wrappedValue = .title
        XCTAssertFalse(model.reversed(.movies), "another sort starts in its default direction")
        model.reversedBinding(.movies).wrappedValue = true
        XCTAssertEqual(model.sort(.movies), .title)
        XCTAssertTrue(model.reversedBinding(.movies).wrappedValue)
    }

    private func signedIn(downloads: DownloadStore?, asKid: Bool = false) async throws -> AppModel {
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
            "POST /profiles/\(UID.n(2))/unlock": (.noContent, ""),
        ])
        let model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test", transport: transport, downloads: downloads,
            replicaDirectory: Fixtures.replicas)
        try await model.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
        if asKid {
            try await model.choose(model.profiles[1], pin: "1234")
        } else {
            try await model.choose(model.profiles[0])
        }
        return model
    }
}
