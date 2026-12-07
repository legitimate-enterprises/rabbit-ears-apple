import Foundation

/// What the Top Shelf shows, which the app writes to the App Group's
/// container and the Top Shelf extension reads: titles, deep links and the
/// file names of art the app saved there. No credential is shared.
/// Compiled into the extension as well, so it uses Foundation alone.
public struct TopShelfSnapshot: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var itemId: String
        public var title: String
        /// The artwork kind the art file holds, `poster` or `backdrop`.
        public var art: String
        public var play: URL
        public var open: URL

        public init(itemId: String, title: String, art: String, play: URL, open: URL) {
            (self.itemId, self.title, self.art, self.play, self.open) = (itemId, title, art, play, open)
        }

        public var imageName: String { "\(itemId)-\(art).jpg" }
    }

    public struct Section: Codable, Equatable, Sendable {
        public var title: String
        public var entries: [Entry]

        public init(title: String, entries: [Entry]) { (self.title, self.entries) = (title, entries) }
    }

    public var profileId: String
    public var sections: [Section]

    public init(profileId: String, sections: [Section]) { (self.profileId, self.sections) = (profileId, sections) }

    public static let appGroup = "group.enterprises.legitimate.rabbit-ears"

    /// Holds `snapshot.json` and the art it names; nil without the App Group entitlement.
    public static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "TopShelf", directoryHint: .isDirectory)
    }

    public static func read(from folder: URL? = folder) -> TopShelfSnapshot? {
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: "snapshot.json")) else { return nil }
        return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
    }
}
