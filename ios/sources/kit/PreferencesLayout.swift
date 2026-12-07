/// A page Preferences opens from its own list.
public enum PreferencesSection: CaseIterable, Sendable {
    case browsing, playback, downloads, device, household, friends, account, whatsNew

    public var title: String {
        switch self {
        case .browsing: "Browsing"
        case .playback: "Playback"
        case .downloads: "Downloads"
        case .device: "This iPhone"
        case .household: "Household"
        case .friends: "Friends"
        case .account: "Account"
        case .whatsNew: "What\u{2019}s new"
        }
    }
}

extension PreferencesLayout {
    /// Preferences' own list: `downloads` where this iPhone downloads, `household` for an adult, `friends`
    /// where Friends is offered.
    public static func sections(downloads: Bool, household: Bool, friends: Bool) -> [[PreferencesSection]] {
        [
            [.browsing, .playback] + (downloads ? [.downloads] : []) + [.device],
            (household ? [.household] : []) + (friends ? [.friends] : []) + [.account],
            [.whatsNew],
        ]
    }
}
