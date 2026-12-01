import Foundation
import Observation
import RabbitEarsAPI

/// Selection mode over a library grid or list: which items are picked, and
/// the anchor a Shift-click extends from. The view passes the order it shows.
@MainActor
@Observable
public final class Selection {
    public private(set) var active = false
    public private(set) var picked: Set<UID> = []
    public private(set) var inPickOrder: [UID] = []
    private var anchor: UID?
    /// True while Select all reads the pages it has not yet.
    public private(set) var gathering = false
    /// What the list on screen offers Select all; set by that list.
    @ObservationIgnored public var source: Source?
    @ObservationIgnored private(set) var gather: Task<Void, Never>?

    /// A screen's whole listing as filtered now: what is loaded, whether that
    /// is all of it, and how to read the rest.
    public struct Source {
        let ids: @MainActor () -> [UID]
        let complete: @MainActor () -> Bool
        let load: @MainActor () async -> Void

        /// `pager` is asked each time, as a list makes a new pager when its filter changes.
        public init<Element>(
            _ pager: @escaping @MainActor () -> Pager<Element>?, id: @escaping @Sendable (Element) -> UID
        ) {
            ids = { pager()?.items.map(id) ?? [] }
            complete = { pager()?.done ?? false }
            load = { await pager()?.loadAll() }
        }

        /// A listing held whole, as the catalog's.
        public init(ids: @escaping @MainActor () -> [UID]) {
            self.ids = ids
            complete = { true }
            load = {}
        }
    }

    public init() {}

    public var count: Int { picked.count }

    /// How much of the listing Select all has in hand.
    public var loaded: Int { source?.ids().count ?? 0 }

    public func contains(_ id: UID) -> Bool { picked.contains(id) }

    public func begin() { active = true }

    /// Whether a screen selecting `kind` offers Select: never while selecting, and a kind whose
    /// actions are all an adult's to an adult profile only.
    public func offersSelect(_ kind: SelectKind?, adult: Bool) -> Bool {
        guard !active, let kind else { return false }
        return kind.watches || adult
    }

    public func end() {
        gather?.cancel()
        gather = nil
        gathering = false
        active = false
        clear()
    }

    public func toggle(_ id: UID) {
        if picked.remove(id) == nil {
            add([id])
        } else {
            inPickOrder.removeAll { $0 == id }
        }
        anchor = id
    }

    /// Picks everything from the anchor to id as shown; with no anchor shown, a toggle.
    public func extend(to id: UID, in order: [UID]) {
        guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) else {
            return toggle(id)
        }
        add(order[min(from, to)...max(from, to)])
    }

    /// Whether the whole listing, every page of it, is picked.
    public var allPicked: Bool {
        guard let source, source.complete() else { return false }
        let ids = source.ids()
        return !ids.isEmpty && ids.allSatisfy(picked.contains)
    }

    /// Picks the whole listing, reading the pages not yet loaded first, or
    /// with it all picked, clears the picks and stays in selection mode.
    /// Ending the selection cancels the reading; a page that fails picks nothing.
    public func toggleAll() {
        guard !gathering, let source else { return }
        if allPicked { return clear() }
        gathering = true
        gather = Task {
            await source.load()
            guard !Task.isCancelled else { return }
            // The listing now, which a filter changed meanwhile has made another, unread one.
            if let now = self.source, now.complete() { add(now.ids()) }
            gathering = false
        }
    }

    private func clear() {
        picked = []
        inPickOrder = []
        anchor = nil
    }

    private func add(_ ids: some Sequence<UID>) {
        for id in ids where picked.insert(id).inserted { inPickOrder.append(id) }
    }

    /// The picked ids in the order shown.
    public func ordered(_ order: [UID]) -> [UID] { order.filter(picked.contains) }
}

/// What a library selection holds, which decides the actions it offers.
public enum SelectKind: Sendable {
    case movie, show, channel, video, album, artist, song

    /// Nothing from YouTube goes in a playlist.
    public var playlistKind: PlaylistKind? {
        switch self {
        case .movie: .movies
        case .show: .tv
        case .album, .artist, .song: .music
        case .channel, .video: nil
        }
    }

    public var watches: Bool { [.movie, .show, .channel, .video].contains(self) }
    /// Movies and shows take kids' content, channels for kids.
    public var kidsContent: Bool { [.movie, .show, .channel].contains(self) }
    public var youtube: Bool { self == .channel || self == .video }
}
