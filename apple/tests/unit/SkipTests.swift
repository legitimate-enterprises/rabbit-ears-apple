import XCTest

@testable import RabbitEarsKit

#if os(macOS)
    import AppKit
#elseif os(iOS)
    import UIKit
#endif

final class SkipTests: XCTestCase {
    func testAProfileTheServerNamedNoAmountsForSkipsTenEachWay() {
        var profile = Fixtures.decode(Fixtures.kid, as: Account.self)
        profile.skipForwardSeconds = nil
        profile.skipBackSeconds = nil
        XCTAssertEqual([profile.skipForward, profile.skipBack], [._10, ._10])
        profile.skipBackSeconds = ._60
        XCTAssertEqual([profile.skipForward, profile.skipBack], [._10, ._60])
    }

    func testEachAmountIsNamedForItsDirection() {
        XCTAssertEqual(SkipSeconds.allCases.map(\.label), ["10 seconds", "20 seconds", "30 seconds", "60 seconds"])
        XCTAssertEqual(SkipSeconds._20.control(forward: false), "Back 20 seconds")
        XCTAssertEqual(SkipSeconds._60.control(forward: true), "Forward 60 seconds")
    }

    func testEveryAmountShowsItsOwnNumberDrawnOnlyWhereNoSymbolCarriesIt() {
        XCTAssertEqual(SkipGlyph.symbol(._10, forward: false).name, "gobackward.10")
        XCTAssertNil(SkipGlyph.symbol(._10, forward: false).drawn)
        XCTAssertEqual(SkipGlyph.symbol(._30, forward: true).name, "goforward.30")
        XCTAssertEqual(SkipGlyph.symbol(._60, forward: true).name, "goforward.60")
        XCTAssertEqual(SkipGlyph.symbol(._20, forward: true).name, "goforward")
        XCTAssertEqual(SkipGlyph.symbol(._20, forward: false).drawn, "20")
    }

    #if os(macOS) || os(iOS)
        /// The symbols are the platform's, so an SDK that drops one fails here; tvOS has no skip buttons.
        func testEverySymbolASkipControlNamesExists() {
            for amount in SkipSeconds.allCases {
                for forward in [false, true] {
                    let name = SkipGlyph.symbol(amount, forward: forward).name
                    #if os(macOS)
                        XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
                    #else
                        XCTAssertNotNil(UIImage(systemName: name), name)
                    #endif
                }
            }
        }
    #endif
}
