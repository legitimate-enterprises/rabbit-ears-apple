import CoreText
import MediaAccessibility
import XCTest

@testable import RabbitEarsKit

@MainActor
final class CaptionStyleTests: XCTestCase {
    static func reading(
        foreground: CGColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1),
        edge: MACaptionAppearanceTextEdgeStyle = .raised
    ) -> CaptionStyle.Reading {
        CaptionStyle.Reading(
            foreground: foreground, foregroundOpacity: 0.7,
            background: CGColor(red: 0, green: 1, blue: 0, alpha: 1), backgroundOpacity: 0.3,
            window: CGColor(red: 0, green: 0, blue: 1, alpha: 1), windowOpacity: 0.4, windowRadius: 6,
            font: CTFontDescriptorCreateWithNameAndSize("Courier" as CFString, 0), relativeSize: 1.5, edge: edge)
    }

    func testEachSystemValueShapesTheStyle() {
        let style = CaptionStyle(Self.reading())
        XCTAssertEqual(style.foreground.components, [1, 0, 0, 0.7])
        XCTAssertEqual(style.background.components, [0, 1, 0, 0.3])
        XCTAssertEqual(style.window.components, [0, 0, 1, 0.4])
        XCTAssertEqual(style.windowRadius, 6)
        XCTAssertEqual(style.scale, 1.5)
        XCTAssertEqual(style.edge, .raised)
        let font = style.font(size: 20)
        XCTAssertEqual(CTFontCopyFamilyName(font) as String, "Courier")
        XCTAssertEqual(CTFontGetSize(font), 30, "the platform's size times the relative character size")
    }

    func testOpacityReplacesTheColorsOwnAlpha() {
        let style = CaptionStyle(Self.reading(foreground: CGColor(red: 1, green: 1, blue: 1, alpha: 0.2)))
        XCTAssertEqual(style.foreground.alpha, 0.7)
    }

    func testAnUndefinedEdgeDrawsNone() {
        XCTAssertEqual(CaptionStyle(Self.reading(edge: .undefined)).edge, MACaptionAppearanceTextEdgeStyle.none)
    }

    func testAChangedSettingIsReadAgain() {
        let center = NotificationCenter()
        var current = Self.reading(edge: .raised)
        let appearance = CaptionAppearance(center: center) { current }
        XCTAssertEqual(appearance.style.edge, .raised)
        current = Self.reading(edge: .dropShadow)
        XCTAssertEqual(appearance.style.edge, .raised, "nothing re-reads before the system says so")
        center.post(name: CaptionAppearance.changed, object: nil)
        XCTAssertEqual(appearance.style.edge, .dropShadow)
    }

    func testTheSystemReadingIsTheUsersDomain() {
        var behavior = MACaptionAppearanceBehavior.useValue
        let size = MACaptionAppearanceGetRelativeCharacterSize(.user, &behavior)
        XCTAssertEqual(CaptionStyle.Reading.system().relativeSize, size)
    }
}
