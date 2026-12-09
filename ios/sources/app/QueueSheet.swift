import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct QueueSheet: View {
    let player: RabbitEarsKit.MusicPlayer

    var body: some View {
        let queue = player.queue
        let upNext = queue.upNext
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Up next").font(.system(size: 22, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear") { player.clearUpNext() }.buttonStyle(LinkButtonStyle()).disabled(upNext.isEmpty)
            }
            Text(summary(queue, upNext)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            if upNext.isEmpty {
                Text("Nothing is queued after this song.").foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity).padding(.top, 40)
                Spacer()
            } else {
                List {
                    ForEach(upNext) { entry in
                        row(entry.song)
                            .contentShape(.rect)
                            .onTapGesture { Task { await player.jump(to: entry.id) } }
                            .contextMenu {
                                Button("Remove from Up next", systemImage: "minus.circle", role: .destructive) {
                                    player.removeFromUpNext(entry.id)
                                }
                            }
                            .accessibilityAction(named: "Remove from Up next") { player.removeFromUpNext(entry.id) }
                            .deleteDisabled(true)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    }
                    .onMove { player.moveUpNext(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
            }
        }
        .padding(.horizontal, 20).padding(.top, 24)
        .foregroundStyle(Theme.primary)
    }

    private func summary(_ queue: AudioQueue, _ upNext: [AudioQueue.Entry]) -> String {
        let total = upNext.reduce(Int64(0)) { $0 + ($1.song.durationMs ?? 0) }
        return "Playing from \(queue.source) · \(Format.songs(upNext.count, durationMs: total))"
    }

    private func row(_ song: MusicSong) -> some View {
        HStack(spacing: 12) {
            ArtSquare(id: song.albumId, radius: 6, placeholder: .album, badges: StatusBadges(id: song.id))
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(
                    [song.artistName, song.durationMs.map { Format.clock(seconds: Double($0) / 1000) }]
                        .compactMap { $0 }.joined(separator: " · ")
                )
                .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
        }
    }
}
