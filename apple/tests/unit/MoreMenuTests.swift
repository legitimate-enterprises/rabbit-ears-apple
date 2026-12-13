import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// More menus and tile menus: the same sections, items and order on every client.
final class MoreMenuTests: XCTestCase {
    private func menu(
        _ subject: MenuSubject, adult: Bool = true, inProgress: Bool = false, hasProgress: Bool = false,
        downloads: Bool = true, here: Set<MenuGoTo> = [], owner: PlaylistOwnerActions? = nil,
        audience: Audience? = nil, tile: MenuTile? = nil
    ) -> [[MenuEntry]] {
        MoreMenu(
            subject: subject, adult: adult, inProgress: inProgress, hasProgress: hasProgress, downloads: downloads,
            here: here, owner: owner, audience: audience, tile: tile
        ).sections
    }

    func testAMovieInProgressOffersStartOverDismissWatchTogetherDownloadThenAddThenFor() {
        XCTAssertEqual(
            menu(.movie, inProgress: true),
            [
                [.startOver, .dismiss, .watchTogether, .download],
                [.addToPlaylist, .addToStation],
                [.audience(.init(choices: [.adults, .everyone, .kids, .byRating], checked: .byRating))],
            ])
    }

    func testAnEpisodeGoesToItsShowAndSeasonAndWithoutDownloadsOffersNone() {
        XCTAssertEqual(
            menu(.episode, downloads: false, audience: .everyone),
            [
                [.watchTogether],
                [.goToShow, .goToSeason, .addToPlaylist, .addToStation],
                [.audience(.init(choices: [.adults, .everyone, .kids, .byRating], checked: .everyone))],
            ])
    }

    func testAGoToIsHiddenOnItsTargetsOwnPage() {
        XCTAssertEqual(menu(.episode, here: [.season])[1], [.goToShow, .addToPlaylist, .addToStation])
        XCTAssertEqual(menu(.song, here: [.album])[1], [.goToArtist, .addToPlaylist, .addToStation])
    }

    func testAVideoGoesToItsChannelAndAnUnmarkedChannelIsForAdults() {
        XCTAssertEqual(
            menu(.video),
            [
                [.watchTogether, .download],
                [.goToChannel, .addToPlaylist, .addToStation],
                [.audience(.init(choices: [.adults, .everyone, .kids], checked: .adults))],
            ])
    }

    func testASongHasDownloadThenItsArtistAndAlbumAndNoForOrWatchTogether() {
        XCTAssertEqual(
            menu(.song, inProgress: true),
            [[.download], [.goToArtist, .goToAlbum, .addToPlaylist, .addToStation]])
    }

    func testAKidGetsNoAddingAndNoFor() {
        XCTAssertEqual(menu(.episode, adult: false), [[.watchTogether, .download], [.goToShow, .goToSeason]])
        XCTAssertEqual(menu(.album, adult: false, downloads: false), [[.goToArtist]])
    }

    func testAShowOffersWatchTogetherDownloadAddAndForButNoStartOver() {
        XCTAssertEqual(
            menu(.show, inProgress: true, audience: .kids),
            [
                [.watchTogether, .download],
                [.addToPlaylist, .addToStation],
                [.audience(.init(choices: [.adults, .everyone, .kids, .byRating], checked: .kids))],
            ])
        XCTAssertEqual(menu(.season)[1], [.goToShow, .addToPlaylist, .addToStation])
    }

    func testMusicContainersHaveNoWatchTogether() {
        XCTAssertEqual(menu(.album), [[.download], [.goToArtist, .addToPlaylist, .addToStation]])
        XCTAssertEqual(menu(.artist), [[.download], [.addToPlaylist, .addToStation]])
        XCTAssertEqual(menu(.playlist(.music), downloads: false), [[.addToPlaylist, .addToStation]])
    }

    func testAPlaylistWithProgressLeadsWithItsProgressAndEndsWithItsOwnersActions() {
        let owner = PlaylistOwnerActions(share: true, editRules: true, rename: true, delete: true)
        XCTAssertEqual(
            menu(.playlist(.movies), hasProgress: true, downloads: false, owner: owner),
            [
                [.startOverProgress, .skipToNext, .clearProgress],
                [.watchTogether],
                [.addToPlaylist, .addToStation],
                [.share, .editRules, .rename, .delete],
            ])
    }

    func testAPlaylistWithoutProgressOrOwnershipHasNeither() {
        XCTAssertEqual(menu(.playlist(.youtube)), [[.watchTogether, .download], [.addToPlaylist, .addToStation]])
        let renameOnly = PlaylistOwnerActions(share: false, editRules: false, rename: true, delete: false)
        XCTAssertEqual(menu(.playlist(.tv), downloads: false, owner: renameOnly).last, [.rename])
    }

    func testACollectionHasProgressAndNoFor() {
        XCTAssertEqual(
            menu(.collection, hasProgress: true),
            [
                [.startOverProgress, .skipToNext, .clearProgress], [.watchTogether, .download],
                [.addToPlaylist, .addToStation],
            ])
    }

    func testAChannelHasThreeForChoices() {
        XCTAssertEqual(
            menu(.channel, audience: .kids).last,
            [.audience(.init(choices: [.adults, .everyone, .kids], checked: .kids))])
    }

    func testATileLeadsWithPlayWatchedAndFavorite() {
        XCTAssertEqual(
            menu(.movie, inProgress: true, tile: MenuTile(resume: true, watched: false, favorite: true)).first,
            [.play(resume: true), .markWatched(false), .favorite(true)])
        XCTAssertEqual(
            menu(.song, tile: MenuTile(watched: nil, favorite: false)).first, [.play(resume: false), .favorite(false)])
        XCTAssertEqual(
            menu(.playlist(.tv), hasProgress: true, tile: MenuTile(resume: true, watched: true, favorite: false)).first,
            [.play(resume: true), .markWatched(true), .favorite(false)])
    }

    func testLabels() {
        XCTAssertEqual(MenuEntry.markWatched(true).title, "Mark as unwatched")
        XCTAssertEqual(MenuEntry.markWatched(false).title, "Mark as watched")
        XCTAssertEqual(MenuEntry.favorite(true).title, "Unfavorite")
        XCTAssertEqual(MenuEntry.play(resume: true).title, "Resume")
        XCTAssertEqual(MenuEntry.goToChannel.title, "Go to channel")
        XCTAssertEqual(MenuEntry.editRules.title, "Edit rules…")
        XCTAssertEqual(ForChoice.byRating.title, "By rating")
        XCTAssertEqual(MenuEntry.audience(.init(choices: [], checked: .adults)).title, "For")
    }

    func testForChoiceMarksTheTitleOrClearsIt() {
        XCTAssertEqual(ForChoice.byRating.audience, nil)
        XCTAssertEqual(ForChoice.kids.audience, .kids)
        XCTAssertEqual(ForChoice(.everyone, channel: false), .everyone)
    }
}
