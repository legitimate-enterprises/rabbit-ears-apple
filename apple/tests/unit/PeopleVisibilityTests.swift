import Foundation
import GRDB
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
    private static let people = "account_card|friend_card|friendship|friend_request_in|profile_offer_in|household"

    func testEverySQLReadOfPeopleGoesThroughAccountVisible() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardized
        let read = try Regex("\\b(FROM|JOIN)\\s+(\(Self.people))\\b")
        let literal = try Regex(#""""(?s:.*?)"""|"(?:[^"\\\n]|\\.)*""#)
        var reads = 0
        var bypasses: [String] = []
        for folder in ["apple/sources", "ios/sources", "macos/sources", "tvos/sources"] {
            let files = FileManager.default.enumerator(
                at: root.appending(path: folder), includingPropertiesForKeys: nil)
            for case let file as URL in files ?? FileManager.DirectoryEnumerator() where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                for match in source.matches(of: literal) {
                    // A delete reads no one.
                    let sql = String(match.output[0].substring ?? "").replacing("DELETE FROM", with: "")
                    guard sql.contains(read) else { continue }
                    reads += 1
                    if !sql.contains("account_visible") && !sql.contains("sees(") && !sql.contains("seesHousehold(") {
                        let line = source[..<match.range.lowerBound].count { $0 == "\n" } + 1
                        bypasses.append("\(file.path(percentEncoded: false).dropFirst(root.path.count)):\(line)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(reads, 5, "the scan found too few reads to trust")
        XCTAssertEqual(bypasses, [], "these read people without account_visible (ReplicaRows.sees)")
    }
}
