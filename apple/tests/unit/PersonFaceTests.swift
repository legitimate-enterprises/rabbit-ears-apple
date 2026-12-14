import Foundation
import XCTest

@testable import RabbitEarsKit

final class PersonFaceTests: XCTestCase {
    /// A person's picture is the kit's one `Avatar`; a client view drawing a profile's initial, or declaring its own
    /// avatar, is a copy of it.
    func testNoViewDrawsAProfilesInitialButAvatar() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardized
        var drawn: [String] = []
        var scanned = 0
        for client in ["ios", "macos", "tvos"] {
            let files = FileManager.default.enumerator(
                at: root.appending(path: "\(client)/sources"), includingPropertiesForKeys: nil)
            for case let file as URL in files ?? FileManager.DirectoryEnumerator() where file.pathExtension == "swift" {
                scanned += 1
                let text = try String(contentsOf: file, encoding: .utf8)
                if text.contains("prefix(1).uppercased()") || text.contains("struct Avatar: View") {
                    drawn.append(String(file.standardized.path(percentEncoded: false).dropFirst(root.path.count)))
                }
            }
        }
        XCTAssertGreaterThan(scanned, 100, "the scan found too few files to trust")
        XCTAssertEqual(drawn, [], "draw a person with Avatar(face:size:)")
    }
}
