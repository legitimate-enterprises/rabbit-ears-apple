import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Preferences' top level: a row for each section, with what it is set to, opening its page.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(Browser.self) private var browser
    @FocusState private var focus: PreferencesSection?
    /// The section last opened, which takes focus again on return from its page.
    @State private var opened = PreferencesSection.browsing

    var body: some View {
        SettingsPage {
            if let profile = model.activeProfile {
                Avatar(account: profile, size: 300)
            }
            Text("Preferences").font(.system(size: 72, weight: .bold))
        } rows: {
            let sections = PreferencesSection.shown(
                kid: model.activeProfile.map({ $0.kind != .adult }) == true, household: model.householdPage != nil)
            ForEach(sections, id: \.self) { section in
                Button {
                    opened = section
                    browser.open(.preferencesSection(section))
                } label: {
                    HStack(spacing: 16) {
                        Text(section.title)
                        Spacer()
                        if let summary = section == .household
                            ? model.householdPage?.name
                            : section.summary(of: model.activeProfile, memory: model.profileMemory)
                        {
                            Text(summary).fontWeight(.regular).foregroundStyle(Theme.secondary)
                        }
                        Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(TVButtonStyle())
                .focused($focus, equals: section)
            }
        }
        .defaultFocus($focus, opened)
        .onAppear { if model.activeProfile.map({ $0.kind != .adult }) == true { opened = .playback } }
    }
}

/// One section of Preferences, with the settings it holds.
struct PreferencesSectionView: View {
    @Environment(AppModel.self) private var model
    let section: PreferencesSection
    @State private var error: String?
    @State private var languages: TrackLanguages?

    var body: some View {
        SettingsPage {
            Text(section.title).font(.system(size: 72, weight: .bold))
            Text(section.detail).font(.system(size: 28)).foregroundStyle(Theme.secondary)
        } rows: {
            switch section {
            case .browsing: browsing
            case .playback: playback
            case .device: thisAppleTV
            case .household: household
            case .whatsNew: WhatsNewList()
            case .troubleshooting: TroubleshootingList()
            case .downloads, .friends, .account: EmptyView()  // Not on Apple TV.
            }
            if let error { Text(error).font(.system(size: 28)).foregroundStyle(Theme.amber) }
        }
    }

    // The profile's own, on every device it signs in on.
    @ViewBuilder private var browsing: some View {
        if let profile = model.activeProfile {
            if profile.kind == .adult {
                setting(
                    "Hide kids\u{2019} content",
                    "Movies, shows and YouTube channels for kids stay out of your browsing.",
                    Binding(get: { profile.hideKidsContent == true }, set: { save(profile, hideKidsContent: $0) }))
            }
            homeRows(profile)
        }
    }

    @ViewBuilder private var playback: some View {
        if let profile = model.activeProfile {
            setting(
                "Autoplay", "Play what\u{2019}s up next 10 seconds after a title ends.",
                Binding(get: { profile.autoplay ?? true }, set: { save(profile, autoplay: $0) }))
            amount("Skip forward", "How far a click right on the remote jumps.", profile.skipForward) {
                save(profile, skipForward: $0)
            }
            amount("Skip back", "How far a click left on the remote jumps.", profile.skipBack) {
                save(profile, skipBack: $0)
            }
            language("Audio language", profile.audioLanguage, languages?.audio) { save(profile, audioLanguage: $0) }
            language("Subtitle language", profile.subtitleLanguage, languages?.subtitle) {
                save(profile, subtitleLanguage: $0)
            }
        }
    }

    @ViewBuilder private var thisAppleTV: some View {
        @Bindable var model = model
        setting(
            "Remember profile",
            "Open as the last profile used on this Apple TV, without Who\u{2019}s watching.",
            $model.profileMemory.remember)
        if model.profileMemory.remember {
            setting(
                "Skip PIN", "Don\u{2019}t ask for that profile\u{2019}s PIN when Rabbit Ears opens.",
                $model.profileMemory.skipPin)
        }
    }

    /// Who is in it, read only; it is renamed and managed on a phone, a Mac or the web.
    @ViewBuilder private var household: some View {
        if let page = model.householdPage {
            Text(page.name).font(.system(size: 40, weight: .bold))
            members("Adults", page.adults)
            members("Kids", page.kids)
        }
    }

    @ViewBuilder
    private func members(_ title: String, _ members: [Account]) -> some View {
        if !members.isEmpty {
            Text(title).font(.system(size: 28)).foregroundStyle(Theme.secondary)
            ForEach(members, id: \.id) { member in
                HStack(spacing: 24) {
                    Avatar(account: member, size: 80)
                    Text(member.name).font(.system(size: 32, weight: .semibold))
                    Spacer()
                    if member.pending { Text("Invited").font(.system(size: 28)).foregroundStyle(Theme.secondary) }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func save(
        _ profile: Account, hideKidsContent: Bool? = nil, autoplay: Bool? = nil, skipForward: SkipSeconds? = nil,
        skipBack: SkipSeconds? = nil, audioLanguage: String? = nil, subtitleLanguage: String? = nil
    ) {
        Task {
            do {
                try await model.savePreferences(
                    for: profile, color: nil, hideKidsContent: hideKidsContent, autoplay: autoplay,
                    skipForward: skipForward, skipBack: skipBack, audioLanguage: audioLanguage,
                    subtitleLanguage: subtitleLanguage)
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }

    /// Each of Home's rows: a click turns it on or off, and the arrows beside it move it.
    private func homeRows(_ profile: Account) -> some View {
        let rows = profile.homeRowSettings
        return VStack(alignment: .leading, spacing: 14) {
            Text("Home").font(.system(size: 40, weight: .bold))
            ForEach(Array(rows.enumerated()), id: \.element.kind) { index, row in
                HStack(spacing: 20) {
                    Button {
                        saveHomeRows(profile) { $0[index].enabled.toggle() }
                    } label: {
                        HStack {
                            Text(row.kind.label)
                            Spacer()
                            Text(row.enabled ? "On" : "Off").foregroundStyle(Theme.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(TVButtonStyle())
                    .accessibilityValue(row.enabled ? "On" : "Off")
                    Button {
                        saveHomeRows(profile) { $0.swapAt(index, index - 1) }
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(TVButtonStyle())
                    .disabled(index == 0)
                    .accessibilityLabel("Move \(row.kind.label) up")
                    Button {
                        saveHomeRows(profile) { $0.swapAt(index, index + 1) }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(TVButtonStyle())
                    .disabled(index == rows.count - 1)
                    .accessibilityLabel("Move \(row.kind.label) down")
                }
            }
            Text("Continue watching is always first.").font(.system(size: 26)).foregroundStyle(Theme.secondary)
        }
    }

    private func saveHomeRows(_ profile: Account, _ change: @escaping (inout [HomeRowSetting]) -> Void) {
        Task {
            do {
                try await model.saveHomeRows(of: profile, change)
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }

    /// Each press moves to the next amount, after the last back to the first.
    private func amount(
        _ title: String, _ detail: String, _ amount: SkipSeconds, set: @escaping (SkipSeconds) -> Void
    ) -> some View {
        let all = SkipSeconds.allCases
        return VStack(alignment: .leading, spacing: 14) {
            Button {
                set(all[((all.firstIndex(of: amount) ?? 0) + 1) % all.count])
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(amount.label).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(TVButtonStyle())
            .accessibilityValue(amount.label)
            Text(detail).font(.system(size: 26)).foregroundStyle(Theme.secondary)
        }
    }

    private func language(
        _ title: String, _ current: String?, _ listed: [String]?, set: @escaping (String) -> Void
    ) -> some View {
        let shown = current.map(Format.language) ?? "Default"
        return Menu {
            Button("Default") { set("") }
            ForEach(Account.languageChoices(listed, keeping: current), id: \.self) { code in
                Button(Format.language(code)) { set(code) }
            }
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text(shown).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(TVButtonStyle())
        .accessibilityValue(shown)
        .task { languages = await model.trackLanguages() }
    }

    private func setting(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                isOn.wrappedValue.toggle()
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(isOn.wrappedValue ? "On" : "Off").foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(TVButtonStyle())
            .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
            Text(detail).font(.system(size: 26)).foregroundStyle(Theme.secondary)
        }
    }
}

/// As the Settings app lays out its pages: what the page is on the left, its rows on the right.
private struct SettingsPage<Side: View, Rows: View>: View {
    @ViewBuilder var side: Side
    @ViewBuilder var rows: Rows

    var body: some View {
        HStack(spacing: 80) {
            VStack(spacing: 32) { side }
                .multilineTextAlignment(.center)
                .frame(width: 680)
            VStack(alignment: .leading, spacing: 20) { rows }
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
        }
        .padding(Theme.safeArea)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
    }
}
