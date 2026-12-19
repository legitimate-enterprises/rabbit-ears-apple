import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Movie, Show, Season or Episode details, by the item's kind. Menu goes back.
struct DetailView: View {
    @Environment(CatalogModel.self) private var model
    let id: Item.ID
    let capabilities: SystemCapabilities

    var body: some View {
        Group {
            if let item = model.catalog.item(id) {
                switch item.kind {
                case .movie, .episode: PlayableDetail(item: item, capabilities: capabilities)
                case .show: ShowDetail(item: item)
                case .season: SeasonDetail(item: item)
                case .unknown: EmptyView()
                }
            } else {
                Text("Not available").font(.system(size: 34)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// A dim line of parts, with an amber marker after them.
struct MetaLine: View {
    let parts: [String]
    var left: String?

    var body: some View {
        HStack(spacing: 22) {
            if !Format.joined(parts).isEmpty { Text(Format.joined(parts)) }
            if let left { Text(left).foregroundStyle(Theme.amber) }
        }
        .font(.system(size: 30))
        .foregroundStyle(Theme.secondary)
    }
}

/// A key in the dim left column, its value beside it.
struct KeyValue<Value: View>: View {
    let key: String
    var keyWidth: CGFloat = 134
    @ViewBuilder var value: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(key).foregroundStyle(Theme.secondary).frame(width: keyWidth, alignment: .leading)
            value.foregroundStyle(Theme.light)
        }
        .font(.system(size: 28))
        .accessibilityElement(children: .combine)
    }
}

extension KeyValue where Value == Text {
    init(key: String, keyWidth: CGFloat = 134, value: String) {
        self.init(key: key, keyWidth: keyWidth) { Text(value) }
    }
}

/// A movie or an episode: the things that play.
struct PlayableDetail: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let item: Item
    @State private var cuts = EditionChoice()
    @State private var verdict: Components.Schemas.Verdict?
    @State private var credits: Credits?
    @State private var related: ItemRelated?
    // The player's source of facts, so details and play send the same groups.
    let capabilities: SystemCapabilities
    @State private var together: WatchTogetherModel?
    @Environment(CollectionsModel.self) private var collections
    @State private var collectionsIn: [MovieCollection] = []
    @FocusState private var playFocused: Bool

    var body: some View {
        let catalog = model.catalog
        let episode = item.kind == .episode
        let resumes = cuts.resumes(catalog.watch[item.id])
        let heading = DetailHeader(
            heading: catalog.heading(item), left: resumes ? catalog.remainingMs(item.id).map(Format.remaining) : nil,
            format: media?.formatLine ?? [])
        let progress = resumes ? catalog.progress(item.id) : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                HStack(alignment: .top, spacing: 56) {
                    ArtBlock(item: item, aspect: episode ? 16 / 9 : 2 / 3, radius: 16).frame(width: episode ? 560 : 400)
                        .overlay(alignment: .bottom) { if let progress { ProgressBar(value: progress) } }
                    VStack(alignment: .leading, spacing: 0) {
                        heading
                        TogetherActions(together: together) {
                            HStack(spacing: 24) { actions(catalog) }.padding(.top, 32).focusSection()
                        }
                        if let overview = item.metadata?.overview {
                            Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(4)
                                .padding(.top, 30)
                        }
                        details.padding(.top, 30)
                        if !collectionsIn.isEmpty { CollectionsLine(collections: collectionsIn).padding(.top, 30) }
                    }
                }
                .headerFocusSection()
                if !episode, let related { RelatedShelves(related: related) }
                if !episode { OccasionShelves(itemId: item.id) }
                if let credits, !episode, !credits.cast.isEmpty { CastRow(credits: credits) }
                if let credits, !credits.crewPeople.isEmpty { CrewRow(credits: credits) }
                NeighborSections(related: related)
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .revealsHeaderOnFocus()
        // Opens on Play, not on the rows below it, which the focus engine would otherwise reach first from the left.
        .defaultFocus($playFocused, true)
        .task(id: item.id) {
            await cuts.load(item.id, from: model)
            credits = await model.credits(item.id)
            if !episode { collectionsIn = await collections.collections(of: item.id) }
        }
        .task(id: item.id) { related = await model.related(item.id) }
        // Another title in this same page shows nothing of the last one's while its own loads.
        .onChange(of: item.id) { related = nil }
        .task(id: item.id) {
            guard let session = app.watchTogether(itemId: item.id) else { return }
            let (catalog, cuts) = (model, cuts)
            session.onStart = { [weak session] ms in
                if let session {
                    browser.play(
                        item, in: catalog.catalog, audioTrackId: cuts.sentAudio(together: true), from: ms,
                        together: session)
                }
            }
            together = session
            await session.run()
        }
        .task(id: "\(item.id) \(capabilities.path)") {
            if let endpoint = app.endpoint {
                verdict = await model.playability(item.id, facts: capabilities.facts(), server: endpoint)?.verdict
            }
        }
    }

    @ViewBuilder
    private func actions(_ catalog: Catalog) -> some View {
        let inProgress = cuts.resumes(catalog.watch[item.id])
        let synced = together?.inSync == true
        // Opening or inside Watch together, which plays the default edition.
        let sharing = together?.current != nil
        Button {
            // Plays for every member; each one's player opens as the shared state turns to playing.
            if synced, let together {
                Task { await together.playTogether() }
            } else {
                browser.play(
                    item, in: catalog, audioTrackId: cuts.sentAudio(together: sharing),
                    edition: cuts.sent(together: sharing), together: together)
            }
        } label: {
            Label(together.playLabel(inProgress ? "Resume" : "Play"), systemImage: "play.fill")
        }
        .buttonStyle(TVButtonStyle(primary: true))
        .focused($playFocused)
        ItemWatchedButton(item: item)
        FavoriteButton(id: item.id)
        let menu = TitleMenu(model: model, app: app, browser: browser, item: item)
        MoreButton(
            menu: menu.menu(inProgress: inProgress && !synced, together: together?.canOpen == true),
            adding: AddTarget(itemIds: [item.id], kind: menu.adding.kind, editionId: cuts.sent(together: false) ?? nil),
            choose: menu.choose
        ) { entry in
            menu.perform(entry, together: together) {
                browser.play(
                    item, in: catalog, audioTrackId: cuts.sentAudio(together: sharing),
                    edition: cuts.sent(together: sharing), from: 0)
            }
        }
        if !sharing {
            EditionMenu(cuts: cuts)
            AudioMenu(cuts: cuts)
        }
    }

    /// The tracks of the chosen edition's first copy.
    private var media: MediaSummary? { cuts.file.map(MediaSummary.init) }

    @ViewBuilder
    private var details: some View {
        let width: CGFloat = item.kind == .episode ? 164 : 134
        VStack(alignment: .leading, spacing: 14) {
            if item.kind == .episode, let cast = credits?.cast, !cast.isEmpty {
                KeyValue(key: "Guest stars", keyWidth: width, value: cast.prefix(3).map(\.name).joined(separator: ", "))
            }
            if let media {
                if !media.subtitles.isEmpty { KeyValue(key: "Subtitles", keyWidth: width, value: media.subtitleLine) }
                if let video = media.videoLine {
                    KeyValue(key: "Video", keyWidth: width) {
                        if let verdict {
                            let label = Text(Format.verdict(verdict)).bold()
                                .foregroundColor(verdict == .directPlay ? Theme.green : Theme.amber)
                            Text("\(video) · \(label) on this device")
                        } else {
                            Text(video)
                        }
                    }
                }
            }
        }
    }
}

/// A show: its seasons, a Resume for the right episode, and the cast.
struct ShowDetail: View {
    @Environment(CatalogModel.self) private var model
    let item: Item
    @State private var credits: Credits?
    @State private var together: WatchTogetherModel?

    var body: some View {
        let catalog = model.catalog
        let play = catalog.playAction(for: item.id)
        let left = (play?.resumes == true ? play?.target : nil).flatMap { target in
            catalog.remainingMs(target.id).map { "\(Format.remaining(ms: $0)) in \(Format.episodeCode(target))" }
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                HStack(alignment: .top, spacing: 56) {
                    ArtBlock(item: item, radius: 16).frame(width: 400)
                    VStack(alignment: .leading, spacing: 0) {
                        DetailHeader(heading: catalog.heading(item), left: left)
                        TogetherActions(together: together) {
                            ContainerControls(item: item, together: together, here: [.show]).padding(.top, 32)
                                .focusSection()
                        }
                        if let overview = item.metadata?.overview {
                            Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(3)
                                .padding(.top, 30)
                        }
                        Text("Seasons").font(.system(size: 34, weight: .bold)).padding(.top, 36)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 28) {
                                ForEach(catalog.children(of: item.id)) { SeasonTile(item: $0, here: [.show]) }
                            }
                            .padding(.vertical, 20)
                        }
                        .scrollClipDisabled()
                        .focusSection()
                    }
                }
                .headerFocusSection()
                if let credits, !credits.cast.isEmpty { CastRow(credits: credits) }
                if let credits, !credits.crewPeople.isEmpty { CrewRow(credits: credits) }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .revealsHeaderOnFocus()
        .task(id: item.id) { credits = await model.credits(item.id) }
        .modifier(ContainerTogether(item: play?.target, together: $together))
    }
}

/// A season: the poster and actions on the left, its episodes down the right.
struct SeasonDetail: View {
    @Environment(CatalogModel.self) private var model
    let item: Item
    @FocusState private var episode: Item.ID?
    @State private var together: WatchTogetherModel?

