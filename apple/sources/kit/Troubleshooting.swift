import Foundation
import GRDB
import Network
import RabbitEarsAPI
import os

/// What Preferences → Troubleshooting removes from this device, each
/// confirmed first. Unsent changes are dropped, never waited on.
public enum LocalClear: CaseIterable, Sendable {
    /// The replica, its queue and the caches; sign-in, profile, preferences and downloads stay.
    case cachedData
    /// As `cachedData`, and every download.
    case allLocalData
    /// Everything, preferences included, then signed out.
    case reset

    /// Where nothing downloads, clearing everything would only clear the cache.
    public static func shown(downloads: Bool) -> [LocalClear] {
        downloads ? allCases : [.cachedData, .reset]
    }

    public static let needsConnection = "Needs a connection to your server"

    public var title: String {
        switch self {
        case .cachedData: "Clear cached data"
        case .allLocalData: "Clear all local data"
        case .reset: "Reset"
        }
    }

    /// Shown in the warning color above the detail.
    public var callout: String? { self == .reset ? "Nuke everything; the factory reset button." : nil }

    public var button: String {
        switch self {
        case .cachedData: "Clear"
        case .allLocalData: "Clear all"
        case .reset: "Reset"
        }
    }

    public func question(device: String) -> String {
        switch self {
        case .cachedData: "Clear cached data?"
        case .allLocalData: "Clear all local data?"
        case .reset: "Reset this \(device)?"
        }
    }

    /// `pending` changes not yet on the server are named as lost.
    public func body(device: String, pending: Int) -> String {
        let body =
            switch self {
            case .cachedData:
                "This removes the library and artwork kept on this \(device) and loads them again from your server, "
                    + "which can take a few minutes. You stay signed in, and your downloads and preferences stay."
            case .allLocalData:
                "This also removes every download on this \(device). You stay signed in, and your preferences stay."
            case .reset:
                "This removes everything Rabbit Ears keeps on this \(device), downloads and preferences included, "
                    + "and signs out."
            }
        guard pending > 0 else { return body }
        let changes = pending == 1 ? "1 change made here hasn\u{2019}t" : "\(pending) changes made here haven\u{2019}t"
        return body + " \(changes) reached your server and will be lost."
    }

    /// What the row would remove; offline, only Reset can go ahead, as the others load everything again.
    public func detail(_ sizes: LocalSizes, online: Bool) -> String {
        if self != .reset, !online { return Self.needsConnection }
        var parts = ["Library \(Format.bytes(sizes.library))", "Artwork \(Format.bytes(sizes.artwork))"]
        if self != .cachedData, let downloads = sizes.downloads { parts.append("Downloads \(Format.bytes(downloads))") }
        if self == .reset { parts.append("Preferences") }
        return parts.joined(separator: " · ")
    }
}

/// What this device keeps, in bytes; `downloads` nil where nothing downloads.
public struct LocalSizes: Equatable, Sendable {
    public var library: Int64
    public var artwork: Int64
    public var downloads: Int64?

    public init(library: Int64 = 0, artwork: Int64 = 0, downloads: Int64? = nil) {
        (self.library, self.artwork, self.downloads) = (library, artwork, downloads)
    }
}

/// Preferences → Troubleshooting's details. Only the active profile, its
/// household and this device are named; no other person.
public struct TroubleshootingDetails: Equatable, Sendable {
    public struct Row: Hashable, Sendable {
        public let label: String
        public let value: String
    }

    public var rows: [Row] = []
    /// The last errors this device reported, newest first.
    public var errors: [String] = []
    /// The capability snapshot as the server takes it, as JSON.
    public var capabilities = ""
    /// The server answered as the page loaded.
    public var online = false
    /// Changes queued here that the server has yet to take.
    public var pending = 0
    public var sizes = LocalSizes()

    /// The page as plain text, as Copy details copies it.
    public var text: String {
        (["Rabbit Ears troubleshooting"] + rows.map { "\($0.label): \($0.value)" }
            + (errors.isEmpty ? [] : ["", "Recent errors"] + errors)).joined(separator: "\n")
    }

    /// What Send to server log sends: the rows, the capabilities whole, then
    /// the errors, cut to the 4000 characters the server keeps.
    public var report: String {
        let lines =
            ["Rabbit Ears troubleshooting"] + rows.map { "\($0.label): \($0.value)" }
            + ["", "Capabilities", capabilities] + (errors.isEmpty ? [] : ["", "Recent errors"] + errors)
        return String(lines.joined(separator: "\n").prefix(4000))
    }
}

