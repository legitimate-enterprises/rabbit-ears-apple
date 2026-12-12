import Foundation
import RabbitEarsAPI

extension AppModel {
    /// The signed-in adult's Remember profile and Skip PIN on this device,
    /// with the profile last picked here; signed out, the defaults and no
    /// writes.
    public var profileMemory: ProfileMemory {
        get {
            access(keyPath: \.profileMemory)
            let blank = ProfileMemory(remember: rememberProfileByDefault, skipPin: rememberProfileByDefault)
            return memoryKey.flatMap { store.profileMemories[$0] } ?? blank
        }
        set {
            guard let memoryKey else { return }
            withMutation(keyPath: \.profileMemory) { store.profileMemories[memoryKey] = newValue }
        }
    }

    /// Account ids are per server, so the key carries both.
    private var memoryKey: String? {
        guard let endpoint, let me else { return nil }
        return "\(endpoint.baseURL.absoluteString) \(me.account.id)"
    }

    /// The household members to choose from; invited adults appear once they join.
    public var profiles: [Account] { (me?.profiles ?? []).filter { !$0.pending && $0.revokedAt == nil } }
    /// Held at Who's watching by the server until a profile is unlocked.
    public var locked: Bool { me?.locked == true }
    /// The profile the server answers as on this device, which may differ
    /// from `activeProfile` while Who's watching is showing.
    public var serverActiveProfile: Account? {
        guard let me else { return nil }
        return me.account.id == me.activeProfileId ? me.account : me.profiles.first { $0.id == me.activeProfileId }
    }
    /// The replica shows its people to the profile reads are made for: the
    /// active one, or at Who's watching the one the server answers as.
    func showPeople() { sync?.replica.viewer = (activeProfile ?? serverActiveProfile)?.id }
    /// An adult of the household active on the server sets their own PIN
    /// here, unlocked first while `locked`; one only visiting does not.
    public var setsOwnPin: Bool { serverActiveProfile.map { $0.kind == .adult && $0.present != true } ?? false }
    /// The active adult only visits this household, so may leave it.
    public var visiting: Bool { serverActiveProfile?.present == true }
    public var householdName: String? { me?.household?.name ?? me?.account.name }
}

/// What Preferences' Household shows an adult, from the kept Me, so offline too.
public struct HouseholdPage: Equatable, Sendable {
    public let name: String
    /// The household's own adults, an invited one too while Me lists it; not one only visiting.
    public let adults: [Account]
    public let kids: [Account]
    /// An adult whose own household this is renames it, answers its offers and opens it on the web.
    public let manages: Bool
}

extension AppModel {
    /// Nil for a kid, or before there is a household.
    public var householdPage: HouseholdPage? {
        guard let me, let household = me.household, serverActiveProfile?.kind == .adult else { return nil }
        let members = me.profiles.filter { $0.revokedAt == nil }
        return HouseholdPage(
            name: household.name, adults: members.filter { $0.kind == .adult && $0.present != true },
            kids: members.filter { $0.kind == .kid }, manages: !visiting)
    }

    /// The web client's Household, at the server's public address when it named one this launch.
    public var householdOnTheWeb: URL? {
        guard let endpoint else { return nil }
        let base = (publicAddress(of: endpoint) ?? endpoint.baseURL).absoluteString
        return URL(string: (base.hasSuffix("/") ? String(base.dropLast()) : base) + "/#/preferences/household")
    }

    /// Online only: the server's answer replaces the name wherever it shows.
    public func renameHousehold(_ name: String) async throws {
        let client = try signedInClient()
        do {
            let household = try await client.renameHousehold(
                body: .json(.init(name: name.trimmingCharacters(in: .whitespacesAndNewlines)))
            ).ok.body.json
            me?.household = household
        } catch {
            throw AppError.from(error, unauthorized: .signedOut)
        }
        try? await sync?.engine.catchUp()
    }
}
