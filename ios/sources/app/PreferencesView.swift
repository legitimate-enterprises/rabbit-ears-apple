import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The active adult's own preferences, saved as each is changed, with what
/// they manage of their own account, and their friends; Remember profile
/// and Skip PIN are this iPhone's alone.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var error: String?
    @State private var settingPin = false
    @State private var leaving = false
    @State private var changingPassword = false
    @State private var deleting = false
    @State private var friends: FriendsModel?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let profile = model.activeProfile {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Color").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            ColorSwatches(selected: profile.color) { save(profile, color: $0) }
                        }
                        Toggle(
                            isOn: Binding(
                                get: { profile.hideKidsContent == true },
                                set: { save(profile, hideKidsContent: $0) })
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hide kids\u{2019} content").font(.system(size: 15, weight: .semibold))
                                Text("Movies, shows and YouTube channels for kids stay out of your browsing.")
                                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                        }
                        .tint(Theme.amber)
                        .padding(12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        Toggle(
                            isOn: Binding(
                                get: { profile.autoplay ?? true }, set: { save(profile, autoplay: $0) })
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Autoplay").font(.system(size: 15, weight: .semibold))
                                Text("Play what\u{2019}s up next 10 seconds after a title ends.")
                                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                        }
                        .tint(Theme.amber)
                        .padding(12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        VStack(spacing: 12) {
                            skipPicker("Skip forward", profile.skipForward) { save(profile, skipForward: $0) }
                            Divider()
                            skipPicker("Skip back", profile.skipBack) { save(profile, skipBack: $0) }
                        }
                        .padding(12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        NavigationLink {
                            HomeRowsEditor()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Home").font(.system(size: 15, weight: .semibold))
                                    Text("Which rows Home shows, and in what order.")
                                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .padding(12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        @Bindable var model = model
                        VStack(spacing: 12) {
                            Toggle(isOn: $model.profileMemory.remember) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Remember profile").font(.system(size: 15, weight: .semibold))
                                    Text("Open as the last profile used on this iPhone, without Who\u{2019}s watching.")
                                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                }
                            }
                            if model.profileMemory.remember {
                                Divider()
                                Toggle(isOn: $model.profileMemory.skipPin) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Skip PIN").font(.system(size: 15, weight: .semibold))
                                        Text("Don\u{2019}t ask for that profile\u{2019}s PIN when Rabbit Ears opens.")
                                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                    }
                                }
                            }
                        }
                        .tint(Theme.amber)
                        .padding(12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error) }
                        if let store = model.downloads {
                            heading("Downloads")
                            DownloadsSection(store: store, profile: profile.id)
                        }
                        heading("Account")
                        VStack(spacing: 0) {
                            row("Password", icon: "chevron.right") { changingPassword = true }
                            if model.setsOwnPin {
                                Divider()
                                row("PIN", icon: "chevron.right") { settingPin = true }
                            }
                            if profile.isAdmin, let admin = model.endpoint?.resolve("/admin/") {
                                Divider()
                                row("Admin", icon: "arrow.up.forward.square") { openURL(admin) }
                            }
                        }
                        .padding(.horizontal, 12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        if model.visiting {
                            row("Leave this household", role: .destructive) { leaving = true }
                                .padding(.horizontal, 12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        }
                        row("Delete account", role: .destructive) { deleting = true }
                            .padding(.horizontal, 12).background(Theme.raised, in: .rect(cornerRadius: 8))
                        if let friends, friends.offered { friendsGroup(friends) }
                    }
                    .padding(EdgeInsets(top: 8, leading: 16, bottom: 32, trailing: 16))
                }
            }
            .pulling {
                if let profile = model.activeProfile { await model.downloads?.sync(profile: profile.id) }
            }
            .background(Theme.ground)
            .navigationTitle("Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .foregroundStyle(Theme.primary)
        .sheet(isPresented: $settingPin) { if let profile = model.activeProfile { PinSheet(member: profile) } }
        .sheet(isPresented: $changingPassword) { ChangePasswordView() }
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .confirmationDialog("Leave this household?", isPresented: $leaving, titleVisibility: .visible) {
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

    @ViewBuilder
    private func friendsGroup(_ friends: FriendsModel) -> some View {
        let (count, received) = (friends.friends.count, friends.received.count)
        heading("Friends")
        NavigationLink {
            FriendsScreen(model: friends)
        } label: {
            HStack {
                Text("Friends").font(.system(size: 15, weight: .semibold))
                Spacer()
                if received > 0 {
                    Text("\(received)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.error, in: .capsule)
                        .accessibilityLabel("\(received) request\(received == 1 ? "" : "s")")
                }
                Text("\(count)").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
            }
            .frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .needsServer(.friends)
        .padding(.horizontal, 12).background(Theme.raised, in: .rect(cornerRadius: 8))
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 10)
    }

    private func row(
        _ title: String, icon: String? = nil, role: ButtonRole? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                Spacer()
                if let icon {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
            }
            .frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? Theme.error : Theme.primary)
    }

    private func skipPicker(
        _ title: String, _ amount: SkipSeconds, set: @escaping (SkipSeconds) -> Void
    ) -> some View {
        HStack {
            Text(title).font(.system(size: 15, weight: .semibold))
            Spacer()
            Picker(title, selection: Binding(get: { amount }, set: set)) {
                ForEach(SkipSeconds.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .tint(Theme.amber)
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

    private func save(
        _ profile: Account, color: String? = nil, hideKidsContent: Bool? = nil, autoplay: Bool? = nil,
        skipForward: SkipSeconds? = nil, skipBack: SkipSeconds? = nil
    ) {
        Task {
            do {
                try await model.savePreferences(
                    for: profile, color: color, hideKidsContent: hideKidsContent, autoplay: autoplay,
                    skipForward: skipForward, skipBack: skipBack)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The active profile's Home rows, each with its switch, dragged into
/// order; Continue watching is always first, so it is not among them.
struct HomeRowsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?

    var body: some View {
        List {
            Section {
                ForEach(model.activeProfile?.homeRowSettings ?? [], id: \.kind) { row in
                    Toggle(
                        row.kind.label,
                        isOn: Binding(
                            get: { row.enabled },
                            set: { on in
                                save { $0 = $0.map { $0.kind == row.kind ? .init(kind: $0.kind, enabled: on) : $0 } }
                            })
                    )
                    .tint(Theme.amber)
                }
                .onMove { from, to in save { $0.move(fromOffsets: from, toOffset: to) } }
            } footer: {
                Text(error ?? "Continue watching is always first.")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save(_ change: @escaping (inout [HomeRowSetting]) -> Void) {
        guard let profile = model.activeProfile else { return }
        Task {
            do {
                try await model.saveHomeRows(of: profile, change)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The server's profile colors to pick one from.
struct ColorSwatches: View {
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(ProfilePalette.colors.enumerated()), id: \.element) { index, hex in
                let chosen = selected?.uppercased() == hex
                Button {
                    pick(hex)
                } label: {
                    Circle().fill(Color(hex: ProfilePalette.rgb(hex) ?? 0)).frame(width: 32, height: 32)
                        .overlay(Circle().stroke(.white, lineWidth: chosen ? 3 : 0))
                        .frame(width: 36, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(index + 1)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}
