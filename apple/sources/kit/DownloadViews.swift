import RabbitEarsAPI
import SwiftUI

/// A More menu's Download, as a choice of quality with the profile's
/// default first, or Remove download once the profile asked for it. Absent
/// without a downloads store, as on Apple TV.
public struct DownloadMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(DownloadPrompt.self) private var prompt: DownloadPrompt?
    let target: DownloadTarget

    public init(_ target: DownloadTarget) { self.target = target }

    public var body: some View {
        if let store = app.downloads, let profile = app.activeProfile?.id {
            if store.request(target, profile: profile) != nil {
                Button("Remove download", systemImage: "xmark.circle") { store.remove(target, profile: profile) }
            } else {
                Menu("Download", systemImage: "arrow.down.circle") {
                    let preferred = store.settings(profile).quality
                    ForEach(DownloadQuality.choices(music: target.music, preferred: preferred), id: \.self) { quality in
                        Button(quality.label) { prompt?.ask(target, quality: quality, store: store, profile: profile) }
                    }
                }
                .needsServer(.download)
            }
        }
    }
}

/// A status mark on artwork, or after a name in a row without artwork.
public enum StatusMark: CaseIterable, Sendable {
    /// A title, or a container's own request, on this device for the active profile.
    case downloaded
    case shared
    case smart

    /// The marks that apply, outward from the artwork's bottom trailing
    /// corner in this fixed order, none leaving a gap.
    public static func outward(
        downloaded: Bool = false, shared: Bool = false, smart: Bool = false
    ) -> [StatusMark] {
        allCases.filter {
            switch $0 {
            case .downloaded: downloaded
            case .shared: shared
            case .smart: smart
            }
        }
    }

    public var symbol: String {
        switch self {
        case .downloaded: "arrow.down.circle.fill"
        case .shared: "person.2.fill"
        case .smart: "sparkles"
        }
    }

    /// Also the hover text and the accessibility label. `resolution` is a download's, when it has one.
    public func label(resolution: String? = nil) -> String {
        switch self {
        case .downloaded: resolution.map { "Downloaded (\($0))" } ?? "Downloaded"
        case .shared: "Shared"
        case .smart: "Smart Playlist"
        }
    }

    public var label: String { label() }
}

/// The status marks that apply, in one row on an artwork's bottom edge
/// stacking from its trailing corner in `StatusMark.outward`'s order, or
/// small after a name in a row.
public struct StatusBadges: View {
    @Environment(AppModel.self) private var app
    let id: UID?
    let scope: DownloadTarget.Scope
    let overBar: Bool
    let shared: Bool
    let smart: Bool
    let inline: Bool

    /// A nil `id` is never downloaded, as a station's. `overBar` lifts the row
    /// clear of a progress bar inset along the artwork's bottom; `inline`
    /// draws the marks for a row of text.
    public init(
        id: UID?, scope: DownloadTarget.Scope = .item, overBar: Bool = false, shared: Bool = false,
        smart: Bool = false, inline: Bool = false
    ) {
        self.id = id
        self.scope = scope
        self.overBar = overBar
        self.shared = shared
        self.smart = smart
        self.inline = inline
    }

    public var body: some View {
        let marks = StatusMark.outward(downloaded: downloaded, shared: shared, smart: smart)
        if !marks.isEmpty {
            let resolution = downloadedResolution
            // A row's last view sits at its trailing end, in either layout direction.
            HStack(spacing: 4) { ForEach(marks.reversed(), id: \.self) { mark($0, resolution) } }
                .padding(inline ? 0 : 5)
                .padding(.bottom, overBar && !inline ? 6 : 0)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(marks.map { $0.label(resolution: resolution) }.joined(separator: ", "))
        }
    }

    /// A title's own copy is named by its quality; a container's, of many titles, by none.
    private var downloadedResolution: String? {
        guard scope == .item, let id, let store = app.downloads, let profile = app.activeProfile?.id else { return nil }
        return store.onDevice(id, profile: profile)?.quality.resolution
    }

    private var downloaded: Bool {
        guard let id, let store = app.downloads, let profile = app.activeProfile?.id else { return false }
        return store.badged(id, scope: scope, profile: profile)
    }

    @ViewBuilder private func mark(_ mark: StatusMark, _ resolution: String?) -> some View {
        let image = Image(systemName: mark.symbol)
        #if os(tvOS)
            markImage(mark, image)
        #else
            markImage(mark, image).help(mark.label(resolution: resolution))
        #endif
    }

    @ViewBuilder private func markImage(_ mark: StatusMark, _ image: Image) -> some View {
        if inline {
            image.font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        } else if mark == .downloaded {
            image.font(.system(size: 14, weight: .semibold)).foregroundStyle(.tint)
                .background(Circle().fill(.black.opacity(0.6)))
                .frame(width: 17, height: 17)
        } else {
            image.font(.system(size: 9, weight: .semibold)).foregroundStyle(.tint)
                .frame(width: 17, height: 17)
                .background(Circle().fill(.black.opacity(0.6)))
        }
    }
}

extension View {
    /// Grays out an action while it is certain to fail offline, and says why.
    public func needsServer(_ action: ServerAction, _ id: UID? = nil) -> some View {
        modifier(NeedsServer(action: action, id: id))
    }

    /// Fades a title's tile while offline when nothing of it plays from this
    /// device; it still opens, as its details read from the replica.
    public func dimmedOffline(_ id: UID) -> some View { modifier(DimmedOffline(id: id)) }

    /// Hosts what Download asks: This is a lot for a big request, and why one could not start.
    public func downloadPrompt(_ prompt: DownloadPrompt, store: DownloadStore?) -> some View {
        self
            .alert(
                "This is a lot",
                isPresented: Binding(get: { prompt.asking != nil }, set: { if !$0 { prompt.asking = nil } }),
                presenting: prompt.asking
            ) { plan in
                Button("Download") { store?.keep(plan) }
                Button("Download, don't ask again") { store?.keep(plan, dontAskAgain: true) }
                Button("Cancel", role: .cancel) {}
            } message: { plan in
                Text(DownloadPrompt.message(plan))
            }
            .alert(
                "Can't download",
                isPresented: Binding(get: { prompt.error != nil }, set: { if !$0 { prompt.error = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(prompt.error ?? "")
            }
            .environment(prompt)
    }
}

private struct NeedsServer: ViewModifier {
    @Environment(AppModel.self) private var app
    let action: ServerAction
    let id: UID?

    func body(content: Content) -> some View {
        let blocked = app.needsServer(action, id)
        content.disabled(blocked)
            .help(blocked ? "Needs the server" : "")
            .accessibilityHint(blocked ? "Needs the server" : "")
    }
}

private struct DimmedOffline: ViewModifier {
    @Environment(AppModel.self) private var app
    let id: UID

    func body(content: Content) -> some View {
        let dim =
            if let store = app.downloads, store.offline, let profile = app.activeProfile?.id {
                !store.isPlayable(id, profile: profile)
            } else {
                false
            }
        content.opacity(dim ? 0.35 : 1).saturation(dim ? 0 : 1)
    }
}
