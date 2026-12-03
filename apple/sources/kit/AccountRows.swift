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

    /// Leaving and deleting, which confirm first.
    public var isDestructive: Bool { self == .leave || self == .delete }
}

/// What of Preferences a profile sees, in the groups the pages draw, with no group empty.
public enum PreferencesLayout {
    /// The Account page: `ownPin` where the profile sets its own PIN, `admin`
    /// where it administers the server, `visiting` where it is a household's guest.
    public static func account(ownPin: Bool, admin: Bool, visiting: Bool) -> [[AccountRow]] {
        [[.password] + (ownPin ? [.pin] : []) + (visiting ? [.leave] : []), admin ? [.admin] : [], [.delete]]
            .filter { !$0.isEmpty }
    }
}
