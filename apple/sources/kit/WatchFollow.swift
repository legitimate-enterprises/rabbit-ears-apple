import Foundation
import RabbitEarsAPI
import SwiftUI

/// When a screen reads again after watch changes of the active profile. A
/// change naming what it shows reads at once. Any other is passed over by a
/// screen showing items, and paced for a list whose order, membership or
/// counts derive from watch state: at once for a mark made here, else at
/// most once a `period` while in view, and once on coming back into view
/// after one heard away.
public struct WatchPace: Sendable, Equatable {
    public static let period = Duration.seconds(60)
    /// `LiveFeed.watched` as of the last read, or as first seen in view.
    public private(set) var seen: Int?
    private var readAt: ContinuousClock.Instant?
    /// `CatalogModel.marks` as of the last read.
    private var marks = 0
    /// `LiveFeed.watched` when the screen left view; nil while in view.
    private var away: Int?

    public init() {}

    /// The wait before reading again, in view with `count` watch changes
    /// heard and `marks` made here by `now`: nil for no read, zero for at
    /// once. `named` says one heard since the last read names what the
    /// screen shows.
    public mutating func wait(
        _ count: Int, marks: Int = 0, named: Bool, paced: Bool, at now: ContinuousClock.Instant
    ) -> Duration? {
        let left = away
        away = nil
        guard let seen else {
            // A screen reads as it first comes into view.
            (self.seen, readAt, self.marks) = (count, now, marks)
            return nil
        }
        guard count != seen else { return nil }
        if named { return .zero }
        guard paced else {
            (self.seen, self.marks) = (count, marks)
            return nil
        }
        if marks != self.marks { return .zero }
        if let left, left != count { return .zero }
        guard let readAt else { return .zero }
        let since = readAt.duration(to: now)
        return since >= Self.period ? .zero : Self.period - since
    }

    public mutating func left(_ count: Int) { away = count }

    public mutating func read(_ count: Int, marks: Int = 0, at now: ContinuousClock.Instant) {
        (seen, readAt, self.marks) = (count, now, marks)
    }
}

extension LibraryList {
    /// Whether the list's order or membership under `sort` and `filters`
    /// derives from watch state, so a watch change re-reads it, paced;
    /// Channels always, for each channel's unwatched mark.
    public func followsWatch(sort: LibrarySort, filters: Set<ListFilter>) -> Bool {
        self == .channels || [.lastWatched, .recentlyPlayed].contains(sort)
            || !filters.isDisjoint(with: [.unwatched, .inProgress])
    }
}

extension AppModel {
    /// Whether `list`, as the active profile sorts and filters it, follows watch state.
    public func followsWatch(_ list: LibraryList) -> Bool {
        list.followsWatch(sort: sort(list), filters: filters(list).on)
    }
}

/// Reads again after watch changes of the active profile as `WatchPace` decides.
private struct WatchFollow: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog: CatalogModel?
    let ids: Set<UID>
    let paced: Bool
    let read: @MainActor () async -> Void
    @State private var pace = WatchPace()
    @State private var inView = false

    func body(content: Content) -> some View {
        let live = app.live
        content
            .onAppear { inView = true }
            .onDisappear {
                inView = false
                pace.left(live.watched)
            }
            // A mark lands in the catalog after its watch change, so either may come last.
            .task(id: inView ? [live.watched, catalog?.marks ?? 0] : nil) {
                let (count, marks) = (live.watched, catalog?.marks ?? 0)
                let named = live.watchChanged(ids, since: pace.seen ?? count)
                guard inView, let wait = pace.wait(count, marks: marks, named: named, paced: paced, at: .now)
                else { return }
                if wait > .zero {
                    // A change heard meanwhile starts this again, to the same deadline.
                    try? await Task.sleep(for: wait)
                    if Task.isCancelled { return }
                }
                pace.read(live.watched, marks: catalog?.marks ?? 0, at: .now)
                // Apart from this task, which the next change cancels.
                Task { await read() }
            }
    }
}

extension View {
    /// Refreshes what the screen shows of watch state when a watch change
    /// of the active profile names one of `ids`, the items, playlists and
    /// collections it shows: at once in view, or once back in view.
    public func refreshingOnWatch(of ids: Set<UID>, _ refresh: @escaping @MainActor () async -> Void) -> some View {
        modifier(WatchFollow(ids: ids, paced: false, read: refresh))
    }

    /// Re-reads, while `paced`, a list whose order, membership or counts
    /// derive from watch state, as `WatchPace` paces it; a change naming
    /// one of `ids` re-reads it at once.
    public func rereadingOnWatch(
        _ paced: Bool = true, naming ids: Set<UID> = [], _ read: @escaping @MainActor () async -> Void
    ) -> some View {
        modifier(WatchFollow(ids: ids, paced: paced, read: read))
    }

    /// Keeps `held` at `catalog`'s watch states as of the last paced
    /// re-read while `paced`, taking them again at once when `key`, as the
    /// list's sort and filters, changes, the catalog loads or a mark is made here.
    public func holdingWatch(
        _ held: Binding<[Item.ID: WatchState]?>, of catalog: CatalogModel, paced: Bool, key: AnyHashable
    ) -> some View {
        rereadingOnWatch(paced) { held.wrappedValue = catalog.catalog.watch }
            .onChange(of: [key, catalog.revision, catalog.marks], initial: true) {
                held.wrappedValue = catalog.catalog.watch
            }
    }
}