extension AppModel {
    /// The page's details as they stand, `facts` being this device's playback facts now.
    public func troubleshooting(facts: DeviceFacts) async -> TroubleshootingDetails {
        var details = TroubleshootingDetails()
        details.online = await serverAnswers()
        details.pending = await pendingChanges()
        let replicaDirectory = replicaDirectory
        let downloadsDirectory = downloads?.directory
        details.sizes = await Task.detached {
            LocalSizes(
                library: AppModel.bytes(in: replicaDirectory), artwork: Int64(URLCache.shared.currentDiskUsage),
                downloads: downloadsDirectory.map(AppModel.bytes(in:)))
        }.value
        let replica = sync?.replica
        let version: Int64? =
            replica?.isEmpty == false
            ? (try? await replica?.read { try Int64.fetchOne($0, sql: "SELECT version FROM sync_state") }) ?? nil
            : nil
        let connection = await Self.connection()
        let engine = sync?.engine
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        var rows: [(String, String?)] = [
            ("App", "\(ErrorReports.appVersion) (build \(build))"),
            ("Server", serverName),
            ("Server address", endpoint?.baseURL.absoluteString),
            ("Server version", serverVersion ?? "Unknown"),
            ("Built for API", ActionQueue.apiVersion),
            ("Sync schema", Self.schemas(engine?.ranges)),
            ("Last sync", Self.lastSync(engine, online: details.online)),
            (
                "Library replica",
                "Version \(version.map(String.init) ?? "none") · \(Format.bytes(details.sizes.library))"
            ),
            ("Device", me.map { "\($0.device.name) · \($0.device.id)" }),
            ("Household", me?.household?.name),
            ("Profile", activeProfile?.name),
            ("Offline changes", "\(details.pending)"),
            ("Downloads", downloads.map { "\($0.titles.count) · \(Format.bytes(details.sizes.downloads ?? 0))" }),
            (
                "Caches",
                "Library \(Format.bytes(details.sizes.library)) · Artwork \(Format.bytes(details.sizes.artwork))"
            ),
            ("Free space", Format.bytes(DownloadStore.freeBytes(at: replicaDirectory))),
            (
                "Network",
                ([endpoint?.atHome == true ? "Home network" : "Away"] + [connection].compactMap(\.self))
                    .joined(separator: " · ")
            ),
        ]
        if let endpoint {
            let snapshot = CapabilitySnapshotBuilder.snapshot(facts, server: endpoint, maxBitrate: nil)
            rows += Self.summary(snapshot)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            details.capabilities = (try? encoder.encode(snapshot)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        details.rows = rows.compactMap { label, value in value.map { .init(label: label, value: $0) } }
        details.errors = ErrorReports.recent.withLock { $0 }.map {
            "\($0.at.formatted(date: .numeric, time: .standard)) \($0.context): \($0.message)"
        }
        return details
    }

    /// Changes queued here that the server has yet to take; error reports are not changes.
    public func pendingChanges() async -> Int {
        guard let replica = sync?.replica, !replica.isEmpty else { return 0 }
        return (try? await replica.read { try Int.fetchOne($0, sql: ActionQueue.changesQueued) ?? 0 }) ?? 0
    }

    /// Sends the details to the server's Logs at once, as one entry; throws the server's refusal in its words.
    public func sendTroubleshooting(_ details: TroubleshootingDetails) async throws {
        let client = try signedInClient()
        var entry = ErrorReports.entry(
            at: Date(), message: "Troubleshooting details", context: "troubleshooting", detail: details.report)
        entry.level = .troubleshooting
        do {
            _ = try await client.reportClientErrors(
                body: .json(
                    .init(appVersion: ErrorReports.appVersion, osVersion: ErrorReports.osVersion, entries: [entry]))
            ).noContent
        } catch {
            if let api = APIError.from(error), api.code != .unauthorized { throw AppError.server(api.message) }
            throw AppError.from(error, unauthorized: .signedOut)
        }
    }

    /// Clears as `clear` says. `cachedData` and `allLocalData` keep the
    /// sign-in and profile: the splash covers the new snapshot's download,
    /// then browsing opens on Home again. `reset` signs out.
    public func clear(_ clear: LocalClear) async {
        switch clear {
        case .cachedData: await clearLocal(downloads: false)
        case .allLocalData: await clearLocal(downloads: true)
        case .reset: await reset()
        }
    }

    /// Everything this device keeps goes, and it signs out to its first run.
    /// `defaults` holds every device preference.
    public func reset(defaults: UserDefaults = .standard) async {
        await signOut(flush: false)
        // After the sign-out's own wipe, which keeps Wi-Fi only.
        downloads?.reset()
        store.server = nil
        store.serverKey = nil
        store.insecureServers = []
        store.serverName = nil
        store.profileMemories = [:]
        keepTimeZone(nil)
        for key in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: key) }
        lists.forget()
        ErrorReports.recent.withLock { $0 = [] }
    }

