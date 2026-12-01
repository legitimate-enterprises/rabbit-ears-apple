/// A page Preferences opens from its own list.
public enum PreferencesSection: CaseIterable, Sendable {
    case browsing, playback, downloads, device, friends, account

    public var title: String {
        switch self {
        case .browsing: "Browsing"
        case .playback: "Playback"
        case .downloads: "Downloads"
        case .device: "This iPhone"
        case .friends: "Friends"
        case .account: "Account"
        }
    }
}

/// A row of Preferences' Account page.
public enum AccountRow: Sendable {
    case password, pin, admin, leave, delete

    public var title: String {
        switch self {
        case .password: "Password"
        case .pin: "PIN"
        case .admin: "Admin"
        case .leave: "Leave this household"
        case .delete: "Delete account"
        }
    }
}

/// What of Preferences a profile sees, in the groups the pages draw, with no group empty.
public enum PreferencesLayout {
    /// Preferences' own list: `downloads` where this iPhone downloads, `friends` where Friends is offered.
    public static func sections(downloads: Bool, friends: Bool) -> [[PreferencesSection]] {
        [
            [.browsing, .playback] + (downloads ? [.downloads] : []) + [.device],
            (friends ? [.friends] : []) + [.account],
        ]
    }

    /// The Account page: `ownPin` where the profile sets its own PIN, `admin`
    /// where it administers the server, `visiting` where it is a household's guest.
    public static func account(ownPin: Bool, admin: Bool, visiting: Bool) -> [[AccountRow]] {
        [[.password] + (ownPin ? [.pin] : []) + (visiting ? [.leave] : []), admin ? [.admin] : [], [.delete]]
            .filter { !$0.isEmpty }
    }
}
