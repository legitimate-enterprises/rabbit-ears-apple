import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct ProfileMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(MainWindowState.self) private var app

    var body: some View {
        Menu {
            Button("Switch profile") { Task { await model.switchProfile() } }
            if model.offersPreferences { Button("Preferences…") { app.showingPreferences = true } }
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
        .sheet(isPresented: Bindable(app).showingPreferences) { PreferencesSheet() }
        .accessibilityLabel("Profile: \(model.activeProfile?.name ?? "")")
    }
}

/// The active adult's preferences, saved as each is changed, with what
/// they manage of their own account, and their friends.
struct PreferencesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var error: String?
    @State private var settingPin = false
    @State private var leaving = false
    @State private var changingPassword = false
    @State private var deleting = false
    @State private var friends: FriendsModel?
    @State private var showingFriends = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Preferences").font(.system(size: 20, weight: .bold))
                    if let profile = model.activeProfile {
                        preferences(profile)
                        if let store = model.downloads {
                            Divider()
                            heading("Downloads")
                            DownloadsSection(store: store, profile: profile.id)
                        }
                        Divider()
                        heading("Account")
                        HStack {
                            Button("Password…") { changingPassword = true }
                            if model.setsOwnPin { Button("PIN…") { settingPin = true } }
                            if profile.isAdmin, let endpoint = model.endpoint {
                                Button("Admin") { openURL(endpoint.resolve("/admin/")) }
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        HStack {
                            if model.visiting {
                                Button("Leave this household…", role: .destructive) { leaving = true }
                            }
                            Button("Delete account…", role: .destructive) { deleting = true }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        if let friends, friends.offered { friendsGroup(friends) }
                    }
                }
                .padding(24)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(EdgeInsets(top: 12, leading: 24, bottom: 20, trailing: 24))
        }
        // The main window is at least 600 points tall, so the sheet fits inside it and scrolls the rest.
        .frame(width: 460, height: 560)
        .background(Theme.card)
        .sheet(isPresented: $settingPin) { if let profile = model.activeProfile { PinSheet(member: profile) } }
        .sheet(isPresented: $changingPassword) { ChangePasswordView() }
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .sheet(isPresented: $showingFriends) { if let friends { FriendsView(model: friends) } }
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

    @ViewBuilder
    private func friendsGroup(_ friends: FriendsModel) -> some View {
        let (count, received) = (friends.friends.count, friends.received.count)
        Divider()
        heading("Friends")
        HStack(spacing: 10) {
            Button("Friends…") { showingFriends = true }.buttonStyle(SecondaryButtonStyle()).needsServer(.friends)
            Text("\(count) friend\(count == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            if received > 0 {
                Text("\(received) request\(received == 1 ? "" : "s")").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Theme.red, in: .capsule)
            }
        }
    }

    @ViewBuilder
    private func preferences(_ profile: Account) -> some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 6) {
            Text("Color").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            ColorSwatches(
                selection: Binding(get: { profile.color }, set: { save(profile, color: $0) }))
        }
        Toggle(
            isOn: Binding(get: { profile.hideKidsContent == true }, set: { save(profile, hideKidsContent: $0) })
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hide kids' content").font(.system(size: 13, weight: .semibold))
                Text("Leave movies, shows and channels for kids out of your browsing.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
        .toggleStyle(.switch)
        Toggle(isOn: Binding(get: { profile.autoplay ?? true }, set: { save(profile, autoplay: $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Autoplay").font(.system(size: 13, weight: .semibold))
                Text("Play what's up next 10 seconds after a title ends.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
        .toggleStyle(.switch)
        skipPicker("Skip forward", profile.skipForward) { save(profile, skipForward: $0) }
        skipPicker("Skip back", profile.skipBack) { save(profile, skipBack: $0) }
        homeRows(profile)
        Toggle(isOn: $model.profileMemory.remember) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remember profile").font(.system(size: 13, weight: .semibold))
                Text("Open as the last profile used on this Mac, without Who's watching.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
        .toggleStyle(.switch)
        if model.profileMemory.remember {
            Toggle(isOn: $model.profileMemory.skipPin) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skip PIN").font(.system(size: 13, weight: .semibold))
                    Text("Don't ask for that profile's PIN when Rabbit Ears opens.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            .toggleStyle(.switch)
            .padding(.leading, 20)
        }
        if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.red) }
    }

    /// Home's rows after Continue watching, each with its switch, dragged into order.
    @ViewBuilder
    private func homeRows(_ profile: Account) -> some View {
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
        .frame(height: 150)
        Text("Drag a row to move it. Continue watching is always first.")
            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
    }

    private func skipPicker(
        _ title: String, _ amount: SkipSeconds, set: @escaping (SkipSeconds) -> Void
    ) -> some View {
        Picker(selection: Binding(get: { amount }, set: set)) {
            ForEach(SkipSeconds.allCases, id: \.self) { Text($0.label).tag($0) }
        } label: {
            Text(title).font(.system(size: 13, weight: .semibold))
        }
        .fixedSize()
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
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

    private func saveHomeRows(_ profile: Account, _ change: @escaping (inout [HomeRowSetting]) -> Void) {
        Task {
            do {
                try await model.saveHomeRows(of: profile, change)
                error = nil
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

struct ColorSwatches: View {
    @Binding var selection: String?

    var body: some View {
        HStack(spacing: 8) {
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
        .padding(.vertical, 3)
    }
}
