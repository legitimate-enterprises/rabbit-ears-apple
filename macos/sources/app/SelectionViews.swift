import AppKit
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Select at the end of a library screen's view tabs; gone while selecting, as the bar's Done or Esc ends it.
struct SelectButton: View {
    @Environment(AppModel.self) private var app
    let selection: Selection
    let kind: SelectKind?

    var body: some View {
        if selection.offersSelect(kind, adult: app.isAdult) {
            Button("Select") { selection.begin() }.buttonStyle(LinkButtonStyle()).fixedSize()
        }
    }
}

/// Heads a selectable tile's right-click menu; nothing on any other tile.
struct SelectMenuItem: View {
    @Environment(\.selectTile) private var select
    var divided = true

    var body: some View {
        if let select {
            Button("Select", action: select)
            if divided { Divider() }
        }
    }
}

extension EnvironmentValues {
    /// What the library screen showing selects.
    @Entry var selectKind: SelectKind?
    /// Starts selecting with the tile picked; nil on a tile not offering Select.
    @Entry var selectTile: (@MainActor @Sendable () -> Void)?
}

extension View {
    /// In selection mode a click or ⌘-click toggles the tile and a Shift-click takes the range from the
    /// last; otherwise a ⌘- or Shift-click, or Select in its right-click menu, starts selecting with it.
    func selectable(_ selection: Selection, _ id: UID, in order: [UID]) -> some View {
        modifier(Selectable(selection: selection, id: id, order: order))
    }

    /// `source` reads a paged listing's unread pages for Select all; without one, Select all picks `order`.
    func selectionBar(
        _ selection: Selection, _ kind: SelectKind, order: [UID], source: Selection.Source? = nil
    ) -> some View {
        safeAreaInset(edge: .bottom) {
            if selection.active { SelectionBar(selection: selection, kind: kind, order: order).padding(12) }
        }
        .onAppear { selection.source = source ?? .init(ids: { order }) }
        .onChange(of: order) { selection.source = source ?? .init(ids: { order }) }
        .environment(\.selectKind, kind)
    }
}

private struct Selectable: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.selectKind) private var kind
    let selection: Selection
    let id: UID
    let order: [UID]

    func body(content: Content) -> some View {
        if selection.active {
            let picked = selection.contains(id)
            content
                .opacity(picked ? 1 : 0.7)
                .overlay(alignment: .topLeading) {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18)).foregroundStyle(picked ? Theme.amber : .white)
                        .shadow(radius: 2).padding(6)
                }
                // Over the tile's own button, so a click selects rather than opens.
                .overlay {
                    Color.clear.contentShape(.rect).onTapGesture {
                        if NSEvent.modifierFlags.contains(.shift) {
                            selection.extend(to: id, in: order)
                        } else {
                            selection.toggle(id)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection.toggle(id) }
        } else if selection.offersSelect(kind, adult: app.isAdult) {
            let start = { @MainActor @Sendable [selection, id] in
                selection.begin()
                selection.toggle(id)
            }
            content
                .environment(\.selectTile, start)
                // Only a ⌘- or Shift-click; a plain click still reaches the tile's own button.
                .highPriorityGesture(
                    TapGesture().modifiers(.command).exclusively(before: TapGesture().modifiers(.shift))
                        .onEnded { _ in start() })
        } else {
            content
        }
    }
}

/// The count and each action the selection's kind allows this profile, one request each.
private struct SelectionBar: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(PlaylistsModel.self) private var playlists: PlaylistsModel?
    @Environment(StationsModel.self) private var stations: StationsModel?
    @Environment(Browser.self) private var browser
    let selection: Selection
    let kind: SelectKind
    let order: [UID]

    var body: some View {
        let ids = selection.ordered(order)
        HStack(spacing: 8) {
            Text("\(ids.count) selected").font(.system(size: 13, weight: .semibold)).fixedSize()
            Spacer()
            // Ahead of the spacer, so the actions wrap only once they cannot share one line.
            Flow(spacing: 8) {
                if selection.gathering {
                    ProgressView().controlSize(.small)
                    Text("\(selection.loaded.formatted())").monospacedDigit().foregroundStyle(Theme.secondary)
                        .accessibilityLabel("Loading, \(selection.loaded) so far")
                } else {
                    Button(selection.allPicked ? "Deselect all" : "Select all") { selection.toggleAll() }
                        .keyboardShortcut("a", modifiers: .command)
                }
                Group {
                    if kind.watches {
                        Button("Mark as Watched", systemImage: "circle") { run { await watched(true, ids) } }
                        Button("Mark as Unwatched", systemImage: "circle.fill") { run { await watched(false, ids) } }
                    }
                    if app.isAdult, kind.takesAudience {
                        Menu("For") {
                            ForEach(Audience.allCases, id: \.self) { audience in
                                Button(audience.title) { run { await mark(audience, ids) } }
                            }
                        }
                        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                    }
                    if app.isAdult, let list = kind.playlistKind {
                        if let playlists {
                            Menu("Add to playlist") {
                                ForEach(playlists.editable(list), id: \.id) { playlist in
                                    Button(playlist.name) { run { await playlists.add(ids, to: playlist.id) } }
                                }
                                if !playlists.editable(list).isEmpty { Divider() }
                                Button("New playlist…") {
                                    browser.naming = PlaylistNameRequest(kind: list, itemIds: ids)
                                    selection.end()
                                }
                            }
                            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                        }
                        if let stations, let playlists, !stations.mine(list).isEmpty {
                            Menu("Add to station") {
                                ForEach(stations.mine(list)) { station in
                                    Button(station.name) { run { await playlists.add(ids, to: station.playlistId) } }
                                }
                            }
                            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
                .disabled(ids.isEmpty)
                Button("Done") { selection.end() }.keyboardShortcut(.cancelAction).buttonStyle(PrimaryButtonStyle())
            }
            .layoutPriority(1)
        }
        .buttonStyle(SecondaryButtonStyle())
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.card, in: .rect(cornerRadius: 10))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection")
    }

    private func run(_ action: @escaping () async -> Void) {
        Task {
            await action()
            selection.end()
            browser.revision += 1
        }
    }

    private func watched(_ watched: Bool, _ ids: [UID]) async {
        switch kind {
        case .channel, .video:
            do { try await app.youtubeModel?.setWatched(watched, items: ids) } catch {
                app.live.say(error.localizedDescription)
            }
        default: await catalog.setWatched(watched, for: ids.compactMap(catalog.catalog.item))
        }
    }

    private func mark(_ audience: Audience, _ ids: [UID]) async {
        switch kind {
        case .channel:
            do { try await app.youtubeModel?.setAudience(audience, channels: ids) } catch {
                app.live.say(error.localizedDescription)
            }
        default: await catalog.setAudience(audience, for: ids.compactMap(catalog.catalog.item))
        }
    }
}
