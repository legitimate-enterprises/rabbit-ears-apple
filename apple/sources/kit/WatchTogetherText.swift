import Foundation
import RabbitEarsAPI

/// What the details page and the player say of a Watch Together.
extension WatchTogetherModel {
    /// A member, alone or not: play, pause and seek go through this model.
    public var inSync: Bool { current != nil }

    /// A member of one nobody has played yet.
    public var inLobby: Bool { current?.started == false }

    /// Whether this device takes part: the profile's other device may, in one this device is not in.
    func isMember(_ together: WatchTogether) -> Bool { together.members.contains(where: isThisDevice) }

    func isThisDevice(_ member: WatchTogetherMember) -> Bool {
        member.accountId == profileId && member.thisDevice != false
    }

    /// The profile's own other device goes by that device's name.
    func name(_ member: WatchTogetherMember) -> String {
        member.accountId == profileId ? member.deviceName : member.name
    }

    /// The other members, earliest first, as in "In sync with Helga and Jason".
    public var others: [String] {
        current?.members.filter { !isThisDevice($0) }.map(name) ?? []
    }

    /// "In sync with Helga and Jason", or "Watch Together" alone in it.
    public var syncLabel: String? {
        guard current != nil else { return nil }
        return others.isEmpty ? "Watch Together" : "In sync with \(Self.names(others))"
    }

    /// "Watch Together · 3 here", over the lobby.
    public var lobbyHeading: String? {
        current.map { "Watch Together · \($0.members.count) here" }
    }

    /// Each member, earliest first, this device's as "You", with their picture.
    public var lobbyMembers: [LobbyMember] {
        (current?.members ?? []).enumerated().map { index, member in
            LobbyMember(id: index, name: isThisDevice(member) ? "You" : name(member), face: member.face)
        }
    }

    /// What closing the player says while others watch on: "Helga and Jason are
    /// still watching Dune."; nil alone, which closes without asking.
    public var stillWatching: String? {
        guard let current, !others.isEmpty else { return nil }
        return "\(Self.names(others)) \(others.count == 1 ? "is" : "are") still watching \(current.title)."
    }

    /// "Helga paused", while another member's pause holds.
    public var pausedNotice: String? {
        guard let current, !current.playing, current.hold == nil, current.pausedById != profileId,
            let name = current.pausedByName
        else { return nil }
        return "\(name) paused"
    }

    /// "Join Helga", naming the earliest member, while one on this title is open to join.
    public var joinLabel: String? {
        guard current == nil, let first = invite?.members.first else { return nil }
        return "Join \(name(first))"
    }

    /// "Alex · iPad" in the waiting list: the profile, and its device when the server names that.
    public static func waitName(_ device: WatchTogetherHoldDevice) -> String {
        device.deviceName.map { "\(device.name) · \($0)" } ?? device.name
    }

    /// "(buffering)", after a device's name in the waiting list.
    public static func waitDetails(_ status: Components.Schemas.WatchTogetherHoldStatus) -> String {
        switch status {
        case .opening: "(opening the player)"
        case .starting: "(starting the stream)"
        case .buffering: "(buffering)"
        case .ready: "(ready)"
        case .notResponding: "(not responding)"
        case .unknown: ""
        }
    }

    /// "Helga", "Helga and Jason", "Helga, Jason and Wren".
    public static func names(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

extension WatchTogetherModel {
    /// Idle: none of the lobby, sync, Join or an invite shows, so More offers Watch together.
    public var canOpen: Bool { !inLobby && syncLabel == nil && joinLabel == nil && invite == nil }
}

public struct LobbyMember: Identifiable, Equatable {
    public let id: Int
    public let name: String
    public let face: PersonFace
}

extension WatchTogetherMember {
    public var face: PersonFace {
        PersonFace(
            id: accountId, name: name, rgb: color.flatMap(ProfilePalette.rgb) ?? ProfilePalette.placeholder(accountId),
            asksServer: avatarUrl != nil, avatarUrl: avatarUrl)
    }
}

@MainActor
extension WatchTogetherModel? {
    /// The model while this device is in sync, when play, pause and seek go through it; nil otherwise.
    public var synced: WatchTogetherModel? { self?.inSync == true ? self : nil }

    /// A play button's label: Play Together while in sync, otherwise `label`.
    public func playLabel(_ label: String) -> String { synced != nil ? "Play Together" : label }
}
