import Foundation

/// The reverse-DNS name every identifier the apps register starts with: log subsystems, the keychain
/// service, queues, notifications and background sessions. The Top Shelf extension, which has no kit,
/// spells its App Group out.
public enum AppIdentifier {
    public static let base = "enterprises.legitimate.rabbit-ears"
}

extension Notification.Name {
    /// Posted with an item's id for the browsing views to play it next.
    public static let playNext = Notification.Name("\(AppIdentifier.base).play-next")
}
