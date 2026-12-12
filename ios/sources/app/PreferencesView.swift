import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The active profile's own preferences, pushed onto the tab's stack: Color
/// here, and a page for each section, every setting saved as it is changed. A kid's are their Playback.
/// This iPhone's settings are this iPhone's alone. On a wide iPad the sections' pages open beside
/// the list instead.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.shellLayout) private var layout
    @State private var error: String?
    @State private var friends: FriendsModel?
    @State private var chosen = PreferencesSection.browsing

    var body: some View {
        Group {
            if layout.wide, let profile = model.activeProfile {
                HStack(spacing: 0) {
                    // Wide enough for the eight color swatches in one row.
                    list.frame(width: 384)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    page(chosen, profile).id(chosen).frame(maxWidth: .infinity)
                }
            } else {
                list
            }
        }
        .preferencesPage("Preferences")
        .onAppear { if model.activeProfile?.kind == .kid { chosen = .playback } }
        // A household live event, as a request received or accepted elsewhere, reads them again.
        .task(id: model.live.household) {
            let next = friends ?? FriendsModel(app: model)
            await next.load()
            friends = next
        }
    }

    private var list: some View {
        List {
            if let profile = model.activeProfile {
                Section {
                    HStack(spacing: 14) {
                        Avatar(account: profile, size: 64)
                        Text(profile.name).font(.system(size: 20, weight: .bold))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    // A kid cannot set their own color.
                    if profile.avatarUrl == nil, profile.kind != .kid {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Color").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            ColorSwatches(selected: profile.color) { save(profile, color: $0) }
                        }
                    }
                    if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error) }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
                let sections = PreferencesLayout.sections(
                    kid: profile.kind == .kid, downloads: model.downloads != nil, household: model.householdPage != nil,
                    friends: friends?.offered == true)
                ForEach(sections, id: \.self) { group in
                    Section {
                        ForEach(group, id: \.self) { section in link(section, profile) }
                    }
                    .preferencesRows()
                }
            }
        }
    }

    @ViewBuilder
    private func link(_ section: PreferencesSection, _ profile: Account) -> some View {
        let link = Group {
            if layout.wide {
                Button {
                    chosen = section
                } label: {
                    label(section).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(chosen == section ? Theme.amber : Theme.primary)
                .accessibilityAddTraits(chosen == section ? .isSelected : [])
            } else {
                NavigationLink {
                    page(section, profile)
                } label: {
                    label(section).frame(minHeight: 44)
                }
            }
        }
        if section == .friends { link.needsServer(.friends) } else { link }
    }

    private func label(_ section: PreferencesSection) -> some View {
        HStack {
            Text(section == .device ? "This \(UIDevice.current.model)" : section.title)
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if let friends, section == .friends || section == .household {
                let received = section == .friends ? friends.waiting : friends.householdOffers.count
                if received > 0 {
                    Text("\(received)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.error, in: .capsule)
                        .accessibilityLabel("\(received) waiting")
                }
                if section == .friends {
                    Text("\(friends.friends.count)").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                }
            } else if section == .whatsNew {
                Text(Changelog.version).font(.system(size: 15)).foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder
    private func page(_ section: PreferencesSection, _ profile: Account) -> some View {
        switch section {
        case .browsing: BrowsingPreferences()
        case .playback: PlaybackPreferences()
        case .downloads: model.downloads.map { DownloadsPreferences(store: $0, profile: profile) }
        case .device: DevicePreferences()
        case .household: HouseholdPreferences(friends: friends)
        case .friends: friends.map { FriendsScreen(model: $0) }
        case .account: AccountPreferences()
        case .whatsNew: WhatsNewPage()
        case .troubleshooting: TroubleshootingPage()
        }
    }

    private func save(_ profile: Account, color: String) {
        Task {
            do {
                try await model.savePreferences(for: profile, color: color, hideKidsContent: nil)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

extension View {
    /// A Preferences page's list on the app's ground, its title inline.
    func preferencesPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.amber)
            .foregroundStyle(Theme.primary)
    }

    /// A Preferences group's rows on the raised card color.
    func preferencesRows() -> some View { listRowBackground(Theme.raised) }
}

/// Hide kids' content, and the profile's Home rows, each with its switch,
/// dragged into order; Continue watching is always first, so it is not among them.
struct BrowsingPreferences: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?

    var body: some View {
        List {
            if let profile = model.activeProfile {
                Section {
                    Toggle(
                        isOn: Binding(
                            get: { profile.hideKidsContent == true },
                            set: { on in
                                saving {
                                    try await model.savePreferences(for: profile, color: nil, hideKidsContent: on)
                                }
                            })
                    ) {
                        SettingText(
                            title: "Hide kids\u{2019} content",
                            detail: "Movies, shows and YouTube channels for kids stay out of your browsing.")
                    }
                }
                .preferencesRows()
                Section {
                    ForEach(profile.homeRowSettings, id: \.kind) { row in
                        Toggle(
                            isOn: Binding(
                                get: { row.enabled },
                                set: { on in
                                    saveRows {
                                        $0 = $0.map { $0.kind == row.kind ? .init(kind: $0.kind, enabled: on) : $0 }
                                    }
                                })
                        ) {
                            Text(row.kind.label).font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .onMove { from, to in saveRows { $0.move(fromOffsets: from, toOffset: to) } }
                } header: {
                    Text("Home rows")
                } footer: {
                    Text("Drag to reorder. Continue watching is always first.")
                }
                .preferencesRows()
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error).preferencesRows() }
            }
        }
        // Reorder handles on the Home rows; the rows without `onMove` take none.
        .environment(\.editMode, .constant(.active))
        .preferencesPage("Browsing")
    }

    private func saveRows(_ change: @escaping (inout [HomeRowSetting]) -> Void) {
        guard let profile = model.activeProfile else { return }
        saving { try await model.saveHomeRows(of: profile, change) }
    }

    private func saving(_ save: @escaping () async throws -> Void) {
        Task {
            do {
                try await save()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Autoplay, and how far the players' skip controls jump.
struct PlaybackPreferences: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?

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
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error).preferencesRows() }
            }
        }
        .preferencesPage("Playback")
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
        _ profile: Account, autoplay: Bool? = nil, skipForward: SkipSeconds? = nil, skipBack: SkipSeconds? = nil
    ) {
        Task {
            do {
                try await model.savePreferences(
                    for: profile, color: nil, hideKidsContent: nil, autoplay: autoplay, skipForward: skipForward,
                    skipBack: skipBack)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Remember profile, and Skip PIN while it is on: this iPhone's alone. Then Link a TV.
struct DevicePreferences: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Toggle(isOn: $model.profileMemory.remember) {
                    SettingText(
                        title: "Remember profile",
                        detail: "Open as the last profile used on this \(UIDevice.current.model), "
                            + "without Who\u{2019}s watching.")
                }
                if model.profileMemory.remember {
                    Toggle(isOn: $model.profileMemory.skipPin) {
                        SettingText(
                            title: "Skip PIN",
                            detail: "Don\u{2019}t ask for that profile\u{2019}s PIN when Rabbit Ears opens.")
                    }
                }
            }
            .preferencesRows()
            Section {
                NavigationLink {
                    LinkTVPage()
                } label: {
                    SettingText(title: "Link a TV", detail: "Sign in a TV with the code it shows.")
                }
            }
            .preferencesRows()
        }
        .preferencesPage("This \(UIDevice.current.model)")
    }
}

/// What the adult manages of their own account; leaving and deleting confirm first.
struct AccountPreferences: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var error: String?
    @State private var leaving = false
    @State private var deleting = false

    var body: some View {
        List {
            if let profile = model.activeProfile {
                let admin = profile.isAdmin ? model.endpoint?.resolve("/admin/") : nil
                let rows = PreferencesLayout.account(
                    ownPin: model.setsOwnPin, admin: admin != nil, visiting: model.visiting)
                ForEach(rows, id: \.self) { group in
                    Section {
                        ForEach(group, id: \.self) { row in
                            self.row(row, profile, admin: admin)
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .preferencesRows()
                }
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error).preferencesRows() }
            }
        }
        .preferencesPage("Account")
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .confirmationDialog("Leave this household?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { leave() }
        } message: {
            Text("You stay in your own household, and nothing of yours is deleted.")
        }
    }

    @ViewBuilder
    private func row(_ row: AccountRow, _ profile: Account, admin: URL?) -> some View {
        switch row {
        case .password: NavigationLink(row.title) { ChangePasswordView() }.frame(minHeight: 44)
        case .pin: NavigationLink(row.title) { PinPage(member: profile) }.frame(minHeight: 44)
        case .admin:
            Button {
                if let admin { openURL(admin) }
            } label: {
                HStack {
                    Text(row.title)
                    Spacer()
                    Image(systemName: "arrow.up.forward.square").foregroundStyle(Theme.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .foregroundStyle(Theme.primary)
        case .leave:
            Button(row.title, role: .destructive) { leaving = true }.frame(minHeight: 44)
                .foregroundStyle(Theme.error)
        case .delete:
            Button(row.title, role: .destructive) { deleting = true }.frame(minHeight: 44)
                .foregroundStyle(Theme.error)
        }
    }

    private func leave() {
        Task {
            do {
                try await model.leaveHousehold()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
