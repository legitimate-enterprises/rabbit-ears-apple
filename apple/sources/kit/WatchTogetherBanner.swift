import Foundation
import Observation
import RabbitEarsAPI

/// The banner over every screen that offers the newest open Watch Together
/// this device is not in: "Helga started a Watch Together for Dune. Jason
/// joined." with Join and Dismiss.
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

    /// "Helga started a Watch Together for Dune. Jason joined." while its opener is in it, else
    /// "Jason and Helga are in a Watch Together for Dune."
    static func text(_ together: WatchTogether) -> String {
        let opener = together.members.first { $0.accountId == together.createdBy }
        // One name per person, whatever number of devices they are on.
        var seen: Set<UID> = []
        let rest = together.members.filter { $0.accountId != opener?.accountId && seen.insert($0.accountId).inserted }
            .map(\.name)
        guard let opener else {
            let who = rest.isEmpty ? "Someone" : WatchTogetherModel.names(rest)
            return "\(who) \(rest.count == 1 ? "is" : "are") in a Watch Together for \(together.title)."
        }
        let started = "\(opener.name) started a Watch Together for \(together.title)."
        return rest.isEmpty ? started : "\(started) \(WatchTogetherModel.names(rest)) joined."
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
            together.status != .ended && !dismissed.contains(together.id)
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
