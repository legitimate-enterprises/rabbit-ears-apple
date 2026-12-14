/// A page of Preferences, in the order a full list holds them; each device lists those it offers.
public enum PreferencesSection: CaseIterable, Hashable, Sendable {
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
