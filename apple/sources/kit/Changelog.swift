import Foundation

/// One day of the app's changelog: what changed for its users that day.
public struct ChangelogEntry: Decodable, Equatable, Sendable {
    /// Midnight UTC of the entry's calendar day.
    public let date: Date
    public let changes: [String]

    private enum CodingKeys: String, CodingKey { case date, changes }

    private static let day = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let text = try container.decode(String.self, forKey: .date)
        // Formatting back rejects what parsing alone lets through, as 2026-12-5 or 2026-02-30.
        guard let date = try? Self.day.parse(text), Self.day.format(date) == text else {
            throw DecodingError.dataCorruptedError(forKey: .date, in: container, debugDescription: "not YYYY-MM-DD")
        }
        let changes = try container.decode([String].self, forKey: .changes)
        guard !changes.isEmpty, !changes.contains(where: \.isEmpty) else {
            throw DecodingError.dataCorruptedError(
                forKey: .changes, in: container, debugDescription: "no changes, or an empty one")
        }
        self.date = date
        self.changes = changes
    }

    /// The day in `locale`'s long form, "December 5, 2026" in US English, the
    /// same day in every time zone.
    public func dateText(locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale, timeZone: .gmt))
    }
}

/// The changelog file each app bundles from the repository's root, newest entry first.
public enum Changelog {
    #if os(macOS)
        public static let resource = "changelog-macos"
    #elseif os(tvOS)
        public static let resource = "changelog-tvos"
    #else
        public static let resource = "changelog-ios"
    #endif

    public static func decode(_ data: Data) throws -> [ChangelogEntry] {
        let entries = try JSONDecoder().decode([ChangelogEntry].self, from: data)
        guard zip(entries, entries.dropFirst()).allSatisfy({ $0.date >= $1.date }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "entries not newest first"))
        }
        return entries
    }

    /// The app's own changelog; a missing or malformed file reads as empty,
    /// which the unit suite catches before it ships.
    public static func bundled() -> [ChangelogEntry] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? decode(data)) ?? []
    }

    /// The installed app's version, M.m.N.
    public static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
