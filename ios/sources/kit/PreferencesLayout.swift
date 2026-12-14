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
