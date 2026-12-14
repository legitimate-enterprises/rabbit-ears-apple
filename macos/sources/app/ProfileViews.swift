import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct ProfileMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Browser.self) private var browser

    var body: some View {
        Menu {
            Button("Switch profile") { Task { await model.switchProfile() } }
            if model.offersPreferences { Button("Preferences…") { browser.openPreferences() } }
            Divider()
            Button("Sign out") { Task { await model.signOut() } }
        } label: {
            HStack(spacing: 8) {
                if let profile = model.activeProfile { Avatar(account: profile, size: 22) }
                Text(model.activeProfile?.name ?? "").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Spacer()
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Profile: \(model.activeProfile?.name ?? "")")
    }
}

/// Preferences' sections, listed beside the pane in this order.
enum PreferencesPane: Hashable, CaseIterable {
    case browsing, playback, downloads, thisMac, household, friends, account, whatsNew, troubleshooting

    var title: String {
        switch self {
        case .browsing: "Browsing"
        case .playback: "Playback"
        case .downloads: "Downloads"
        case .thisMac: "This device"
        case .household: "Household"
        case .friends: "Friends"
        case .account: "Account"
        case .whatsNew: "What\u{2019}s new"
        case .troubleshooting: "Troubleshooting"
        }
    }

    /// A kid's Playback alone. Downloads only where this Mac downloads, Household only for an adult, Friends
    /// only once the server offers them.
    static func shown(kid: Bool, downloads: Bool, household: Bool, friends: Bool) -> [PreferencesPane] {
        guard !kid else { return [.playback] }
        return allCases.filter {
            ($0 != .downloads || downloads) && ($0 != .household || household) && ($0 != .friends || friends)
        }
    }
}

/// The active profile's preferences, a page of the main window: each saved as
/// it is changed, with what an adult manages of their own account, and their friends. A kid's are their Playback.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State var pane = PreferencesPane.browsing
    @State private var error: String?
    @State private var settingPin = false
    @State private var leaving = false
    @State private var changingPassword = false
    @State private var deleting = false
    @State private var linkingTV = false
    @State private var friends: FriendsModel?
    @State private var languages: TrackLanguages?

    var body: some View {
        HStack(spacing: 0) {
            if let profile = model.activeProfile {
                sections(profile).frame(width: 210)
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    detail(profile)
                    if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.red) }
                }
                .padding(EdgeInsets(top: 24, leading: 28, bottom: 24, trailing: 28))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageTitle("Preferences")
        .onAppear { if model.activeProfile.map({ $0.kind != .adult }) == true { pane = .playback } }
        .sheet(isPresented: $settingPin) { if let profile = model.activeProfile { PinSheet(member: profile) } }
        .sheet(isPresented: $changingPassword) { ChangePasswordView() }
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .sheet(isPresented: $linkingTV) { LinkTVSheet() }
        .confirmationDialog("Leave this household?", isPresented: $leaving) {
            Button("Leave", role: .destructive) { leave() }
        } message: {
            Text("You stay in your own household, and nothing of yours is deleted.")
        }
        // A household live event, as a request received or accepted elsewhere, reads them again.
        .task(id: model.live.household) {
            let next = friends ?? FriendsModel(app: model)
            await next.load()
            friends = next
        }
    }

    /// The profile, its color, and the sections to pick from.
    private func sections(_ profile: Account) -> some View {
        let received = friends?.waiting ?? 0
        let offers = friends?.householdOffers.count ?? 0
        let panes = PreferencesPane.shown(
            kid: profile.kind != .adult, downloads: model.downloads != nil, household: model.householdPage != nil,
            friends: friends?.offered == true)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Avatar(account: profile, size: 36)
                Text(profile.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            // A Gravatar picture covers the color, so it is not offered; nor to a kid, who cannot set it.
            if profile.avatarUrl == nil, profile.kind == .adult {
                ColorSwatches(selection: Binding(get: { profile.color }, set: { save(profile, color: $0) }))
            }
            List(selection: $pane) {
                ForEach(panes, id: \.self) { pane in
                    HStack {
                        Text(pane.title)
                        Spacer()
                        let count = pane == .friends ? received : pane == .household ? offers : 0
                        if count > 0 {
                            Text("\(count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.red, in: .capsule)
                        }
                        if pane == .whatsNew { Text(Changelog.version).foregroundStyle(Theme.secondary) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        pane == .friends && received > 0
                            ? "Friends, \(received) waiting"
                            : pane == .household && offers > 0
                                ? "Household, \(offers) waiting"
                                : pane == .whatsNew ? "\(pane.title), \(Changelog.version)" : pane.title
                    )
                    .tag(pane)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .accessibilityLabel("Preferences sections")
        }
        .padding(EdgeInsets(top: 20, leading: 10, bottom: 12, trailing: 10))
    }

    /// The pane picked. Home's rows and the friends list fill its height; the rest scroll.
    @ViewBuilder
    private func detail(_ profile: Account) -> some View {
        switch pane {
        case .browsing: browsing(profile)
        case .friends:
            if let friends, friends.offered { FriendsView(model: friends).needsServer(.friends) }
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    title
                    scrolling(profile)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func scrolling(_ profile: Account) -> some View {
        @Bindable var model = model
        switch pane {
        case .playback:
            SettingRow(title: "Autoplay", detail: "Play what’s up next 10 seconds after a title ends.") {
                Toggle(
                    "Autoplay", isOn: Binding(get: { profile.autoplay ?? true }, set: { save(profile, autoplay: $0) })
                )
                .toggleStyle(.switch)
            }
            skipPicker("Skip forward", profile.skipForward) { save(profile, skipForward: $0) }
            skipPicker("Skip back", profile.skipBack) { save(profile, skipBack: $0) }
            languagePicker("Audio language", profile.audioLanguage, languages?.audio) {
                save(profile, audioLanguage: $0)
            }
            languagePicker("Subtitle language", profile.subtitleLanguage, languages?.subtitle) {
                save(profile, subtitleLanguage: $0)
            }
        case .downloads:
            if let store = model.downloads { DownloadsSection(store: store, profile: profile) }
        case .thisMac:
            SettingRow(
                title: "Remember profile", detail: "Open as the last profile used on this Mac, without Who’s watching."
            ) { Toggle("Remember profile", isOn: $model.profileMemory.remember).toggleStyle(.switch) }
            if model.profileMemory.remember {
                SettingRow(title: "Skip PIN", detail: "Don’t ask for that profile’s PIN when Rabbit Ears opens.") {
                    Toggle("Skip PIN", isOn: $model.profileMemory.skipPin).toggleStyle(.switch)
                }
                .padding(.leading, 20)
            }
            SettingRow(title: "Link a TV", detail: "Sign in a TV with the code it shows.") {
                Button("Link a TV…") { linkingTV = true }.buttonStyle(SecondaryButtonStyle())
            }
        case .household: HouseholdPane(friends: friends)
        case .account: account(profile)
        case .whatsNew: WhatsNewList()
        case .troubleshooting: TroubleshootingPane()
        default: EmptyView()
        }
    }

    private var title: some View { Text(pane.title).font(.system(size: 20, weight: .bold)) }

    /// Hide kids' content, then Home's rows after Continue watching, each with its switch, dragged into order.
    private func browsing(_ profile: Account) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            title
            SettingRow(
                title: "Hide kids’ content", detail: "Leave movies, shows and channels for kids out of your browsing."
            ) {
                Toggle(
                    "Hide kids’ content",
                    isOn: Binding(get: { profile.hideKidsContent == true }, set: { save(profile, hideKidsContent: $0) })
                )
                .toggleStyle(.switch)
            }
            heading("Home")
            List {
                ForEach(profile.homeRowSettings, id: \.kind) { row in
                    Toggle(
                        row.kind.label,
                        isOn: Binding(
                            get: { row.enabled },
                            set: { on in
                                saveHomeRows(profile) {
                                    $0 = $0.map { $0.kind == row.kind ? .init(kind: $0.kind, enabled: on) : $0 }
                                }
                            })
                    )
                    .toggleStyle(.switch)
                }
                .onMove { from, to in saveHomeRows(profile) { $0.move(fromOffsets: from, toOffset: to) } }
            }
            .accessibilityLabel("Home rows")
            Text("Drag a row to move it. Continue Watching is always first.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }

    /// The account's buttons, one per row, the destructive ones below a divider.
    @ViewBuilder
    private func account(_ profile: Account) -> some View {
        let admin = profile.isAdmin ? model.endpoint?.resolve("/admin/") : nil
        let rows = PreferencesLayout.account(ownPin: model.setsOwnPin, admin: admin != nil, visiting: model.visiting)
            .flatMap { $0 }
        Group {
            ForEach(rows.filter { !$0.isDestructive }, id: \.self) { accountRow($0, admin: admin) }
            Divider()
            ForEach(rows.filter(\.isDestructive), id: \.self) { accountRow($0, admin: admin) }
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    /// Admin opens the server's admin in the browser; the rest open a sheet or confirm first.
    private func accountRow(_ row: AccountRow, admin: URL?) -> some View {
        SettingRow(title: row.title) {
            Button(row == .admin ? row.title : row.title + "…", role: row.isDestructive ? .destructive : nil) {
                switch row {
                case .password: changingPassword = true
                case .pin: settingPin = true
                case .admin: if let admin { openURL(admin) }
                case .leave: leaving = true
                case .delete: deleting = true
                }
            }
        }
    }

    private func skipPicker(
        _ title: String, _ amount: SkipSeconds, set: @escaping (SkipSeconds) -> Void
    ) -> some View {
        SettingRow(title: title) {
            Picker(title, selection: Binding(get: { amount }, set: set)) {
                ForEach(SkipSeconds.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        }
    }

    private func languagePicker(
        _ title: String, _ current: String?, _ listed: [String]?, set: @escaping (String) -> Void
    ) -> some View {
        SettingRow(title: title) {
            Picker(title, selection: Binding(get: { current ?? "" }, set: set)) {
                Text("Default").tag("")
                ForEach(Account.languageChoices(listed, keeping: current), id: \.self) {
                    Text(Format.language($0)).tag($0)
                }
            }
            .task { languages = await model.trackLanguages() }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }

    private func leave() {
        Task {
            do {
                try await model.leaveHousehold()
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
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

    private func save(
        _ profile: Account, color: String? = nil, hideKidsContent: Bool? = nil, autoplay: Bool? = nil,
        skipForward: SkipSeconds? = nil, skipBack: SkipSeconds? = nil, audioLanguage: String? = nil,
        subtitleLanguage: String? = nil
    ) {
        Task {
            do {
                try await model.savePreferences(
                    for: profile, color: color, hideKidsContent: hideKidsContent, autoplay: autoplay,
                    skipForward: skipForward, skipBack: skipBack, audioLanguage: audioLanguage,
                    subtitleLanguage: subtitleLanguage)
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}

struct ColorSwatches: View {
    @Binding var selection: String?

    var body: some View {
        // Four to a row, to fit the section list's width.
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(26), spacing: 12), count: 4), alignment: .leading, spacing: 12
        ) {
            ForEach(ProfilePalette.colors, id: \.self) { hex in
                let picked = selection?.uppercased() == hex
                Button {
                    selection = hex
                } label: {
                    Circle().fill(Color(hex: ProfilePalette.rgb(hex) ?? 0)).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Theme.primary, lineWidth: picked ? 2 : 0).padding(-3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(hex)")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
        .padding(3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color")
    }
}
