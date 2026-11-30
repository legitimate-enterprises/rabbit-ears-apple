import Foundation
import GRDB
import Observation
import RabbitEarsAPI
import SwiftUI

public typealias Home = Components.Schemas.Home
public typealias HomeRow = Components.Schemas.HomeRow
public typealias HomeRowKind = Components.Schemas.HomeRowKind
public typealias HomeEntry = Components.Schemas.HomeEntry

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
    @ObservationIgnored private var profileId: UID?
    /// Counts loads, so only the latest one's rows land.
    @ObservationIgnored private var loads = 0

    public init() {}

    /// Draws the profile's kept answer, then asks the server for Home on
    /// the device's calendar day. An answer that does not come leaves the
    /// kept rows showing.
    public func load(
        _ catalog: CatalogModel, server: ServerEndpoint, now: Date = Date(), timeZone: TimeZone = .current
    ) async {
        loads += 1
        let mine = loads
        let (replica, profile) = (catalog.replica, catalog.profileId)
        if profileId != profile { (profileId, rows, loaded) = (profile, [], false) }
        let key = AppModel.keptHome(server, profile)
        let kept = replica.kept(key).flatMap { try? DownloadStore.decoder.decode(Home.self, from: $0) }
        let shown = await Self.merged(kept?.rows ?? [], profile, replica)
        guard mine == loads else { return }
        rows = shown
        let fresh: Home
        do {
            fresh = try await catalog.client.getHome(
                path: .init(profileId: profile), query: .init(date: OccasionsModel.day(now, in: timeZone))
            ).ok.body.json
        } catch {
            if mine == loads, !Task.isCancelled { loaded = true }
            return
        }
        if let data = try? DownloadStore.encoder.encode(fresh) { replica.keep(data, as: key) }
        let next = await Self.merged(fresh.rows, profile, replica)
        guard mine == loads, !Task.isCancelled else { return }
        (rows, loaded) = (next, true)
    }

    /// `rows` without the entries whose title or video the replica no
    /// longer shows the profile, and a row left with none; each title's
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
                if let id = entry.item?.id {
                    guard seen.contains(id) else { return nil }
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

/// Asks for Home again when it appears, the profile changes, the replica's
/// watch states, stations, libraries or profiles change, `also` changes,
/// the app returns to the foreground and the local day turns over.
private struct HomeReload: ViewModifier {
    let home: HomeModel
    let catalog: CatalogModel
    let also: AnyHashable
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var app
    @State private var days = 0

    func body(content: Content) -> some View {
        let live = app.live
        content
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in days += 1 }
            .task(
                id: "\(catalog.profileId)/\(live.watched)/\(live.stations)/\(live.library)/\(live.household)/"
                    + "\(also)/\(scenePhase == .active)/\(days)"
            ) {
                guard scenePhase == .active, let server = app.endpoint else { return }
                await home.load(catalog, server: server)
            }
    }
}

extension View {
    public func reloadingHome(_ home: HomeModel, with catalog: CatalogModel, also: AnyHashable = 0) -> some View {
        modifier(HomeReload(home: home, catalog: catalog, also: also))
    }
}
