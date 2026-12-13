import Foundation
import RabbitEarsAPI

/// The server's eight profile colors. A profile wears the one the server
/// gives it; cast and crew without a headshot take one by id.
public enum ProfilePalette {
    public static let colors = [
        "#3C4170", "#2E6B5B", "#6B3A2E", "#5B4A8A", "#8A5A2B", "#2E5B8A", "#6B2E5A", "#4A6B2E",
    ]

    /// `#RRGGBB` as 0xRRGGBB; nil for anything else.
    public static func rgb(_ hex: String) -> UInt32? {
        guard hex.count == 7, hex.first == "#" else { return nil }
        return UInt32(hex.dropFirst(), radix: 16)
    }

    /// The color an id picks, from its last byte as the server's ShownColor
    /// does: random in a UUIDv7 and the same on every launch.
    public static func color(for id: UID) -> String { colors[Int(id.uuid.uuid.15) % colors.count] }

    /// Stable per id, so a person keeps their placeholder everywhere.
    public static func placeholder(_ id: UID) -> UInt32 { rgb(color(for: id)) ?? 0 }
}

/// What every client's profile picture draws: the Gravatar when the server has one, else the initial on `rgb`.
public struct PersonFace: Hashable, Sendable {
    public let id: UID
    public let name: String
    public let rgb: UInt32
    /// False for an account the server said has no picture; true where it has not said, and a 404 answers.
    public let asksServer: Bool
    /// Changes exactly when the picture does, so a view reloads on it.
    public let avatarUrl: String?

    public init(id: UID, name: String, rgb: UInt32, asksServer: Bool = true, avatarUrl: String? = nil) {
        (self.id, self.name, self.rgb, self.asksServer, self.avatarUrl) = (id, name, rgb, asksServer, avatarUrl)
    }

    public init(_ account: Account) {
        self.init(
            id: account.id, name: account.name, rgb: account.rgb, asksServer: account.avatarUrl != nil,
            avatarUrl: account.avatarUrl)
    }
}

extension Account {
    /// The server's color for this profile; the first stands in for none.
    public var rgb: UInt32 { color.flatMap(ProfilePalette.rgb) ?? ProfilePalette.rgb(ProfilePalette.colors[0]) ?? 0 }
}
