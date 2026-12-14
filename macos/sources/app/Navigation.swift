import AppKit
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

enum Route: Hashable {
    case item(Item.ID)
    case person(Person.ID)
    case album(UID)
    case artist(UID)
    case nowPlaying
    case playlist(UID)
    case collection(UID)
    case occasion(ActiveOccasion)
    case channel(UID)
    case video(UID)
    case station(UID)
    case preferences
}

extension Route {
    /// What a Resume's Details opens: the entry itself, an episode rather than its show.
    init(details entry: Resumable) {
        switch entry {
        case .item(let item): self = .item(item.id)
        case .video(let video): self = .video(video.id)
        }
    }
}

/// What the menu bar's commands reach in the window's browsing.
struct Navigator {
    let browser: Browser
    let show: (SidebarSection) -> Void
    let shows: (SidebarSection) -> Bool
    let search: () -> Void
    let refresh: () -> Void
}

extension FocusedValues {
    @Entry var navigator: Navigator?
}

extension View {
    func navigation(_ navigator: Navigator) -> some View {
        modifier(HistoryGestures(browser: navigator.browser))
            .focusedSceneValue(\.navigator, navigator)
            .sheet(isPresented: Bindable(navigator.browser).showingShortcuts) { ShortcutsSheet() }
    }
}

struct NavigationCommands: Commands {
    @FocusedValue(\.navigator) private var navigator
    /// A player over the window takes no navigation.
    private var browsing: Navigator? {
        navigator.flatMap { $0.browser.playerShown ? nil : $0 }
    }

    var body: some Commands {
        // Search stands in for Find, whose Cmd-F it takes.
        CommandGroup(replacing: .textEditing) {
            Button("Search") { browsing?.search() }.keyboardShortcut("f").disabled(browsing == nil)
        }
        CommandGroup(before: .toolbar) {
            Button("Refresh") { browsing?.refresh() }.keyboardShortcut("r").disabled(browsing == nil)
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { browsing?.browser.history.back() }.keyboardShortcut("[")
                .disabled(browsing?.browser.history.canGoBack != true)
            Button("Forward") { browsing?.browser.history.forward() }.keyboardShortcut("]")
                .disabled(browsing?.browser.history.canGoForward != true)
            Divider()
            ForEach(Array(SidebarSection.numbered.enumerated()), id: \.offset) { index, section in
                Button(section.title) { browsing?.show(section) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(browsing?.shows(section) != true)
            }
        }
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") { navigator?.browser.showingShortcuts = true }.disabled(navigator == nil)
        }
    }
}

/// Mouse buttons 4 and 5 and trackpad swipes go back and forward, and "?"
/// opens the shortcuts sheet, while the window's browsing shows. A local
/// monitor sees each event before any view does, so no view can take it.
struct HistoryGestures: ViewModifier {
    let browser: Browser
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(
                    matching: [.otherMouseDown, .swipe, .scrollWheel, .keyDown]
                ) { event in
                    // Local monitors run on the main thread, with the event.
                    nonisolated(unsafe) let event = event
                    return MainActor.assumeIsolated { handled(event) } ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// Whether the event was taken, so goes no further. A player over the
    /// window has hidden the toolbar and takes no history gestures.
    private func handled(_ event: NSEvent) -> Bool {
        guard !browser.playerShown else { return false }
        if event.type == .keyDown { return asksForShortcuts(event) }
        if let step = HistoryStep(event) {
            browser.history.take(step)
            return true
        }
        if event.type == .scrollWheel { track(event) }
        return false
    }

    /// "?" with no command key, unless it is typed into a text field.
    private func asksForShortcuts(_ event: NSEvent) -> Bool {
        guard event.characters == "?", event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
            !(event.window?.firstResponder is NSText), !browser.showingShortcuts
        else { return false }
        browser.showingShortcuts = true
        return true
    }

    /// Two fingers sideways, as Safari takes them, unless what is under the
    /// pointer scrolls sideways itself, as a strip of tiles does.
    private func track(_ event: NSEvent) {
        guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
            abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 2, !scrollsSideways(under: event)
        else { return }
        let history = browser.history
        event.trackSwipeEvent(
            options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: history.canGoForward ? -1 : 0,
            max: history.canGoBack ? 1 : 0
        ) { amount, phase, _, _ in
            guard phase == .ended else { return }
            MainActor.assumeIsolated {
                if amount > 0 { browser.history.back() } else if amount < 0 { browser.history.forward() }
            }
        }
    }

    private func scrollsSideways(under event: NSEvent) -> Bool {
        guard let content = event.window?.contentView else { return false }
        var view = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let current = view {
            if let scroll = current as? NSScrollView, let document = scroll.documentView,
                document.frame.width > scroll.contentView.bounds.width + 1
            {
                return true
            }
            view = current.superview
        }
        return false
    }
}
