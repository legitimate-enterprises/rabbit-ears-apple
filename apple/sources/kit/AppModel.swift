import Foundation
import Observation
import OpenAPIRuntime
import RabbitEarsAPI

public typealias Account = Components.Schemas.Account
public typealias Item = Components.Schemas.Item
public typealias DeviceLink = Components.Schemas.DeviceLinkCreated
public typealias DeviceLinkStatus = Components.Schemas.DeviceLinkStatus

/// The signed-in state of this device: which server, which household, which
/// profile is watching.
@MainActor
@Observable
public final class AppModel {
    /// `unreachable` keeps the stored session: only the server saying the token is dead signs this device out.
    /// `choosingHousehold` follows a sign-in of an adult in several households, before Who's watching.
    public enum Phase: Equatable, Sendable {
        case starting, unreachable, signedOut, choosingHousehold, choosingProfile, browsing
    }

    public internal(set) var phase = Phase.starting {
        didSet {
            guard phase != oldValue else { return }
            switch phase {
            case .starting: break
            case .browsing: launching.browse()
            case .unreachable, .signedOut, .choosingHousehold, .choosingProfile: launching.handOff()
            }
        }
    }
    /// The splash over a launch, and over each start of browsing after it.
    public let launching = LaunchProgress()
    /// What the splash says while a launch replaces a replica this build cannot read.
    public internal(set) var libraryUpdate: LibraryUpdate?
    /// The signed-in adult's households, their own first, while `choosingHousehold`.
    public private(set) var households: [Components.Schemas.HouseholdChoice] = []
    /// Kept as it changes, for the next launch to open with before the server answers.
    public internal(set) var me: Components.Schemas.Me? {
        didSet {
            // A report held for want of a profile to act as can go now.
            if let sync { Task { await sync.reporter.send() } }
            keepKey(me?.serverKey)
            showPeople()
            guard let me, let endpoint, let sync, store.token != nil,
                let kept = try? DownloadStore.encoder.encode(me)
            else { return }
            sync.replica.keep(kept, as: Self.keptMe(endpoint))
        }
    }
    public private(set) var activeProfile: Account? { didSet { showPeople() } }
    public private(set) var endpoint: ServerEndpoint?
    public internal(set) var client: Client?
    /// The sections of primary navigation the server has libraries for; all until a server has answered.
    public internal(set) var librarySections = Set(LibrarySection.allCases)
    /// The lock last sent, which an unlock waits on.
    @ObservationIgnored private var locking: Task<Void, Never>?
    public internal(set) var artwork: ArtworkStore?
    /// The remembered profile whose PIN a launch asks for at Who's watching, until a profile is picked.
    public private(set) var pinPrompt: Account?
    /// A link from outside the app, held until a profile is browsing; see `open(_:)`.
    public internal(set) var pendingLink: DeepLink?
    /// What has changed, for what is on screen to load again.
    public let live: LiveFeed
    public let togetherBanner = WatchTogetherBanner()
    public let lists = ListControls()
    public internal(set) var sync: SyncSession? { didSet { showPeople() } }
    /// The last session's end, a sign-out's flush and wipe among them, which the next one waits on.
    @ObservationIgnored var ending: Task<Void, Never>?
    /// Reads the sections again each time the replica's libraries change.
    @ObservationIgnored var sections: Task<Void, Never>?
    let replicaDirectory: URL
    /// What this device keeps for offline play; nil where nothing is downloaded, as on Apple TV.
    public let downloads: DownloadStore?
    /// Each server's name by address, as it said this launch.
    var serverNames: [URL: String] = [:]
    /// Each server's version by address, as it said this launch.
    var serverVersions: [URL: String] = [:]
    /// Each server's publicUrl by address, as it said this launch.
    var publicURLs: [URL: URL] = [:]
    /// Where each address checked this launch answered, by the https address tried first.
    var checked: [ServerEndpoint: ServerEndpoint] = [:]
    /// How long a check waits on an address before it counts as not answering.
    var checkTimeout = Duration.seconds(5)
    /// Moves when the route of the server signed in at changes, for what shows whether it is encrypted.
    var routeRevision = 0

