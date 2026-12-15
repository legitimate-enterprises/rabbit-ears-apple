import Foundation
import GRDB
import Observation
import RabbitEarsAPI
import SwiftUI

public typealias Home = Components.Schemas.Home
public typealias HomeRow = Components.Schemas.HomeRow
public typealias HomeRowKind = Components.Schemas.HomeRowKind
public typealias HomeEntry = Components.Schemas.HomeEntry
public typealias HomeRowSetting = Components.Schemas.HomeRowSetting

extension HomeRow {
    /// Unique among a Home's rows: one of each kind but occasion, one of those per occasion.
    public var key: String { "\(kind.rawValue) \(occasion?.id.description ?? "")" }
    public var items: [Item] { entries.compactMap(\.item) }
    public var videos: [YouTubeVideo] { entries.compactMap(\.video) }
    public var stations: [Station] { entries.compactMap(\.station) }
    /// Continue watching's titles and videos, in its order.
    public var resumables: [Resumable] {
        entries.compactMap { entry in entry.video.map(Resumable.video) ?? entry.item.map(Resumable.item) }
    }
}

/// Home as the server decides it for the active profile. The last answer
/// for a profile on a server is kept with the account's other kept values
/// and shows at once, then the server's next answer replaces it. Each
/// answer shows under the replica's newer watch states, so a change made
/// here shows before the server has it.
@MainActor
@Observable
public final class HomeModel {
    public private(set) var rows: [HomeRow] = []
    /// The server has answered or failed since the profile's rows were first drawn, so empty rows are an empty Home.
    public private(set) var loaded = false
    /// The rows are as a launch shows them, which its splash waits on: the
    /// server has answered or failed, or kept rows have waited `patience` for it.
    public var settled: Bool { loaded || overdue }
    private var overdue = false
    @ObservationIgnored private var profileId: UID?
    /// Counts loads, so only the latest one's rows land.
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private let patience: Duration

    public init(patience: Duration = LaunchPace.fresh) { self.patience = patience }

    /// The rows a watch-state change moves.
    static let watchRows: [HomeRowKind] = [.continueWatching, .nextUp, .onNow]

    /// The items, videos, playlists and collections the rows show, which a
    /// watch change naming one reloads the watch rows for at once.
    public var shown: Set<UID> {
        Set(
            rows.flatMap(\.entries).flatMap { entry in
                [entry.item?.id, entry.video?.id, entry.playlist?.id, entry.collection?.id].compactMap { $0 }
            })
    }

    /// Draws the profile's kept answer, then asks the server for Home on
    /// the device's calendar day. An answer that does not come leaves the
    /// kept rows showing. True once the server's answer shows.
    @discardableResult
    public func load(
        _ catalog: CatalogModel, server: ServerEndpoint, now: Date = Date(), timeZone: TimeZone = .current
    ) async -> Bool {
        loads += 1
        let mine = loads
        let (replica, profile) = (catalog.replica, catalog.profileId)
        if profileId != profile { (profileId, rows, loaded, overdue) = (profile, [], false, false) }
        let key = AppModel.keptHome(server, profile)
        let kept = replica.kept(key).flatMap { try? DownloadStore.decoder.decode(Home.self, from: $0) }
        let shown = await Self.merged(Self.arranged(kept?.rows ?? [], profile, replica), profile, replica)
        guard mine == loads else { return false }
        rows = shown
        if !shown.isEmpty, !settled {
            Task { [patience] in
                try? await Task.sleep(for: patience)
                if profileId == profile { overdue = true }
            }
        }
        let fresh: Home
        do {
            fresh = try await catalog.client.getHome(
                path: .init(profileId: profile), query: .init(date: OccasionsModel.day(now, in: timeZone))
            ).ok.body.json
        } catch {
            if mine == loads, !Task.isCancelled { loaded = true }
            return false
        }
        if let data = try? DownloadStore.encoder.encode(fresh) { replica.keep(data, as: key) }
        let next = await Self.merged(fresh.rows, profile, replica)
        guard mine == loads, !Task.isCancelled else { return false }
        (rows, loaded) = (next, true)
        return true
    }

