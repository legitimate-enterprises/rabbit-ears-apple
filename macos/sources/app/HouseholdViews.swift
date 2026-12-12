import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Preferences' Household pane: its name, which an adult of it renames, its
/// adults and kids, offers of profiles between households and sharing one, and the rest of
/// it on the web. An adult only visiting sees the name and who is in it.
struct HouseholdPane: View {
    @Environment(AppModel.self) private var model
    let friends: FriendsModel?
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false
    @State private var showingOffersSent = false
    @State private var sharing = false

    var body: some View {
        if let page = model.householdPage {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(title: "Name", detail: page.manages ? nil : page.name) {
                    if page.manages {
                        HStack {
                            TextField("Household name", text: $name).textFieldStyle(.roundedBorder).frame(width: 240)
                                .onSubmit { rename(page) }
                            Button("Rename") { rename(page) }.buttonStyle(SecondaryButtonStyle())
                                .disabled(busy || name == page.name).needsServer(.renameHousehold)
                        }
                    }
                }
                if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.red) }
                members("Adults", page.adults)
                members("Kids", page.kids)
                if page.manages, let friends { offers(friends) }
                if page.manages, let friends, !friends.shareable.isEmpty {
                    Button("Share a Profile…") { sharing = true }.buttonStyle(SecondaryButtonStyle())
                        .sheet(isPresented: $sharing) { ShareProfileView(model: friends) }
                }
                if page.manages, let web = model.householdOnTheWeb {
                    Text("Manage your household \(Self.link(web)) \(Image(systemName: "arrow.up.right.square"))")
                        .font(.system(size: 13))
                }
            }
            .task(id: page.name) { name = page.name }
        }
    }

    static func link(_ url: URL) -> AttributedString {
        var link = AttributedString("on the web")
        link.link = url
        return link
    }

    @ViewBuilder
    private func members(_ title: String, _ members: [Account]) -> some View {
        if !members.isEmpty {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            ForEach(members, id: \.id) { member in
                HStack(spacing: 12) {
                    Avatar(account: member, size: 36)
                    Text(member.name).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if member.pending { Text("Invited").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func offers(_ model: FriendsModel) -> some View {
        if !model.householdOffers.isEmpty || !model.offersSent.isEmpty {
            Text("Pending offers").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            ForEach(model.householdOffers) { offer in
                HStack(spacing: 12) {
                    FriendAvatar(name: offer.profile.name, rgb: offer.profile.rgb)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(offer.profile.name).font(.system(size: 13, weight: .semibold))
                        Text(offer.text).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button("Decline") { Task { await model.decline(offer) } }
                        .buttonStyle(SecondaryButtonStyle(height: 28))
                    Button("Accept") { Task { await model.accept(offer) } }
                        .buttonStyle(PrimaryButtonStyle(height: 28))
                }
                .padding(.vertical, 6)
            }
            if !model.offersSent.isEmpty {
                DisclosureGroup("Offers Sent (\(model.offersSent.count))", isExpanded: $showingOffersSent) {
                    ForEach(model.offersSent) { sent in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sent.email).font(.system(size: 13, weight: .semibold))
                                Text(sent.dates).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            More(name: sent.email) { Button("Withdraw") { withdraw(sent, model) } }
                        }
                        .padding(.vertical, 6)
                        .contextMenu { Button("Withdraw") { withdraw(sent, model) } }
                    }
                }
            }
            if let notice = model.notice { Text(notice).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            if let error = model.error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red) }
        }
    }

    private func withdraw(_ sent: SentProfileOffer, _ model: FriendsModel) { Task { await model.withdraw(sent) } }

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