    var body: some View {
        let catalog = model.catalog
        let play = catalog.playAction(for: item.id)
        let children = catalog.children(of: item.id)
        HStack(alignment: .top, spacing: 56) {
            VStack(spacing: 0) {
                ArtBlock(item: item, radius: 16).frame(width: 280)
                DetailHeader(heading: catalog.heading(item), titleSize: 48, centered: true).padding(.top, 26)
                TogetherActions(together: together) {
                    ContainerControls(item: item, together: together, here: [.season], stacked: true)
                        .padding(.top, 30)
                        .focusSection()
                }
                if let overview = item.metadata?.overview {
                    Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(5)
                        .multilineTextAlignment(.center)
                        .padding(.top, 30)
                }
            }
            .frame(width: 900)
            .padding(.top, 20)
            ScrollView {
                VStack(spacing: 28) {
                    ForEach(children) { EpisodeRow(item: $0, here: [.season]).focused($episode, equals: $0.id) }
                }
                .padding(.vertical, 34)
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
            .focusSection()
            .defaultFocus($episode, play?.target.id)
        }
        .padding(Theme.safeArea)
        .modifier(ContainerTogether(item: play?.target, together: $together))
    }
}

/// A show's or season's controls: Play or Resume with the episode it plays, Shuffle, Watched, Favorite and More.
private struct ContainerControls: View {
    @Environment(CatalogModel.self) private var model
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    let item: Item
    let together: WatchTogetherModel?
    let here: Set<MenuGoTo>
    /// Play and its episode on a line of their own, the rest on the line below.
    var stacked = false