    /// Asks the server again for the watch rows alone and puts them in
    /// place of those shown and kept; the profile's Home must have loaded.
    /// True once they show.
    @discardableResult
    public func reloadWatchRows(
        _ catalog: CatalogModel, server: ServerEndpoint, now: Date = Date(), timeZone: TimeZone = .current
    ) async -> Bool {
        loads += 1
        let mine = loads
        let (replica, profile) = (catalog.replica, catalog.profileId)
        guard profileId == profile else { return false }
        let fresh: Home
        do {
            fresh = try await catalog.client.getHome(
                path: .init(profileId: profile),
                query: .init(date: OccasionsModel.day(now, in: timeZone), rows: Self.watchRows)
            ).ok.body.json
        } catch {
            return false
        }
        let order = await Self.order(profile, replica)
        let key = AppModel.keptHome(server, profile)
        if let kept = replica.kept(key).flatMap({ try? DownloadStore.decoder.decode(Home.self, from: $0) }),
            let data = try? DownloadStore.encoder.encode(
                Home(rows: Self.patched(kept.rows, with: fresh.rows, kinds: Self.watchRows, order: order)))
        {
            replica.keep(data, as: key)
        }
        let next = await Self.merged(fresh.rows, profile, replica)
        guard mine == loads, !Task.isCancelled else { return false }
        rows = Self.patched(rows, with: next, kinds: Self.watchRows, order: order)
        return true
    }

    /// `rows` with each row of `kinds` as `fresh` has it: replaced, added
    /// where `order` places its kind, or gone when `fresh` has none.
    static func patched(
        _ rows: [HomeRow], with fresh: [HomeRow], kinds: [HomeRowKind], order: [HomeRowKind]
    ) -> [HomeRow] {
        let place = { (kind: HomeRowKind) in order.firstIndex(of: kind) ?? order.count }
        var out = rows.filter { !kinds.contains($0.kind) }
        for row in fresh where kinds.contains(row.kind) {
            out.insert(row, at: out.firstIndex { place($0.kind) > place(row.kind) } ?? out.endIndex)
        }
        return out
    }

    /// Continue watching, then the profile's Home rows in its order; the
    /// default order when the replica cannot say.
    private static func order(_ profile: UID, _ replica: Replica) async -> [HomeRowKind] {
        let kinds =
            (try? await replica.read { db in
                try String.fetchAll(
                    db, sql: "SELECT kind FROM profile_home_row WHERE account_id = ? ORDER BY position, kind",
                    arguments: [profile])
            }).map { $0.compactMap(HomeRowKind.init(rawValue:)) } ?? []
        return [.continueWatching]
            + (kinds.isEmpty
                ? HomeRowSetting.KindPayload.allCases.compactMap { HomeRowKind(rawValue: $0.rawValue) } : kinds)
    }

    /// Kept rows as the profile's Home row settings in the replica have
    /// them, this device's unsent edit among them: a kind turned off left
    /// out, the rest in its order after Continue watching.
    private static func arranged(_ rows: [HomeRow], _ profile: UID, _ replica: Replica) async -> [HomeRow] {
        guard
            let settings = try? await replica.read({ db in
                try Row.fetchAll(
                    db, sql: "SELECT kind, enabled FROM profile_home_row WHERE account_id = ? ORDER BY position, kind",
                    arguments: [profile]
                ).map { ($0["kind"] as String, $0["enabled"] as Bool) }
            })
        else { return rows }
        let place = Dictionary(settings.enumerated().map { ($1.0, $0) }) { first, _ in first }
        let off = Set(settings.filter { !$0.1 }.map(\.0))
        // Continue watching has no place, so it stays first.
        return rows.filter { !off.contains($0.kind.rawValue) }.enumerated()
            .sorted {
                (place[$0.element.kind.rawValue] ?? -1, $0.offset) < (place[$1.element.kind.rawValue] ?? -1, $1.offset)
            }
            .map(\.element)
    }