    /// The replica, its queue unsent, the caches, and with `downloads`
    /// every download go; the sign-in, the profile and preferences stay.
    func clearLocal(downloads clearDownloads: Bool) async {
        guard let endpoint, let token = store.token, phase == .browsing else { return }
        launching.start([.updating])
        libraryUpdate = .updating
        launching.begin(.updating)
        // Browsing is made again once the snapshot is in, so it opens on Home.
        phase = .starting
        end(wipe: true, flush: false)
        if clearDownloads { downloads?.removeDownloads() }
        URLCache.shared.removeAllCachedResponses()
        let client = await connect(endpoint, token: token, fresh: true)
        self.client = client
        artwork = ArtworkStore(client: client, kept: .shared) { [weak self] in await self?.artAddress($0) }
        // A snapshot that does not come now comes when the sync loop next reaches the server.
        try? await sync?.engine.catchUp()
        libraryUpdate = nil
        await reload()
        phase = .browsing
    }

    /// The bytes the files under `directory` take on disk; 0 when there is none.
    nonisolated static func bytes(in directory: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys))
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    private static func schemas(_ ranges: Components.Schemas.SyncRanges?) -> String {
        func span(_ low: Int64, _ high: Int64) -> String { low == high ? "\(low)" : "\(low)–\(high)" }
        let mine = "This app \(span(Replica.schemas.lowerBound, Replica.schemas.upperBound))"
        guard let ranges else { return mine }
        return mine + " · server \(span(Int64(ranges.schemaMin), Int64(ranges.schemaMax)))"
    }

    private static func lastSync(_ engine: SyncEngine?, online: Bool) -> String {
        let state: String
        if engine?.unsupported == true {
            state = "Needs update"
        } else if !online {
            state = "Offline"
        } else if engine?.syncing == true {
            state = "Syncing"
        } else {
            state = "Synced"
        }
        let at = engine?.lastSynced?.formatted(date: .abbreviated, time: .standard) ?? "Never"
        return "\(at) · \(state)"
    }

    /// Codecs with their largest picture, HDR, the display and the audio channels.
    static func summary(_ snapshot: CapabilitySnapshot) -> [(String, String?)] {
        let names = ["h264": "H.264", "hevc": "HEVC", "av1": "AV1"]
        let video = snapshot.decoder.videoCodecs.map {
            "\(names[$0.codec] ?? $0.codec) up to \($0.maxWidth)×\($0.maxHeight)"
        }
        var hdr: [Components.Schemas.HdrFormat] = []
        for format in snapshot.decoder.videoCodecs.flatMap { $0.hdrFormats ?? [] } where !hdr.contains(format) {
            hdr.append(format)
        }
        let display = snapshot.display
        return [
            ("Video", video.isEmpty ? "None" : video.joined(separator: ", ")),
            ("HDR", hdr.isEmpty ? "None" : hdr.map(\.rawValue).joined(separator: ", ")),
            (
                "Display",
                "\(display.width)×\(display.height), \(Int(display.refreshRate.rounded())) Hz"
                    + (display.hdrFormats.isEmpty ? "" : ", HDR")
            ),
            ("Audio", "\(snapshot.audioRoute.channels) channels"),
        ]
    }

    /// How this device reaches the network now, where the system says.
    private static func connection() async -> String? {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let answered = OSAllocatedUnfairLock(initialState: false)
            monitor.pathUpdateHandler = { path in
                let first = answered.withLock { done in
                    defer { done = true }
                    return !done
                }
                guard first else { return }
                monitor.cancel()
                let kinds: [(NWInterface.InterfaceType, String)] = [
                    (.wiredEthernet, "Ethernet"), (.wifi, "Wi-Fi"), (.cellular, "Cellular"),
                ]
                continuation.resume(
                    returning: path.status == .satisfied
                        ? kinds.first { path.usesInterfaceType($0.0) }?.1 : "No network")
            }
            monitor.start(queue: .global(qos: .userInitiated))
        }
    }
}

extension DownloadStore {
    /// Every download and what describes it goes, as `wipe`; each profile's download settings stay.
    public func removeDownloads() {
        let settings = ledger.settings
        wipe()
        ledger.settings = settings
        save()
    }

    /// As `wipe`, and Wi-Fi only and every profile's download settings go too.
    public func reset() {
        wipe()
        ledger = DownloadLedger()
        try? FileManager.default.removeItem(at: directory)
    }
}
