import AppKit
import RabbitEarsAPI
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// The status marks and the tiles that carry them, drawn offscreen and measured without reading their text.
@MainActor
final class StatusBadgesTests: XCTestCase {
    private let app = AppModel(
        store: MemoryCredentialStore(), deviceName: "Test Mac", replicaDirectory: Fixtures.replicas)

    func testEveryMarkTakesTheSameSlotAndOneThatDoesNotApplyLeavesNoGap() {
        func size(_ badges: StatusBadges) -> CGSize {
            NSHostingController(rootView: badges.environment(app)).sizeThatFits(in: .init(width: 1000, height: 1000))
        }
        XCTAssertEqual(size(StatusBadges(id: nil)), .zero)
        let one = size(StatusBadges(id: nil, smart: true))
        XCTAssertEqual(size(StatusBadges(id: nil, shared: true)), one)
        XCTAssertEqual(size(StatusBadges(id: nil, handOrdered: true)), one)
        let two = size(StatusBadges(id: nil, shared: true, smart: true))
        let three = size(StatusBadges(id: nil, handOrdered: true, shared: true, smart: true))
        XCTAssertEqual(two.height, one.height)
        XCTAssertEqual(three.height, one.height)
        XCTAssertGreaterThan(two.width, one.width)
        XCTAssertEqual(three.width - two.width, two.width - one.width, accuracy: 0.01)
    }

    /// A smart list's tile is a plain one's but for its Smart mark in the artwork's bottom trailing corner.
    func testASmartPlaylistCollectionAndStationTileCarryTheMarkInTheArtworksCorner() async throws {
        var playlist: Playlist = Fixtures.decode(Fixtures.playlist(4, "Movie night"))
        var collection: MovieCollection = Fixtures.decode(Fixtures.collection(6, "Short ones"))
        var station: Station = Fixtures.decode(Fixtures.station(5, "Late show", kind: "music"))
        let plain: [(String, AnyView)] = [
            ("playlist", AnyView(PlaylistTile(playlist: playlist))),
            ("collection", AnyView(CollectionTile(collection: collection))),
            ("station", AnyView(StationTile(station: station))),
        ]
        playlist.smart = true
        collection.smart = true
        station.smart = true
        let smart = [
            AnyView(PlaylistTile(playlist: playlist)), AnyView(CollectionTile(collection: collection)),
            AnyView(StationTile(station: station)),
        ]
        for ((name, plain), smart) in zip(plain, smart) {
            let before = try await draw(plain)
            let after = try await draw(smart)
            let changed = changes(before, after)
            XCTAssertFalse(changed.isEmpty, "\(name) shows no mark")
            // The tile is 150 points wide, its mark within the last 30.
            let scale = CGFloat(before.pixelsWide) / 150
            XCTAssertGreaterThan(CGFloat(changed.min() ?? 0) / scale, 120, "\(name) changed outside the corner")
        }
    }

    // MARK: Drawing and comparing

    private func draw(_ tile: AnyView) async throws -> NSBitmapImageRep {
        let host = NSHostingView(
            rootView: tile.frame(width: 150).environment(Browser()).environment(app).fixedSize(
                horizontal: false, vertical: true))
        host.frame = .init(origin: .zero, size: host.fittingSize)
        let window = NSWindow(
            contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    /// The column of every pixel that differs; a change of size reads as one at column 0.
    private func changes(_ before: NSBitmapImageRep, _ after: NSBitmapImageRep) -> [Int] {
        guard before.pixelsWide == after.pixelsWide, before.pixelsHigh == after.pixelsHigh else { return [0] }
        var columns: [Int] = []
        for row in 0..<before.pixelsHigh {
            for column in 0..<before.pixelsWide
            where before.colorAt(x: column, y: row) != after.colorAt(x: column, y: row) {
                columns.append(column)
            }
        }
        return columns
    }
}
