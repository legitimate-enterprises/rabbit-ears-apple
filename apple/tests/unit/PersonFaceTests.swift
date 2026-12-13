import Foundation
import XCTest

@testable import RabbitEarsKit

final class PersonFaceTests: XCTestCase {
    /// A person's picture is each client's one `Avatar`, in Theme.swift; any other view drawing a profile's
    /// initial is a copy of it.
    func testNoViewDrawsAProfilesInitialButAvatar() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var drawn: [String] = []
        for client in ["ios", "macos", "tvos"] {
            let folder = root.appendingPathComponent("\(client)/sources/app")
            for file in try FileManager.default.contentsOfDirectory(atPath: folder.path)
            where file.hasSuffix(".swift") && file != "Theme.swift" {
                let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
                if text.contains("prefix(1).uppercased()") { drawn.append("\(client)/\(file)") }
            }
        }
        XCTAssertEqual(drawn, [], "draw a person with Avatar(face:size:)")
    }
}