    /// `rows` without the entries whose title or video the replica no
    /// longer shows the profile or whose title is of a kind this client does
    /// not know, and a row left with none; each title's
    /// watch state the replica's unless older, and each video's the
    /// replica's. A replica that cannot be read leaves them as they are.
    private static func merged(_ rows: [HomeRow], _ profile: UID, _ replica: Replica) async -> [HomeRow] {
        let ids = rows.flatMap(\.entries).compactMap { $0.item?.id ?? $0.video?.id }
        guard !ids.isEmpty,
            let read = try? await replica.read({ db in
                let list = ReplicaRows.json(ids)
                let seen = try UID.fetchSet(
                    db,
                    sql: "SELECT id FROM item WHERE id IN (SELECT unhex(value, '-') FROM json_each(?)) AND id "
                        + ReplicaRows.seenBy, arguments: [list, profile])
                let states = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT * FROM watch_state
                        WHERE account_id = ? AND item_id IN (SELECT unhex(value, '-') FROM json_each(?))
                        """, arguments: [profile, list]
                ).map(ReplicaRows.watchState)
                return (seen, Dictionary(uniqueKeysWithValues: states.map { ($0.itemId, $0) }))
            })
        else { return rows }
        let (seen, states) = read
        return rows.compactMap { row in
            var row = row
            row.entries = row.entries.compactMap { entry in
                var entry = entry
                if let item = entry.item {
                    let id = item.id
                    guard seen.contains(id), item.kind.isKnown else { return nil }
                    if let state = states[id], state.changedAt >= entry.watchState?.changedAt ?? .distantPast {
                        entry.watchState = state
                    }
                } else if let id = entry.video?.id {
                    guard seen.contains(id) else { return nil }
                    if let state = states[id] {
                        entry.video?.watched = state.watched
                        entry.video?.positionMs = state.positionMs
                        entry.video?.lastPlayedAt = state.lastPlayedAt
                    }
                }
                return entry
            }
            return row.entries.isEmpty ? nil : row
        }
    }
}

/// What Home loads for: a change of any part asks for it again.
struct HomeCause: Equatable {
    var profile: UID
    var stations: Int
    var library: Int
    var household: Int
    var also: AnyHashable
    var active: Bool
    var days: Int
}

/// Asks for Home again when it appears, the profile changes, the replica's
/// stations, libraries or profiles change, `also` changes, the app returns
/// to the foreground and the local day turns over. A watch change asks for
/// the watch rows alone once Home has shown, else for all of it: at once for
/// one naming what Home shows, paced as `WatchPace` paces a list for any other.
private struct HomeReload: ViewModifier {
    let home: HomeModel
    let catalog: CatalogModel
    let also: AnyHashable
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var app
    @State private var days = 0
    /// Whether the server's Home has shown since Home last left the foreground.
    @State private var landed = false

    func body(content: Content) -> some View {
        let live = app.live
        let cause = HomeCause(
            profile: catalog.profileId, stations: live.stations, library: live.library, household: live.household,
            also: also, active: scenePhase == .active, days: days)
        content
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in days += 1 }
            .task(id: cause) {
                guard cause.active, let server = app.endpoint else {
                    landed = false
                    return
                }
                landed = await home.load(catalog, server: server) || landed
            }
            .rereadingOnWatch(naming: home.shown) {
                guard scenePhase == .active, let server = app.endpoint else { return }
                if landed {
                    await home.reloadWatchRows(catalog, server: server)
                } else {
                    landed = await home.load(catalog, server: server)
                }
            }
    }
}

extension View {
    public func reloadingHome(_ home: HomeModel, with catalog: CatalogModel, also: AnyHashable = 0) -> some View {
        modifier(HomeReload(home: home, catalog: catalog, also: also))
    }
}

extension HomeRowSetting.KindPayload {
    /// The row's name in Preferences, as Home titles it.
    public var label: String {
        switch self {
        case .nextUp: "Next up"
        case .onNow: "On now"
        case .occasion: "Occasions"
        case .recentlyAdded: "Recently added"
        case .newVideos: "New from your channels"
        case .unknown: ""
        }
    }
}

extension Account {
    /// Home's rows after Continue watching, which is always first and shown, in the profile's order; only
    /// the kinds this client knows.
    public var homeRowSettings: [HomeRowSetting] {
        (homeRows ?? HomeRowSetting.KindPayload.allCases.map { .init(kind: $0, enabled: true) }).filter(\.kind.isKnown)
    }
}

extension AppModel {
    public static let unknownHomeRows =
        "Home has a row this version of the app doesn’t know. Update the app to change Home’s rows."

    /// Saves the profile's Home rows with `change` made to them, here at once and offline too. Refused while
    /// the profile has a row of a kind this client does not know, which a save would drop.
    public func saveHomeRows(of profile: Account, _ change: (inout [HomeRowSetting]) -> Void) async throws {
        guard profile.homeRows?.allSatisfy(\.kind.isKnown) != false else { throw AppError.server(Self.unknownHomeRows) }
        var rows = profile.homeRowSettings
        change(&rows)
        try await savePreferences(for: profile, color: nil, hideKidsContent: nil, homeRows: rows)
    }
}
