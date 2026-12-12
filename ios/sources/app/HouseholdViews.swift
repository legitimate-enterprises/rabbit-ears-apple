import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Preferences' Household page: its name, which an adult of it renames, its
/// adults and kids, offers of profiles between households and sharing one, and the rest of
/// it on the web. An adult only visiting sees the name and who is in it.
struct HouseholdPreferences: View {
    @Environment(AppModel.self) private var model
    let friends: FriendsModel?
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false
    @State private var showingOffersSent = false
    @State private var sharing = false

    var body: some View {
        List {
            if let page = model.householdPage {
                Section("Name") {
                    if page.manages {
                        HStack {
                            TextField("Household name", text: $name).submitLabel(.done).onSubmit { rename(page) }
                                .accessibilityLabel("Household name")
                            if name != page.name {
                                Button("Rename") { rename(page) }.disabled(busy).needsServer(.renameHousehold)
                            }
                        }
                        .frame(minHeight: 44)
                        if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.error) }
                    } else {
                        Text(page.name).font(.system(size: 15, weight: .semibold)).frame(minHeight: 44)
                    }
                }
                .preferencesRows()
                members("Adults", page.adults)
                members("Kids", page.kids)
                if page.manages, let friends { offers(friends) }
                if page.manages, let web = model.householdOnTheWeb {
                    Section {
                        Text("Manage your household \(Self.link(web)) \(Image(systemName: "arrow.up.right.square"))")
                            .font(.system(size: 15)).frame(minHeight: 44)
                    }
                    .preferencesRows()
                }
            }
        }
        .preferencesPage("Household")
        .toolbar {
            if model.householdPage?.manages == true, let friends, !friends.shareable.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        sharing = true
                    } label: {
                        Image(systemName: "person.crop.circle.badge.plus")
                    }.accessibilityLabel("Share a Profile")
                }
            }
        }
        .sheet(isPresented: $sharing) { if let friends { ShareProfileView(model: friends) } }
        .task(id: model.householdPage?.name) { name = model.householdPage?.name ?? "" }
    }

    static func link(_ url: URL) -> AttributedString {
        var link = AttributedString("on the web")
        link.link = url
        return link
    }

    @ViewBuilder
    private func members(_ title: String, _ members: [Account]) -> some View {
        if !members.isEmpty {
            Section(title) {
                ForEach(members, id: \.id) { member in
                    HStack(spacing: 12) {
                        Avatar(account: member, size: 36)
                        Text(member.name).font(.system(size: 15, weight: .semibold))
                        Spacer()
                        if member.pending { Text("Invited").font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .preferencesRows()
        }
    }

    @ViewBuilder
    private func offers(_ model: FriendsModel) -> some View {
        if !model.householdOffers.isEmpty || !model.offersSent.isEmpty {
            Section("Pending offers") {
                ForEach(model.householdOffers) { offer in
                    HStack(spacing: 12) {
                        FriendAvatar(name: offer.profile.name, rgb: offer.profile.rgb)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(offer.profile.name).font(.system(size: 15, weight: .semibold))
                            Text(offer.text).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Button("Decline") { Task { await model.decline(offer) } }
                            .buttonStyle(.bordered)
                        Button("Accept") { Task { await model.accept(offer) } }
                            .buttonStyle(.borderedProminent).tint(Theme.amber)
                    }
                }
                if !model.offersSent.isEmpty {
                    DisclosureGroup("Offers Sent (\(model.offersSent.count))", isExpanded: $showingOffersSent) {
                        ForEach(model.offersSent) { sent in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sent.email).font(.system(size: 15, weight: .semibold))
                                Text(sent.dates).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            .swipeActions {
                                Button("Withdraw") { Task { await model.withdraw(sent) } }
                            }
                        }
                    }
                }
                if let notice = model.notice {
                    Text(notice).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                if let error = model.error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.error)
                }
            }
            .preferencesRows()
        }
    }

    private func rename(_ page: HouseholdPage) {
        guard page.manages, !busy, name != page.name, !model.needsServer(.renameHousehold) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.renameHousehold(name)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
