import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Which layout a window's width chooses, and what each layout shows and keeps selected.
final class ShellLayoutTests: XCTestCase {
    func testAnIPadChoosesByItsWindowsWidthAtSevenHundredAndOneThousandPoints() {
        XCTAssertEqual(ShellLayout(pad: true, width: 699.5), .phone)
        XCTAssertEqual(ShellLayout(pad: true, width: 700), .tabs)
        XCTAssertEqual(ShellLayout(pad: true, width: 834), .tabs)
        XCTAssertEqual(ShellLayout(pad: true, width: 999.5), .tabs)
        XCTAssertEqual(ShellLayout(pad: true, width: 1000), .sidebar)
        XCTAssertEqual(ShellLayout(pad: true, width: 1194), .sidebar)
    }

    func testAnIPhoneKeepsThePhonesLayoutAtAnyWidth() {
        XCTAssertEqual(ShellLayout(pad: false, width: 402), .phone)
        XCTAssertEqual(ShellLayout(pad: false, width: 956), .phone)
        XCTAssertFalse(ShellLayout.phone.wide)
        XCTAssertTrue(ShellLayout.tabs.wide)
        XCTAssertTrue(ShellLayout.sidebar.wide)
    }

    func testGridsGainColumnsAsTheLayoutWidens() {
        let grids: [GridKind] = [.posters, .albums, .videos, .homeRow, .wideRow, .onNow]
        XCTAssertEqual(grids.map(ShellLayout.phone.columns), [3, 3, 2, 3, 2, 2])
        XCTAssertEqual(grids.map(ShellLayout.tabs.columns), [5, 4, 3, 5, 3, 2])
        XCTAssertEqual(grids.map(ShellLayout.sidebar.columns), [6, 5, 3, 7, 4, 3])
    }

    func testStationsIsATabOnlyWhereTheLayoutIsWide() {
        let all = Set(LibrarySection.allCases)
        XCTAssertEqual(LibraryTab.tabs(.phone, sections: all), [.home, .tv, .movies, .music, .youtube])
        XCTAssertEqual(LibraryTab.tabs(.tabs, sections: all), [.home, .tv, .movies, .music, .youtube, .stations])
        XCTAssertEqual(LibraryTab.tabs(.sidebar, sections: [.music]), [.home, .music, .stations])
    }

    func testNarrowingToThePhonesLayoutMovesStationsAndAPlaylistToHome() {
        let all = Set(LibrarySection.allCases)
        let list = UID(uuid: UUID())
        XCTAssertEqual(LibraryTab.stations.kept(.phone, sections: all, playlists: [list]), .home)
        XCTAssertEqual(LibraryTab.playlist(list).kept(.phone, sections: all, playlists: [list]), .home)
        XCTAssertEqual(LibraryTab.stations.kept(.tabs, sections: all, playlists: []), .stations)
        XCTAssertEqual(LibraryTab.playlist(list).kept(.sidebar, sections: all, playlists: [list]), .playlist(list))
        XCTAssertEqual(LibraryTab.movies.kept(.phone, sections: all, playlists: []), .movies)
    }

    func testAGoneLibraryOrPlaylistMovesToHome() {
        XCTAssertEqual(LibraryTab.music.kept(.sidebar, sections: [.movies], playlists: []), .home)
        XCTAssertEqual(
            LibraryTab.playlist(UID(uuid: UUID())).kept(.sidebar, sections: [.movies], playlists: [UID(uuid: UUID())]),
            .home)
        XCTAssertEqual(LibraryTab.home.kept(.phone, sections: [], playlists: []), .home)
    }

    func testALibrarySectionNamesItsTab() {
        XCTAssertEqual(LibraryTab(.youtube), .youtube)
        XCTAssertEqual(LibraryTab(nil), .home)
        XCTAssertEqual(LibraryTab.stations.section, nil)
    }
}