    let store: any CredentialStore
    let deviceName: String
    let platform: Components.Schemas.Platform
    let transport: (any ClientTransport)?
    let network: LocalNetwork
    let rememberProfileByDefault: Bool

    /// `rememberProfileByDefault` is Remember profile and Skip PIN for an adult who has set neither on this device.
    /// `replicaDirectory` holds the signed-in server's replica, as `Replica.defaultDirectory`.
    /// A test's `transport` reaches no real network, so its `network` finds
    /// nothing and completes no handshake unless the test gives one.
    public init(
        store: any CredentialStore, deviceName: String, platform: Components.Schemas.Platform = .macos,
        rememberProfileByDefault: Bool = true, transport: (any ClientTransport)? = nil,
        network: LocalNetwork? = nil, downloads: DownloadStore? = nil, replicaDirectory: URL
    ) {
        Self.trustStoredKey(store)
        self.network = network ?? (transport == nil ? .system : .none)
        self.downloads = downloads
        self.replicaDirectory = replicaDirectory
        live = LiveFeed()
        self.store = store
        self.deviceName = deviceName
        self.platform = platform
        self.rememberProfileByDefault = rememberProfileByDefault
        self.transport = transport
        Calendar.stationZone = store.serverTimeZone
    }

    /// Resumes the stored session, or asks to sign in when there is none, it
    /// was revoked, or its server is plain http outside the local network.
    /// The stored address is used as it is, never checked or changed.
    /// With the last Me kept, it opens on that at once and takes the
    /// server's when it comes.
    public func restore() async {
        guard let server = store.server, let token = store.token,
            let endpoint = try? secure(prepare(Self.stored(server, store.serverKey)))
        else {
            launching.start([])
            phase = .signedOut
            return
        }
        launching.start([.opening, .loading, .home])
        launching.begin(.opening)
        phase = .starting
        await launch(endpoint, await connect(endpoint, token: token, fresh: false))
    }

    /// A launch once the replica holds what this build reads.
    func launch(_ endpoint: ServerEndpoint, _ client: Client) async {
        guard await updateLibrary(endpoint, client) else { return }
        if let kept = sync?.replica.kept(Self.keptMe(endpoint)),
            let kept = try? DownloadStore.decoder.decode(Components.Schemas.Me.self, from: kept)
        {
            await enter(endpoint, client, kept, launching: true)
            return await refresh(endpoint, client)
        }
        launching.begin(.account)
        do {
            let me = try await client.getMe().ok.body.json
            await enter(endpoint, client, me, launching: true)
        } catch {
            // Only the server's own code says it no longer knows the device; a proxy's 401 does not.
            guard APIError.from(error)?.code == .unauthorized else {
                phase = .unreachable
                return
            }
            forget()
            phase = .signedOut
        }
    }

    /// The server's Me after a launch opened on the kept one. The profile
    /// shown still active takes it in place; a server answering otherwise
    /// takes the launch as it would have gone. A server that does not answer
    /// leaves the kept one, and a pick or switch made meanwhile stands.
    private func refresh(_ endpoint: ServerEndpoint, _ client: Client) async {
        let shown = (phase, activeProfile?.id)
        let fresh: Components.Schemas.Me
        do {
            fresh = try await client.getMe().ok.body.json
        } catch {
            guard APIError.from(error)?.code == .unauthorized, self.endpoint == endpoint else { return }
            forget()
            me = nil
            activeProfile = nil
            self.client = nil
            phase = .signedOut
            return
        }
        guard self.endpoint == endpoint, store.token != nil, phase == shown.0, activeProfile?.id == shown.1 else {
            return
        }
        let active = fresh.profiles.first { $0.id == shown.1 && !$0.pending && $0.revokedAt == nil }
        guard phase != .browsing || (fresh.locked != true && fresh.activeProfileId == shown.1 && active != nil) else {
            launching.start([])
            phase = .starting
            return await enter(endpoint, client, fresh, launching: true)
        }
        me = fresh
        if let active { activeProfile = active }
    }

