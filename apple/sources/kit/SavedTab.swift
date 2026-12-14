import Foundation

/// The defaults keys the Mac and TV apps keep a page's last tab under, as the tab's raw value.
public enum SavedTab {
    public static let music = "music.tab"
    public static let youTube = "youtube.tab"

    /// Carries a tab kept under its title, or under the TV's former key, to
    /// its raw value under the one key, so no saved tab resets; once moved,
    /// a value stays as it is.
    public static func migrate(_ defaults: UserDefaults = .standard) {
        carry(MusicTab.self, \.title, from: [music, "music.chip"], to: music, defaults)
        carry(YouTubeTab.self, \.title, from: [youTube, "youtube.chip"], to: youTube, defaults)
    }

    private static func carry<Tab: CaseIterable & RawRepresentable<String>>(
        _: Tab.Type, _ title: (Tab) -> String, from keys: [String], to key: String, _ defaults: UserDefaults
    ) {
        for old in keys {
            guard let value = defaults.string(forKey: old) else { continue }
            let tab = Tab(rawValue: value) ?? Tab.allCases.first { title($0) == value }
            if old != key { defaults.removeObject(forKey: old) }
            if let tab { defaults.set(tab.rawValue, forKey: key) }
        }
    }
}