    var body: some View {
        let catalog = model.catalog
        if stacked {
            VStack(spacing: 24) {
                HStack(spacing: 20) { play(catalog) }
                HStack(spacing: 20) { others(catalog) }
            }
        } else {
            HStack(spacing: 20) {
                play(catalog)
                others(catalog)
            }
        }
    }

    @ViewBuilder
    private func play(_ catalog: Catalog) -> some View {
        if let target = catalog.playAction(for: item.id)?.target, let play = catalog.containerPlay(item.id) {
            Button {
                browser.play(target, in: catalog)
            } label: {
                Label(play.label, systemImage: "play.fill")
            }
            .buttonStyle(TVButtonStyle(primary: true))
            PlaySpan(text: play.span)
        }
    }

    @ViewBuilder
    private func others(_ catalog: Catalog) -> some View {
        let menu = TitleMenu(model: model, app: app, browser: browser, item: item)
        ShuffleButton(items: catalog.episodes(under: item.id), browser: browser, app: app, profile: model.profileId)
        ItemWatchedButton(item: item)
        FavoriteButton(id: item.id)
        MoreButton(
            menu: menu.menu(here: here, together: together?.canOpen == true), adding: menu.adding,
            choose: menu.choose
        ) { menu.perform($0, together: together) }
    }
}