    /// Switches this device to a profile; the server checks the PIN.
    public func choose(_ profile: Account, pin: String? = nil) async throws {
        try await unlock(profile, pin: pin)
        if activeProfile?.id != profile.id { artwork?.profileChanged() }
        activeProfile = profile
        pinPrompt = nil
        profileMemory.lastProfileId = profile.id
        phase = .browsing
    }

    /// Makes a profile the server's active one and unlocks this device, staying on Who's watching.
    public func unlock(_ profile: Account, pin: String? = nil) async throws {
        let client = try signedInClient()
        // Who's watching shows before its lock is answered; a lock the server took after this unlock would undo it.
        await locking?.value
        do {
            // The server refuses a PIN profile's queued actions once another is active, so they go first;
            // left unsent, the server is not told and the switch is this device's alone.
            if let sync, !sync.replica.isEmpty, await sync.queue.flush() == .offline { throw AppError.unreachable }
            _ = try await client.unlockProfile(path: .init(profileId: profile.id), body: .json(.init(pin: pin)))
                .noContent
        } catch {
            if APIError.from(error)?.code == .forbidden { throw AppError.wrongPin }
            // Offline a profile without a PIN is switched to here alone; `reload` tells the server once it answers.
            try await switchOffline(to: profile, after: error)
        }
        me?.activeProfileId = profile.id
        me?.locked = false
    }

    /// Holds this device at Who's watching; a server that does not answer leaves it as it was.
    public func lock() async {
        guard let client else { return }
        let sync = sync
        let sent = Task {
            // The server refuses a PIN profile's queued actions once the device is locked, so they go first.
            if let sync, !sync.replica.isEmpty { _ = await sync.queue.flush() }
            guard (try? await client.lockDevice().noContent) != nil else { return }
            me?.locked = true
        }
        locking = sent
        await sent.value
    }

    /// Re-reads the household after a change made elsewhere in the app.
    public func reload() async {
        if let fresh = try? await client?.getMe().ok.body.json { me = fresh }
        if let known = me { await unlockSwitchedOffline(known) }
        if let kept = me { me = await replicaSettings(kept) }
        if let id = activeProfile?.id, let fresh = profiles.first(where: { $0.id == id }) { activeProfile = fresh }
    }

    /// The active profile's stars, kept by `followLive` and `setFavorite`.
    public let favorites = Favorites()

    /// Puts this device in one of `households`, then shows its Who's
    /// watching. The device starts in the first, the adult's own; a failed
    /// move keeps the choice showing.
    public func chooseHousehold(_ choice: Components.Schemas.HouseholdChoice) async throws {
        if choice.id != households.first?.id {
            let client = try signedInClient()
            // What is unsent belongs to the household the device is leaving.
            if let sync, !sync.replica.isEmpty, await sync.queue.flush() != .done {
                throw AppError.server("Changes made here haven't reached the server yet. Try again once it's back.")
            }
            do {
                _ = try await client.moveDevice(body: .json(.init(householdId: choice.id))).noContent
                me = try await client.getMe().ok.body.json
            } catch {
                throw AppError.from(error, unauthorized: .signedOut)
            }
            if let engine = sync?.engine { Task { try? await engine.reset() } }
        }
        households = []
        if me?.locked != true { await lock() }
        if await chooseLinkedProfile() { return }
        phase = .choosingProfile
    }

    public func switchProfile() async {
        guard me != nil else { return }
        await lock()
        activeProfile = nil
        pinPrompt = nil
        phase = .choosingProfile
    }

    /// Signs out here at once; telling the server waits on a server that may not answer.
    /// Without `flush`, what is unsent is dropped rather than given its last flush.
    public func signOut(flush: Bool = true) async {
        let signedIn = client
        forget(flush: flush)
        me = nil
        activeProfile = nil
        client = nil
        households = []
        phase = .signedOut
        // The queue's last flush needs the token the server is about to forget.
        await ending?.value
        _ = try? await signedIn?.signOut().noContent
    }

