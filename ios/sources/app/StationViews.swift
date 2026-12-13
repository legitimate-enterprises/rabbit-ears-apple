import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct StationGlyph: View {
    var size: CGFloat = 22

    var body: some View {
        StationMark()
            .stroke(Theme.amber, style: StrokeStyle(lineWidth: max(1.5, size / 11), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size * 0.9)
            .accessibilityHidden(true)
    }
}

/// A station's own tile: the image its owner set, else drawn from its name.
struct StationIdentity: View {
    let id: UID
    let name: String
    var aspect: CGFloat = 16 / 9
    var radius: CGFloat = 8
    var imageUrl: String?

    var body: some View {
        if let imageUrl {
            ArtSquare(id: id, aspect: aspect, radius: radius, url: imageUrl, badged: false)
        } else {
            drawn
        }
    }

    private var drawn: some View {
        Theme.card.aspectRatio(aspect, contentMode: .fit)
            .overlay {
                VStack(spacing: 6) {
                    StationGlyph()
                    Text(name).font(.system(size: 12, weight: .bold)).multilineTextAlignment(.center).lineLimit(2)
                        .foregroundStyle(Theme.primary)
                }
                .padding(8)
            }
            .clipShape(.rect(cornerRadius: radius))
            .accessibilityHidden(true)
    }
}

/// The station's own image, else what is on, else what is next, else its
/// own tile; square for music.
struct StationArt: View {
    let station: Station
    var radius: CGFloat = 8

    var body: some View {
        let program = StationText.art(station.onAir)
        if station.imageUrl != nil {
            StationIdentity(
                id: station.id, name: station.name, aspect: station.kind == .music ? 1 : 16 / 9, radius: radius,
                imageUrl: station.imageUrl)
        } else if let song = program?.song {
            ArtSquare(id: song.albumId, radius: radius, placeholder: .album, badged: false)
        } else if let item = program?.item {
            ArtBlock(item: item, aspect: 16 / 9, radius: radius, badged: false)
        } else {
            StationIdentity(
                id: station.id, name: station.name, aspect: station.kind == .music ? 1 : 16 / 9, radius: radius)
        }
    }
}

/// A library's Stations chip: New station for an adult, then that kind's stations as rows.
struct StationsList: View {
    @Environment(Services.self) private var services
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let kind: PlaylistKind
    @State private var list: [Station]?

    var body: some View {
        LazyVStack(spacing: 12) {
            if app.activeProfile?.kind == .adult {
                Button {
                    browser.editingStation = StationEditRequest(kind: kind)
                } label: {
                    Label("New station", systemImage: "plus").font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.amber)
            }
            if let list {
                ForEach(list) { row($0) }
                if list.isEmpty { EmptyNote(text: "No stations yet.") }
            } else if let error = services.stations.error {
                Text(error).font(.system(size: 13)).foregroundStyle(Theme.error)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .task(id: browser.revision) { await load() }
        .reloads { await load() }
    }

    /// A list the server could not answer keeps what it showed.
    private func load() async {
        guard let loaded = await services.stations.list(kind) else { return }
        list = loaded
    }

    private func row(_ station: Station) -> some View {
        Button {
            browser.open(.station(station.id))
        } label: {
            HStack(spacing: 14) {
                StationArt(station: station).frame(width: station.kind == .music ? 76 : 136)
                    .overlay(alignment: .bottomTrailing) { StatusBadges(id: nil, smart: station.smart == true) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(station.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    ForEach(Array(StationText.lines(station.onAir, kind: station.kind).enumerated()), id: \.offset) {
                        Text($0.element).font(.system(size: 13)).lineLimit(1)
                            .foregroundStyle($0.offset == 0 ? Theme.synopsis : Theme.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Home's On now row: the stations the server says have something on.
struct OnNowStrip: View {
    @Environment(Services.self) private var services
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(\.shellLayout) private var layout
    let list: [Station]

    var body: some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("On now").font(.system(size: 20, weight: .bold))
                if layout.wide {
                    ColumnGrid(.onNow, spacing: 16) { ForEach(list) { card($0) } }
                } else {
                    strip
                }
            }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(list) { tile($0).frame(width: $0.kind == .music ? 110 : 170) }
            }
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .padding(.horizontal, -20)
    }

    /// A wide iPad's card: the art beside the station's name and what is on.
    private func card(_ station: Station) -> some View {
        Button {
            browser.tune(station, music: services.player, app: app)
        } label: {
            HStack(spacing: 12) {
                StationArt(station: station).frame(width: station.kind == .music ? 72 : 128)
                    .overlay(alignment: .bottom) {
                        if let fraction = StationText.onNowFraction(station.onAir) {
                            ProgressBar(value: fraction, height: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(StationText.onNowName(station)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if let now = station.onAir.now {
                        Text(StationText.title(now)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(height: 96)
            .background(Theme.card, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairline))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(StationText.onNowLabel(station))
        .contextMenu {
            Button("Go to details", systemImage: "info.circle") { browser.open(.station(station.id)) }
        }
    }

    private func tile(_ station: Station) -> some View {
        Button {
            browser.tune(station, music: services.player, app: app)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                StationArt(station: station)
                    .overlay { PlayBadge() }
                    .overlay(alignment: .bottom) {
                        if let fraction = StationText.onNowFraction(station.onAir) {
                            ProgressBar(value: fraction, height: 4)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) { StatusBadges(id: nil, smart: station.smart == true) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(StationText.onNowName(station)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let now = station.onAir.now {
                        Text(StationText.title(now)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            .lineLimit(2, reservesSpace: true)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(StationText.onNowLabel(station))
        .contextMenu {
            Button("Go to details", systemImage: "info.circle") { browser.open(.station(station.id)) }
        }
    }
}

/// A wide iPad's Stations: every station the profile sees as a guide, its name and then what is on,
/// next and later. What is on tunes in; the name opens the station's page.
struct StationsGuide: View {
    @Environment(Services.self) private var services
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @State private var list: [Station]?

    /// The station's column; what is on takes half of the rest, next and later a quarter each.
    private static let name: CGFloat = 210
    private static let gap: CGFloat = 8
    private static let margin: CGFloat = 20

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Self.gap) {
                if app.activeProfile?.kind == .adult {
                    Menu {
                        ForEach([PlaylistKind.movies, .tv, .music, .youtube], id: \.self) { kind in
                            Button(StationText.kind(kind)) { browser.editingStation = StationEditRequest(kind: kind) }
                        }
                    } label: {
                        Label("New station", systemImage: "plus").font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if let list {
                    if list.isEmpty { EmptyNote(text: "No stations yet.") }
                    columns(
                        Color.clear.frame(height: 1), heading("On now"), heading("Next"), heading("Later"))
                    ForEach(list) { row($0) }
                } else if let error = services.stations.error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.error)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(EdgeInsets(top: 0, leading: Self.margin, bottom: 20, trailing: Self.margin))
        }
        .background(Theme.ground)
        .barTitle(LibraryTab.stations.title)
        .task(id: browser.revision) { await load() }
        .pulling { await load() }
    }

    /// A list the server could not answer keeps what it showed.
    private func load() async {
        guard let loaded = await services.stations.list() else { return }
        list = loaded
    }

    private func columns(
        _ name: some View, _ now: some View, _ next: some View, _ later: some View
    ) -> some View {
        HStack(spacing: Self.gap) {
            name.frame(width: Self.name, alignment: .leading)
            now.containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in share(width) * 2 }
            next.containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in share(width) }
            later.containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in share(width) }
        }
    }

    private func share(_ width: CGFloat) -> CGFloat {
        max(0, width - 2 * Self.margin - Self.name - 3 * Self.gap) / 4
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
    }

    private func row(_ station: Station) -> some View {
        let onAir = station.onAir
        let upNext = onAir.upNext
        return columns(
            Button {
                browser.open(.station(station.id))
            } label: {
                HStack(spacing: 12) {
                    StationArt(station: station).frame(width: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        Text(StationText.kind(station.kind)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain),
            Button {
                browser.tune(station, music: services.player, app: app)
            } label: {
                block(highlighted: true) {
                    if let now = onAir.now {
                        Text(StationText.title(now)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(Format.remaining(ms: max(0, Int64(now.endsAt.timeIntervalSinceNow * 1000))))
                            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        if let fraction = StationText.onNowFraction(onAir) { ProgressBar(value: fraction) }
                    } else {
                        Text(StationText.waiting(onAir, kind: station.kind)).font(.system(size: 13))
                            .foregroundStyle(Theme.secondary).lineLimit(2)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StationText.onNowLabel(station)),
            program(upNext.first),
            program(upNext.dropFirst().first)
        )
        .frame(height: 92)
    }

    private func program(_ program: StationProgram?) -> some View {
        block(highlighted: false) {
            if let program {
                Text(StationText.title(program)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(StationText.time(program.startsAt)).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func block(highlighted: Bool, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) { content() }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(highlighted ? Theme.raised : Theme.card, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).stroke(highlighted ? Theme.amber.opacity(0.5) : Theme.hairline)
            }
            .contentShape(.rect)
    }
}
