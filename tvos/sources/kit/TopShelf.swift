import Foundation
import RabbitEarsAPI
import TVServices

/// The Top Shelf shows the profile last active on this Apple TV, its
/// Continue Watching and Up Next as Home has them, and nothing for a
/// profile with a PIN or a device signed out.
public enum TopShelf {
    /// The profile whose rows the Top Shelf may show, given the one it
    /// shows now: nil shows none. Starting or unreachable, nothing is known
    /// to change, so `shown` stands.
    public static func owner(phase: AppModel.Phase, active: Account?, profiles: [Account], shown: UID?) -> UID? {
        switch phase {
        case .signedOut: return nil
        case .starting, .unreachable: return shown
        case .choosingHousehold, .choosingProfile, .browsing:
            if let active { return active.hasPin ? nil : active.id }
            return profiles.first { $0.id == shown && !$0.hasPin }?.id
        }
    }

    /// Home's Continue Watching and Up Next for `profile`, in Home's order,
    /// each a section only when it has a title; nil for a profile with a PIN.
    /// YouTube videos are left out: a link names a movie, show, season or episode.
    public static func snapshot(_ rows: [HomeRow], _ catalog: Catalog, profile: Account) -> TopShelfSnapshot? {
        guard !profile.hasPin else { return nil }
        let entries = { (items: [Item]) in
            items.map { item in
                TopShelfSnapshot.Entry(
                    itemId: item.id.description, title: Catalog.title(catalog.show(of: item) ?? item),
                    // As Home's wide tiles: an episode's poster is its still.
                    art: (item.kind == .episode ? ArtworkStore.Kind.poster : .backdrop).rawValue,
                    play: DeepLink(route: .play, itemId: item.id, profileId: profile.id).url,
                    open: DeepLink(route: .item, itemId: item.id, profileId: profile.id).url)
            }
        }
        let row = { (kind: HomeRowKind) in rows.first { $0.kind == kind } }
        let resuming = row(.continueWatching)?.resumables.compactMap { entry -> Item? in
            if case .item(let item) = entry { item } else { nil }
        }
        let sections = [
            TopShelfSnapshot.Section(title: "Continue Watching", entries: entries(resuming ?? [])),
            TopShelfSnapshot.Section(title: "Up Next", entries: entries(row(.nextUp)?.items ?? [])),
        ]
        return TopShelfSnapshot(profileId: profile.id.description, sections: sections.filter { !$0.entries.isEmpty })
    }
}

/// Keeps the App Group's snapshot and its art, and tells the system each
/// time the Top Shelf changes.
@MainActor
public final class TopShelfStore {
    public static let shared = TopShelfStore(
        folder: TopShelfSnapshot.folder,
        changed: {
            TVTopShelfContentProvider.topShelfContentDidChange()
        })

    /// The profile the snapshot on disk is for.
    public private(set) var shown: UID?
    /// The profile allowed to write; a write begun for another lands nothing.
    private var owner: UID?
    private var written: TopShelfSnapshot?
    private let folder: URL?
    private let changed: () -> Void

    init(folder: URL?, changed: @escaping () -> Void) {
        self.folder = folder
        self.changed = changed
        written = TopShelfSnapshot.read(from: folder)
        shown = written.flatMap { UID($0.profileId) }
        owner = shown
    }

    /// Clears the snapshot of any profile but `owner`, at once.
    public func keep(only owner: UID?) {
        self.owner = owner
        guard shown != nil, shown != owner else { return }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        (shown, written) = (nil, nil)
        changed()
    }

    /// Writes `snapshot` with the art each entry needs, fetched with
    /// `art`. Art already saved is kept, so an unreachable server leaves
    /// what was there; art no entry names is removed.
    /// shortcut: saved art is never fetched again while its title stays on
    /// the shelf; compare the artwork's ETag if changed art must show sooner.
    public func publish(_ snapshot: TopShelfSnapshot, art: (UID, ArtworkStore.Kind) async -> Data?) async {
        guard let folder, snapshot != written, owner?.description == snapshot.profileId else { return }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let entries = snapshot.sections.flatMap(\.entries)
        for entry in entries where !files.fileExists(atPath: folder.appending(path: entry.imageName).path) {
            guard let id = UID(entry.itemId), let kind = ArtworkStore.Kind(rawValue: entry.art),
                let data = await art(id, kind)
            else { continue }
            guard owner?.description == snapshot.profileId, !Task.isCancelled else { return }
            try? data.write(to: folder.appending(path: entry.imageName), options: .atomic)
        }
        guard owner?.description == snapshot.profileId, !Task.isCancelled,
            let data = try? JSONEncoder().encode(snapshot)
        else { return }
        try? data.write(to: folder.appending(path: "snapshot.json"), options: .atomic)
        let names = Set(entries.map(\.imageName) + ["snapshot.json"])
        for file in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(file) {
            try? files.removeItem(at: folder.appending(path: file))
        }
        (shown, written) = (UID(snapshot.profileId), snapshot)
        changed()
    }
}
