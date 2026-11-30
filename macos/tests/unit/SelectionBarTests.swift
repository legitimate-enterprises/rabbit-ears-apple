import AppKit
import RabbitEarsAPI
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// A library screen's selection bar hands Select all the screen's whole listing.
@MainActor
final class SelectionBarTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws { window?.close() }

    func testSelectAllPicksTheListingShownAndThenDeselectsIt() async throws {
        let selection = Selection()
        try await show(Color.clear.selectionBar(selection, .movie, order: [1, 2]))
        selection.begin()
        selection.toggleAll()
        await selection.gather?.value
        XCTAssertEqual(selection.picked, [1, 2])
        XCTAssertTrue(selection.allPicked)
        selection.toggleAll()
        XCTAssertEqual(selection.picked, [])
    }

    func testAPagedListingSelectsThroughItsOwnSource() async throws {
        let selection = Selection()
        try await show(Color.clear.selectionBar(selection, .song, order: [1], source: .init(ids: { [1, 2, 3] })))
        selection.begin()
        selection.toggleAll()
        await selection.gather?.value
        XCTAssertEqual(selection.picked, [1, 2, 3])
    }

    private func show(_ view: some View) async throws {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: view)
        window.orderFront(nil)
        self.window = window
        try await Task.sleep(for: .milliseconds(300))
    }
}
