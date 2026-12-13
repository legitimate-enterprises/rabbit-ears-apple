import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A playlist's entries as list rows; a station's contents are these rows
/// of its playlist. A movie's or episode's art plays from it and the rest of its row opens its details;
/// any other row plays from it.
struct PlaylistEntryRows: View {
    @Environment(Services.self) private var services
    @Environment(CatalogModel.self) private var catalog
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let playlistId: UID
    let entries: [PlaylistEntry]
    var editable = true
    /// The entry holding the profile's place, which the current-row marker sits on.
    var current: UID?
    /// A playlist's page numbers its rows; a station's contents do not.
    var numbered = false
    /// Takes the entries read again after an edit.
    let changed: ([PlaylistEntry]?) -> Void
    /// Plays from a tapped entry; nil for a station's, which plays only on the air.
    var play: ((PlaylistEntry) -> Void)?
    /// The marks of the videos' channels, which their menus' For checks.
    @State private var marks: [UID: Audience] = [:]

    var body: some View {
        var moving: ((IndexSet, Int) -> Void)?
        var removing: ((IndexSet) -> Void)?
        if editable {
            moving = { move($0, $1) }
            removing = { remove($0) }
        }
        return ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            HStack(spacing: 12) {
                if numbered { RowNumber(number: index + 1, current: entry.id == current) }
                Group {
                    if let play, let item = entry.item, item.kind == .movie || item.kind == .episode {
                        split(entry, item) { play(entry) }
                    } else if let play {
                        Button {
                            play(entry)
                        } label: {
                            row(entry)
                        }.buttonStyle(.plain)
                    } else {
                        row(entry)
                    }
                }
                // A song's star follows its length; a row's own button would swallow its tap.
                if let song = entry.song {
                    if let ms = song.durationMs {
                        Text(Format.clock(seconds: Double(ms) / 1000)).font(.system(size: 15)).monospacedDigit()
                            .foregroundStyle(Theme.secondary)
                    }
                    FavoriteButton(id: song.id, side: 32).font(.system(size: 15)).buttonStyle(.plain)
                        .foregroundStyle(Theme.secondary)
                }
            }
            .contextMenu { menu(entry) }
            .listRowBackground(entry.id == current ? Theme.amber.opacity(0.08) : Color.clear)
        }
        .onMove(perform: moving)
        .onDelete(perform: removing)
        .task(id: "\(entries.map(\.id))/\(browser.revision)") {
            guard app.activeProfile?.kind == .adult else { return }
            var read: [UID: Audience] = [:]
            for channel in Set(entries.compactMap(\.video?.channelId)) {
                read[channel] = await services.youtube.channelMark(channel)
            }
            marks = read
        }
    }

    /// A row's long-press menu, as its title's tile has.
    @ViewBuilder
    private func menu(_ entry: PlaylistEntry) -> some View {
        let play = play.map { play in { play(entry) } }
        if let item = entry.item {
            TitleMenu(item: item, tile: true, play: play)
        } else if let video = entry.video {
            VideoMenu(video: video, tile: true, audience: marks[video.channelId], play: play)
        } else if let channel = entry.channel {
            ChannelMenu(channel: channel, tile: true)
        } else if let song = entry.song {
            SongMenu(song: song) {
                if let play { play() } else { Task { await services.player.play([song], source: song.title) } }
            }
        }
    }

    private func remove(_ offsets: IndexSet) {
        let doomed = offsets.map { entries[$0] }
        Task {
            for entry in doomed { await services.playlists.remove(entry) }
            changed(await services.playlists.entries(of: playlistId))
        }
    }

    private func row(_ entry: PlaylistEntry) -> some View {
        HStack(spacing: 12) {
            art(entry)
            text(entry)
        }
        .contentShape(.rect)
    }

    /// Offline, a title not on this device has no play button; the whole row opens its details.
    @ViewBuilder
    private func split(_ entry: PlaylistEntry, _ item: Item, play: @escaping () -> Void) -> some View {
        if app.needsServer(.play, item.id) {
            Button {
                browser.open(item)
            } label: {
                row(entry)
            }.buttonStyle(.plain)
        } else {
            HStack(spacing: 0) {
                Button(action: play) {
                    art(entry).overlay { PlayBadge(size: 26) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(EpisodeText.playLabel(item, catalog.catalog))
                Button {
                    browser.open(item)
                } label: {
                    text(entry).padding(.leading, 12).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
    }

    /// A title's, video's or channel's watch mark; a song, album, artist or collection row carries none.
    private static func status(_ entry: PlaylistEntry, _ catalog: Catalog) -> WatchStatus? {
        catalog.watchStatus(entry) ?? entry.video?.watchStatus ?? entry.channel?.watchStatus
    }

    private func art(_ entry: PlaylistEntry) -> some View {
        let music = entry.song != nil || entry.album != nil || entry.artist != nil
        return ArtSquare(
            id: entry.artId, aspect: music ? 1 : 2 / 3, radius: 6, collection: entry.kind == .collection,
            placeholder: entry.kind == .collection ? .collection : .playlist,
            badges: entry.song.map { StatusBadges(id: $0.id) }
        )
        .frame(width: 44)
        .overlay(alignment: .topTrailing) {
            if let status = Self.status(entry, catalog.catalog) { WatchDot(status: status) }
        }
        .overlay(alignment: .bottom) {
            if play != nil, let progress = catalog.catalog.resumeProgress(entry) { ProgressBar(value: progress) }
        }
    }

    private func text(_ entry: PlaylistEntry) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(PlaylistText.title(entry)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(entry.id == current ? Theme.amber : Theme.primary)
                Text(PlaylistText.detail(entry, catalog: catalog.catalog)).font(.system(size: 12)).foregroundStyle(
                    Theme.secondary
                )
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    /// A drop below the old place counts the entry itself, which has left its old place by then.
    private func move(_ source: IndexSet, _ destination: Int) {
        guard let from = source.first else { return }
        let entry = entries[from]
        Task {
            await services.playlists.move(entry, to: destination > from ? destination - 1 : destination)
            changed(await services.playlists.entries(of: playlistId))
        }
    }
}
