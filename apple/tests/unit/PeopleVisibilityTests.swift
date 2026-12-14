import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Every SQL read of a person other than the active profile, or of their
/// households, goes through account_visible, so no screen shows someone
/// the active profile may not see; and the replica itself shows its
/// people only through the views ReplicaPeople makes over them.
final class PeopleVisibilityTests: XCTestCase {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").resolvingSymlinksInPath()
    }

    /// Each app source file's path from the repository root, with its text.
    private static func sources() throws -> [(path: String, text: String)] {
        var found: [(String, String)] = []
        for folder in ["apple/sources", "ios/sources", "macos/sources", "tvos/sources"] {
            let files = FileManager.default.enumerator(
                at: root.appending(path: folder), includingPropertiesForKeys: nil)
            let all = files ?? FileManager.DirectoryEnumerator()
            for case let file as URL in all where file.pathExtension == "swift" {
                let path = file.resolvingSymlinksInPath().path(percentEncoded: false)
                found.append(
                    (
                        String(path.dropFirst(root.path.count + 1)),
                        try String(contentsOf: file, encoding: .utf8)
                    ))
            }
        }
        return found
    }

    /// The columns of shipped `table` that hold a person's id.
    static func personColumns(_ table: String, _ columns: [String]) -> [String] {
        let ids: Set = ["account_id", "profile_id", "owner_id", "from_id", "to_id", "a_id", "b_id", "adult_id"]
        let people: Set = ["account", "account_card", "friend_card"]
        return columns.filter { ids.contains($0) || $0.hasSuffix("_by") || ($0 == "id" && people.contains(table)) }
    }

    func testEveryShippedColumnHoldingAPersonIsFilteredOrDerived() throws {
        let views = Set(ReplicaSchema.v1.matches(of: /CREATE VIEW (\w+)/).map { String($0.1) })
        let shipped = Replica.shippedSchema.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        var unguarded: [String] = []
        for line in shipped {
            let (name, people) = (line[0], Self.personColumns(line[0], Array(line.dropFirst())))
            guard !people.isEmpty else { continue }
            if views.contains(name) {
                if ReplicaPeople.derived[name] == nil { unguarded.append(name) }
            } else if let filter = ReplicaPeople.filters[name] {
                let covered = Set(filter.rows + filter.blank + filter.zero)
                unguarded += people.filter { column in
                    !covered.contains(column) && filter.only?.hasPrefix("\(column) = ") != true
                }.map { "\(name).\($0)" }
            } else {
                unguarded.append(name)
            }
        }
        XCTAssertGreaterThan(shipped.count, 60, "the shipped schema is too small to trust")
        XCTAssertEqual(unguarded, [], "these hold a person the active profile may not see")
        let tables = Set(shipped.map { $0[0] }).subtracting(views)
        XCTAssertEqual(
            ReplicaPeople.filters.keys.filter { !tables.contains($0) }, [], "only a table can be moved behind a view")
        XCTAssertEqual(ReplicaPeople.derived.keys.filter { !views.contains($0) }, [], "only a view is derived")
    }

    func testOnlyTheSyncWriterNamesThePrivatePeopleTables() throws {
        let sources = try Self.sources()
        XCTAssertGreaterThan(sources.count, 100, "the scan found too few files to trust")
        let writer = "apple/sources/kit/ReplicaPeople.swift"
        XCTAssertEqual(
            sources.filter { $0.path != writer && $0.text.contains("unfiltered_") }.map(\.path), [],
            "these name a private people table")
        XCTAssertEqual(
            sources.filter { $0.text.contains("ReplicaPeople.stored(") }.map(\.path).sorted(),
            ["apple/sources/kit/Replica.swift", "apple/sources/kit/SyncEngine.swift"],
            "only sync and its change observation reach the private names")
        let filtered = try XCTUnwrap(sources.first { $0.path == writer }?.text)
        for table in ReplicaPeople.filters.keys {
            XCTAssertTrue(filtered.contains("\"\(table)\""), table)
        }
    }

    private static let people = Set([
        "account_card", "friend_card", "friendship", "friend_request_in", "profile_offer_in", "household",
        "household_member", "membership", "adult_link",
    ])

    /// Each table name a read interpolates, with every table it can name.
    private static let interpolated: [String: [String]] = [
        "container.table": [ProgressContainer.playlist(UID.n(1)).table, ProgressContainer.collection(UID.n(1)).table],
        "audience.rawValue": [YouTubeRows.Audience.browse.rawValue, YouTubeRows.Audience.open.rawValue],
        "filter.audience.rawValue": [YouTubeRows.Audience.browse.rawValue, YouTubeRows.Audience.open.rawValue],
        // ReplicaSearch's trigram tables, which hold no one.
        "table": ["fts_item", "fts_person"],
    ]

    func testEverySQLReadOfPeopleGoesThroughAccountVisible() throws {
        let literal = try Regex(#""""(?s:.*?)"""|"(?:[^"\\\n]|\\.)*""#)
        let read = try Regex(#"\b(?:FROM|JOIN)\s+(\w+|\\\([^)]*\))"#).ignoresCase()
        let dangling = try Regex(#"\b(?:FROM|JOIN)\s*"{1,3}$"#).ignoresCase()
        // SQL in any case, told from display copy by a SELECT or an upper-case FROM or JOIN.
        let sqlish = try Regex(#"(?i:\bselect\b)|\b(?:FROM|JOIN)\b"#)
        // The helper itself, interpolated, not text that only spells its name.
        let guarded = try Regex(#"\\\((?:ReplicaRows\.)?sees(?:Household)?\(|\b(?:FROM|JOIN)\s+account_visible\b"#)
            .ignoresCase()
        var reads = 0
        var bypasses: [String] = []
        // ReplicaPeople writes the views every other read goes through.
        for source in try Self.sources() where source.path != "apple/sources/kit/ReplicaPeople.swift" {
            for match in source.text.matches(of: literal) {
                // A delete reads no one.
                let sql = String(match.output[0].substring ?? "").replacing(try Regex(#"(?i)DELETE\s+FROM"#), with: "")
                guard sql.contains(sqlish) else { continue }
                var tables: [String] = []
                var unresolved = sql.contains(dangling)
                for name in sql.matches(of: read).compactMap({ $0.output[1].substring.map(String.init) }) {
                    guard name.hasPrefix("\\(") else {
                        tables.append(name.lowercased())
                        continue
                    }
                    let expression = String(name.dropFirst(2).dropLast())
                    if let names = Self.interpolated[expression] { tables += names } else { unresolved = true }
                }
                let line = source.text[..<match.range.lowerBound].count { $0 == "\n" } + 1
                if unresolved {
                    bypasses.append("\(source.path):\(line) reads a table the test cannot resolve")
                }
                guard tables.contains(where: Self.people.contains) else { continue }
                reads += 1
                if !sql.contains(guarded) { bypasses.append("\(source.path):\(line)") }
            }
        }
        XCTAssertGreaterThan(reads, 5, "the scan found too few reads to trust")
        XCTAssertEqual(bypasses, [], "these read people without account_visible (ReplicaRows.sees)")
    }
}
