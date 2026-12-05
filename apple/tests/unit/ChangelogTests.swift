import XCTest

@testable import RabbitEarsKit

/// The changelog each app bundles: its shape, its order, and its dates as calendar days.
final class ChangelogTests: XCTestCase {
    private let usEnglish = Locale(identifier: "en_US")

    func testAnEmptyFileHasNoEntries() throws {
        XCTAssertEqual(try Changelog.decode(Data("[]".utf8)), [])
    }

    func testEntriesKeepTheFilesOrderAndSentences() throws {
        let entries = try Changelog.decode(
            Data(
                """
                [
                  {"date": "2026-12-05", "changes": ["Splash.", "What's new."]},
                  {"date": "2026-11-28", "changes": ["Offers."]}
                ]
                """.utf8))
        XCTAssertEqual(entries.map { $0.dateText(locale: usEnglish) }, ["December 5, 2026", "November 28, 2026"])
        XCTAssertEqual(entries.map(\.changes), [["Splash.", "What's new."], ["Offers."]])
    }

    func testAMalformedFileIsAnError() {
        for json in [
            "",
            "{}",
            #"[{"changes": ["No date."]}]"#,
            #"[{"date": "2026-12-05"}]"#,
            #"[{"date": "2026-12-05", "changes": []}]"#,
            #"[{"date": "2026-12-05", "changes": [""]}]"#,
            #"[{"date": "2026-12-5", "changes": ["Short day."]}]"#,
            #"[{"date": "2026-02-30", "changes": ["No such day."]}]"#,
            #"[{"date": "2026-12-05T00:00:00Z", "changes": ["A time."]}]"#,
            #"[{"date": "2026-11-28", "changes": ["Older."]}, {"date": "2026-12-05", "changes": ["Newer."]}]"#,
        ] {
            XCTAssertThrowsError(try Changelog.decode(Data(json.utf8)), json)
        }
    }

    func testADateIsTheSameDayInEveryTimeZone() throws {
        let entry = try XCTUnwrap(
            Changelog.decode(Data(#"[{"date": "2026-12-05", "changes": ["Splash."]}]"#.utf8)).first)
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for zone in ["Pacific/Kiritimati", "Pacific/Pago_Pago", "America/New_York", "UTC"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            XCTAssertEqual(entry.dateText(locale: usEnglish), "December 5, 2026", zone)
        }
    }

    func testTheBundledFileDecodes() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: Changelog.resource, withExtension: "json"),
            "\(Changelog.resource).json is bundled")
        XCTAssertNoThrow(try Changelog.decode(Data(contentsOf: url)))
    }
}