    /// Signed out, the device keeps nothing of the account: no token, no
    /// downloads, no replica once its queue has had its last flush, no
    /// cached response.
    private func forget(flush: Bool = true) {
        store.token = nil
        downloads?.wipe()
        end(wipe: true, flush: flush)
        URLCache.shared.removeAllCachedResponses()
    }

    func signedIn(
        _ endpoint: ServerEndpoint, notFound: AppError? = nil,
        _ call: (Client) async throws -> Components.Schemas.SignInResult
    ) async throws {
        let result: Components.Schemas.SignInResult
        do {
            result = try await call(endpoint.client(token: nil, transport: transport))
        } catch {
            if let notFound, APIError.from(error)?.status == 404 { throw notFound }
            throw AppError.from(error)
        }
        try await adopt(endpoint, result, households: result.households ?? [])
    }

    /// A token the store does not keep is signed out at once: the next
    /// launch would find no token and land on sign-in unexplained. More
    /// than one of `households` asks which this device is in.
    func adopt(
        _ endpoint: ServerEndpoint, _ result: Components.Schemas.SignInResult,
        households: [Components.Schemas.HouseholdChoice] = []
    ) async throws {
        try await verifyKey(endpoint, result)
        if store.server != endpoint.baseURL {
            store.serverName = serverNames[endpoint.baseURL]
            keepTimeZone(nil)
        }
        store.server = endpoint.baseURL
        store.token = result.token
        guard store.token == result.token else {
            _ = try? await endpoint.client(token: result.token, transport: transport).signOut().noContent
            throw AppError.server("This device couldn't keep the sign-in. Try again.")
        }
        keepKey(of: endpoint, result.me.serverKey)
        await enter(
            endpoint, await connect(endpoint, token: result.token, fresh: true), result.me, households: households)
    }

    /// A launch, unlike a sign-in, may continue as the remembered profile.
    private func enter(
        _ endpoint: ServerEndpoint, _ client: Client, _ me: Components.Schemas.Me, launching: Bool = false,
        households: [Components.Schemas.HouseholdChoice] = []
    ) async {
        self.endpoint = endpoint
        self.client = client
        await loadLibrarySections()
        // Off the way in, as a launch offline must not wait on the server.
        Task { await learnName(endpoint) }
        artwork = ArtworkStore(client: client, kept: .shared) { [weak self] in await self?.artAddress($0) }
        self.me = me
        activeProfile = nil
        pinPrompt = nil
        // Moving takes an unlocked device, so the household is chosen before Who's watching locks it.
        if households.count > 1 {
            self.households = households
            phase = .choosingHousehold
            return
        }
        if await chooseLinkedProfile() { return }
        if launching, await resumeRememberedProfile() { return }
        phase = .choosingProfile
        if self.me?.locked != true { await lock() }
    }

    /// Browses as the profile last picked here when this adult remembers it.
    /// A PIN is skipped only while the server still has that profile
    /// unlocked on this device; otherwise the PIN is asked for at Who's
    /// watching. False leaves Who's watching to show.
    private func resumeRememberedProfile() async -> Bool {
        let memory = profileMemory
        guard memory.remember, let profile = profiles.first(where: { $0.id == memory.lastProfileId }) else {
            return false
        }
        if profile.hasPin && !memory.skipPin {
            pinPrompt = profile
            return false
        }
        if me?.locked != true && me?.activeProfileId == profile.id {
            activeProfile = profile
            phase = .browsing
            return true
        }
        if profile.hasPin {
            pinPrompt = profile
            return false
        }
        launching.begin(.profile)
        return (try? await choose(profile)) != nil
    }

    /// The server answered device_locked, so a profile must be picked again.
    func lockedOut() {
        guard me != nil else { return }
        me?.locked = true
        activeProfile = nil
        pinPrompt = nil
        phase = .choosingProfile
    }
}
