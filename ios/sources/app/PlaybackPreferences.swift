import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Autoplay, how far the players' skip controls jump, and the profile's languages.
struct PlaybackPreferences: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var languages: TrackLanguages?

    var body: some View {
        List {
            if let profile = model.activeProfile {
                Section {
                    Toggle(
                        isOn: Binding(get: { profile.autoplay ?? true }, set: { save(profile, autoplay: $0) })
                    ) {
                        SettingText(
                            title: "Autoplay", detail: "Play what\u{2019}s up next 10 seconds after a title ends.")
                    }
                }
                .preferencesRows()
                skip("Skip forward", profile.skipForward) { save(profile, skipForward: $0) }
                skip("Skip back", profile.skipBack) { save(profile, skipBack: $0) }
                Section {
                    language("Audio language", profile.audioLanguage, languages?.audio) {
                        save(profile, audioLanguage: $0)
                    }
                    language("Subtitle language", profile.subtitleLanguage, languages?.subtitle) {
                        save(profile, subtitleLanguage: $0)
                    }
                }
                .preferencesRows()
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error).preferencesRows() }
            }
        }
        .preferencesPage("Playback")
        .task { languages = await model.trackLanguages() }
    }

    private func language(
        _ title: String, _ current: String?, _ listed: [String]?, set: @escaping (String) -> Void
    ) -> some View {
        Picker(title, selection: Binding(get: { current ?? "" }, set: set)) {
            Text("Default").tag("")
            ForEach(Account.languageChoices(listed, keeping: current), id: \.self) {
                Text(Format.language($0)).tag($0)
            }
        }
    }

    private func skip(_ title: String, _ amount: SkipSeconds, set: @escaping (SkipSeconds) -> Void) -> some View {
        Section(title) {
            Picker(title, selection: Binding(get: { amount }, set: set)) {
                ForEach(SkipSeconds.allCases, id: \.self) {
                    Text("\($0.rawValue) s").accessibilityLabel($0.label).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private func save(
        _ profile: Account, autoplay: Bool? = nil, skipForward: SkipSeconds? = nil, skipBack: SkipSeconds? = nil,
        audioLanguage: String? = nil, subtitleLanguage: String? = nil
    ) {
        Task {
            do {
                try await model.savePreferences(
                    for: profile, color: nil, hideKidsContent: nil, autoplay: autoplay, skipForward: skipForward,
                    skipBack: skipBack, audioLanguage: audioLanguage, subtitleLanguage: subtitleLanguage)
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}
