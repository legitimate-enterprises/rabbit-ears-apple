import Foundation
import Observation
import RabbitEarsAPI

/// The banner over every screen that offers the newest open Watch Together
/// this device is not in: "Helga and Jason are in a Watch Together for Dune."
/// with Join and Dismiss.
@MainActor
@Observable
public final class WatchTogetherBanner {
    /// The one the banner shows; nil hides it.
    public private(set) var shown: WatchTogether?
    public private(set) var error: String?
    /// Dismissed on this device until the app quits.
    @ObservationIgnored private var dismissed: Set<UID> = []
    /// Newest first, as the server lists them.
    @ObservationIgnored private var open: [WatchTogether] = []

    public init() {}

    public var text: String? { shown.map(Self.text) }

    /// Each person in it once, whatever number of devices, earliest first.
    public static func people(_ together: WatchTogether) -> [WatchTogetherMember] {
        var seen: Set<UID> = []
        return together.members.filter { seen.insert($0.accountId).inserted }
    }

    public var faces: [PersonFace] { shown.map { Self.people($0).map(\.face) } ?? [] }

    /// "Helga and Jason are in a Watch Together for Dune."
    static func text(_ together: WatchTogether) -> String {
        let names = people(together).map(\.name)
        let verb = names.count == 1 ? "is" : "are"
        return "\(WatchTogetherModel.names(names)) \(verb) in a Watch Together for \(together.title)."
    }

    /// Lists what the active profile finds now.
    public func refresh(_ client: Client) async {
        guard let page = try? await client.listWatchTogethers(query: .init()).ok.body.json else { return }
        open = page.items
        pick()
    }

    public func dismiss() {
        if let shown { dismissed.insert(shown.id) }
        pick()
    }

    /// Joins the one shown; the answer says which title's details to open.
    public func join(_ client: Client) async -> WatchTogether? {
        guard let shown else { return nil }
        do {
            let joined = try await client.joinWatchTogether(path: .init(watchTogetherId: shown.id)).ok.body.json
            open = open.map { $0.id == joined.id ? joined : $0 }
            pick()
            error = nil
            return joined
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
            return nil
        }
    }

    /// Refreshes at once, then on every Watch Together event and resync
    /// while the app is in view.
    func follow(_ live: LiveFeed, client: Client) async {
        let events = live.events()
        live.start(client)
        defer { live.stop() }
        await refresh(client)
        for await batch in events where batch.isEmpty || batch.contains(where: { $0.kind == .watchTogether }) {
            await refresh(client)
        }
    }

    private func pick() {
        shown = open.first { together in
            together.status.isKnown && together.status != .ended && together.kind.isKnown
                && !dismissed.contains(together.id)
                && !together.members.contains { $0.thisDevice == true }
        }
    }
}

extension AppModel {
    /// Keeps the Watch Together banner current while the app is in view.
    public func followWatchTogethers(inView: Bool) async {
        guard inView, let client, activeProfile != nil else { return }
        await togetherBanner.follow(live, client: client)
    }
}
