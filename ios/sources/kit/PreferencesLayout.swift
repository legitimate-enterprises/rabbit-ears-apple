/// A page Preferences opens from its own list.
public enum PreferencesSection: CaseIterable, Sendable {
    case browsing, playback, downloads, device, household, friends, account, whatsNew, troubleshooting

    public var title: String {
        switch self {
        case .browsing: "Browsing"
        case .playback: "Playback"
        case .downloads: "Downloads"
        case .device: "This device"
        case .household: "Household"
        case .friends: "Friends"
        case .account: "Account"
        case .whatsNew: "What\u{2019}s new"
        case .troubleshooting: "Troubleshooting"
        }
    }
}

extension PreferencesLayout {
    /// Preferences' own list: a kid's Playback alone; `downloads` where this iPhone downloads, `household` for
    /// an adult, `friends` where Friends is offered.
    public static func sections(kid: Bool, downloads: Bool, household: Bool, friends: Bool) -> [[PreferencesSection]] {
        guard !kid else { return [[.playback]] }
        return [
            [.browsing, .playback] + (downloads ? [.downloads] : []) + [.device],
            (household ? [.household] : []) + (friends ? [.friends] : []) + [.account],
            [.whatsNew, .troubleshooting],
        ]
    }
}
