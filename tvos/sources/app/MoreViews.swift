import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// What Add to playlist and Add to station put in one of the profile's playlists or stations of `kind`.
struct AddTarget: Identifiable {
    let id = UUID()
    var itemIds: [UID] = []
    /// A collection, added as one entry of a movies playlist or station.
    var collectionId: UID?
    let kind: PlaylistKind
    /// The edition chosen on details; nil asks the server, which may ask the adult.
    var editionId: UID?
    var station = false

    func into(_ entry: MenuEntry) -> AddTarget {
        var target = self
        target.station = entry == .addToStation
        return target
    }
}

/// The ellipsis at the end of a controls row: the page's More as a list the remote moves through. Absent while
/// the menu is empty. Add to playlist and Add to station open their own list; `perform` takes every other entry.
struct MoreButton: View {
    let menu: [[MenuEntry]]
    let adding: AddTarget
    var choose: (ForChoice) -> Void = { _ in }
    let perform: (MenuEntry) -> Void
    @State private var sheet: Sheet?
    /// What the list chose, run once it has closed, so a player or the next list opens over the page.
    @State private var chosen: Chosen?

    private enum Sheet: Identifiable {
        case more
        case add(AddTarget)

        var id: String {
            switch self {
            case .more: "more"
            case .add(let target): target.id.uuidString
            }
        }
    }

    private enum Chosen {
        case entry(MenuEntry)
        case audience(ForChoice)
    }

    var body: some View {
        if !menu.isEmpty {
            Button {
                sheet = .more
            } label: {
                Image(systemName: "ellipsis").accessibilityLabel("More")
            }
            .buttonStyle(TVButtonStyle())
            .sheet(item: $sheet, onDismiss: run) { shown in
                switch shown {
                case .more:
                    MoreList(menu: menu) {
                        chosen = .audience($0)
                        sheet = nil
                    } perform: {
                        chosen = .entry($0)
                        sheet = nil
                    }
                case .add(let target): AddToList(target: target)
                }
            }
        }
    }

    private func run() {
        guard let chosen else { return }
        self.chosen = nil
        switch chosen {
        case .audience(let choice): choose(choice)
        case .entry(let entry) where entry == .addToPlaylist || entry == .addToStation:
            sheet = .add(adding.into(entry))
        case .entry(let entry): perform(entry)
        }
    }
}

/// A More menu as rows the remote moves through, a divider between sections; For is a heading it never stops
/// on, with its choices beneath and the current one checked.
private struct MoreList: View {
    let menu: [[MenuEntry]]
    let choose: (ForChoice) -> Void
    let perform: (MenuEntry) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(menu.enumerated()), id: \.offset) { index, section in
                    if index > 0 { Divider().padding(.vertical, 18) }
                    ForEach(section, id: \.self) { entry in
                        if case .audience(let audience) = entry {
                            heading(entry)
                            ForEach(audience.choices, id: \.self) { choice in
                                MenuRow(title: choice.title, selected: choice == audience.checked) { choose(choice) }
                                    .padding(.leading, 40)
                            }
                        } else {
                            row(entry)
                        }
                    }
                }
            }
            .padding(.vertical, 40)
            .frame(width: 820)
        }
        .scrollClipDisabled()
    }

    private func heading(_ entry: MenuEntry) -> some View {
        MenuEntryLabel(entry).labelStyle(TVLabelStyle()).font(.system(size: 30, weight: .bold))
            .foregroundStyle(Theme.secondary).padding(.horizontal, 26).padding(.vertical, 14)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ entry: MenuEntry) -> some View {
        Button {
            perform(entry)
        } label: {
            MenuEntryLabel(entry).labelStyle(TVLabelStyle()).font(.system(size: 30, weight: .bold))
                .foregroundStyle(entry.destructive ? Theme.red : Theme.light)
                .padding(.horizontal, 26).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle(radius: 18, scale: 1.02))
    }
}

/// A More menu's sections as a long-press menu's buttons; For draws as its heading and checked choices.
struct MenuButtons: View {
    let menu: [[MenuEntry]]
    let choose: (ForChoice) -> Void
    let perform: (MenuEntry) -> Void

    var body: some View {
        ForEach(Array(menu.enumerated()), id: \.offset) { _, section in
            if case .audience(let audience) = section.first {
                ForSection(audience, choose: choose)
            } else {
                Section {
                    ForEach(section, id: \.self) { entry in
                        Button(role: entry.destructive ? .destructive : nil) {
                            perform(entry)
                        } label: {
                            MenuEntryLabel(entry)
                        }
                    }
                }
            }
        }
    }
}

extension View {
    /// A tile's long-press menu: its own section, then its More's, each entry wired as on its page.
    /// `details` leads it on a tile that plays when chosen, the menu's only way to its details.
    func tileMenu(
        _ menu: [[MenuEntry]], adding: AddTarget, details: (() -> Void)? = nil,
        choose: @escaping (ForChoice) -> Void = { _ in },
        perform: @escaping (MenuEntry) -> Void
    ) -> some View {
        modifier(TileMenu(menu: menu, adding: adding, details: details, choose: choose, perform: perform))
    }
}

private struct TileMenu: ViewModifier {
    let menu: [[MenuEntry]]
    let adding: AddTarget
    let details: (() -> Void)?
    let choose: (ForChoice) -> Void
    let perform: (MenuEntry) -> Void
    @State private var target: AddTarget?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let details { Button("Go to details", systemImage: "info.circle", action: details) }
                MenuButtons(menu: menu, choose: choose) { entry in
                    if entry == .addToPlaylist || entry == .addToStation {
                        target = adding.into(entry)
                    } else {
                        perform(entry)
                    }
                }
            }
            .sheet(item: $target) { AddToList(target: $0) }
    }
}

