import RabbitEarsAPI

/// A page of Preferences, in the order its top level lists them.
public enum PreferencesSection: CaseIterable, Hashable, Sendable {
    case browsing, playback, thisAppleTV, household, whatsNew, troubleshooting

    public var title: String {
        switch self {
        case .browsing: "Browsing"
        case .playback: "Playback"
        case .thisAppleTV: "This Apple TV"
        case .household: "Household"
        case .whatsNew: "What\u{2019}s new"
        case .troubleshooting: "Troubleshooting"
        }
    }

    /// The top level's sections: a kid's Playback alone, Household only where there is one to show.
    public static func shown(kid: Bool, household: Bool) -> [PreferencesSection] {
        kid ? [.playback] : allCases.filter { $0 != .household || household }
    }

    /// Beneath the page's title, what its settings are for.
    public var detail: String {
        switch self {
        case .browsing: "What you browse, and which rows Home shows in what order."
        case .playback: "Autoplay, and how far a click on the remote jumps."
        case .thisAppleTV: "For every profile on this Apple TV."
        case .household: "The adults and kids of this household."
        case .whatsNew: "What each update of Rabbit Ears changed on Apple TV."
        case .troubleshooting: "This Apple TV\u{2019}s details for your server\u{2019}s admin, and ways to start over."
        }
    }

    /// What the section is set to, beside its name on the top level; nil
    /// where the section has nothing to name for `profile`.
    public func summary(of profile: Account?, memory: ProfileMemory) -> String? {
        switch self {
        case .browsing:
            guard let profile, profile.kind == .adult else { return nil }
            return profile.hideKidsContent == true ? "Kids\u{2019} content hidden" : "Kids\u{2019} content shown"
        case .playback:
            return profile.map { "\($0.skipForward.rawValue) s ahead, \($0.skipBack.rawValue) s back" }
        case .thisAppleTV:
            return "Remember profile \(memory.remember ? "on" : "off")"
        case .household, .troubleshooting:
            return nil
        case .whatsNew:
            return Changelog.version
        }
    }
}
