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
    /// An adult of the household active on the server sets their own PIN
    /// here, unlocked first while `locked`; one only visiting does not.
    public var setsOwnPin: Bool { serverActiveProfile.map { $0.kind == .adult && $0.present != true } ?? false }
    /// The active adult only visits this household, so may leave it.
    public var visiting: Bool { serverActiveProfile?.present == true }
    public var householdName: String? { me?.household?.name ?? me?.account.name }
}