/// Add to playlist or Add to station: the profile's playlists or stations that take the kind.
struct AddToList: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(StationsModel.self) private var stations
    @Environment(\.dismiss) private var dismiss
    let target: AddTarget
    @State private var naming = false
    @State private var name = ""
    @State private var rescheduling: Station?
    /// The station being added to, asked to reschedule once a Which edition? answer adds.
    @State private var addingTo: Station?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text(target.station ? "Add to station" : "Add to playlist").font(.system(size: 48, weight: .bold))
                    .padding(.horizontal, 26).padding(.bottom, 24)
                if target.station {
                    let mine = stations.mine(target.kind)
                    if mine.isEmpty {
                        Text("No stations yet.").font(.system(size: 30)).foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 26)
                    }
                    ForEach(mine) { station in
                        MenuRow(
                            title: station.name, detail: StationText.visibility(station.visibility), selected: false
                        ) {
                            Task {
                                addingTo = station
                                if await add(to: station.playlistId) { rescheduling = station }
                            }
                        }
                    }
                } else {
                    MenuRow(title: "New playlist", selected: false) { naming = true }
                    ForEach(playlists.editable(target.kind), id: \.id) { playlist in
                        MenuRow(title: playlist.name, detail: PlaylistText.summary(playlist), selected: false) {
                            Task { if await add(to: playlist.id) { dismiss() } }
                        }
                    }
                }
                if let error = playlists.error ?? (target.station ? stations.error : nil) {
                    Text(error).font(.system(size: 28)).foregroundStyle(Theme.red).padding(.horizontal, 26)
                        .padding(.top, 20)
                }
            }
            .padding(.vertical, 40)
            .frame(width: 900, alignment: .leading)
        }
        .scrollClipDisabled()
        .task { if target.station { await stations.loadMine() } }
        .alert("New playlist", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Create") {
                let chosen = name
                name = ""
                Task {
                    if let playlist = await playlists.create(name: chosen, kind: target.kind),
                        await add(to: playlist.id)
                    {
                        dismiss()
                    }
                }
            }
        }
        .alert(
            StationText.rescheduleQuestion,
            isPresented: Binding(get: { rescheduling != nil }, set: { if !$0 { rescheduling = nil } }),
            presenting: rescheduling
        ) { station in
            Button("Now") {
                Task {
                    _ = await stations.reschedule(station.id)
                    dismiss()
                }
            }
            Button("Later", role: .cancel) { dismiss() }
        } message: { _ in
            Text(StationText.rescheduleAnswers)
        }
        .confirmationDialog(
            "Which edition?",
            isPresented: Binding(
                get: { playlists.editionQuestion != nil }, set: { if !$0 { playlists.editionQuestion = nil } }),
            titleVisibility: .visible, presenting: playlists.editionQuestion
        ) { question in
            ForEach(question.editions, id: \.id) { edition in
                Button(Editions.label(edition)) {
                    Task {
                        guard await playlists.answer(question, with: edition) else { return }
                        if let addingTo { rescheduling = addingTo } else { dismiss() }
                    }
                }
            }
        }
    }

    /// Whether everything went in; a title of several editions without one chosen stops here for the question.
    private func add(to playlistId: UID) async -> Bool {
        if target.itemIds.count > 1 { return await playlists.add(target.itemIds, to: playlistId) }
        for id in target.itemIds {
            guard await playlists.add(id, to: playlistId, edition: target.editionId) else { return false }
        }
        if let collection = target.collectionId {
            guard await playlists.add(collection: collection, to: playlistId) else { return false }
        }
        return true
    }
}

/// The item a container's Play plays, beside its button on one line: `S4 E7 · Title` or `4 of 27 · Title`.
struct PlaySpan: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text).font(.system(size: 28)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.tail)
                .layoutPriority(-1)
        }
    }
}

/// Shuffle on a container's row: an icon in secondary gray; absent when nothing in it plays.
struct ShuffleButton: View {
    var enabled = true
    let action: () -> Void

    var body: some View {
        if enabled {
            Button(action: action) { Mark() }.buttonStyle(TVButtonStyle())
        }
    }

    /// Gray, except under focus, where FocusLift's dark text reads on its light fill.
    private struct Mark: View {
        @Environment(\.isFocused) private var focused
        var body: some View {
            let label = Image(systemName: "shuffle").accessibilityLabel("Shuffle")
            if focused { label } else { label.foregroundStyle(Theme.secondary) }
        }
    }
}

extension ShuffleButton {
    /// A Shuffle of titles, played as `VideoBrowser.shuffle` plays them.
    init(items: [Item], browser: Browser, app: AppModel, profile: UID) {
        self.init(enabled: items.contains(where: VideoQueue.shuffles)) {
            browser.shuffle(items, downloads: app.downloads, profile: profile)
        }
    }
}

/// Watch together on what a container's Play plays: its session runs while the page shows `item`, and its start
/// plays that title alone.
struct ContainerTogether: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let item: Item?
    @Binding var together: WatchTogetherModel?

    func body(content: Content) -> some View {
        content.task(id: item?.id) {
            together = nil
            guard let item, let session = app.watchTogether(itemId: item.id) else { return }
            let (catalog, browser) = (catalog, browser)
            session.onStart = { [weak session] ms in
                if let session { browser.play(item, in: catalog.catalog, from: ms, together: session) }
            }
            together = session
            await session.run()
        }
    }
}
