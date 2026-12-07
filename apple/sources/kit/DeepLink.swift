import Foundation
import RabbitEarsAPI
import SwiftUI

/// A `rabbit-ears://item/<itemId>` or `rabbit-ears://play/<itemId>` link,
/// each with an optional `?profile=<profileId>`: the profile it is meant for.
public struct DeepLink: Hashable, Sendable {
    public enum Route: String, Sendable { case item, play }

    public static let scheme = "rabbit-ears"

    public let route: Route
    public let itemId: UID
    public let profileId: UID?

    public init(route: Route, itemId: UID, profileId: UID? = nil) {
        self.route = route
        self.itemId = itemId
        self.profileId = profileId
    }

    /// Nil for anything else, a link with a malformed or repeated profile among them.
    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == Self.scheme, let route = parts.host.flatMap(Route.init(rawValue:)),
            parts.user == nil, parts.port == nil
        else { return nil }
        let path = parts.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard path.count == 1 || (path.count == 2 && path.last == ""),
            let id = path.first.flatMap({ UID($0.lowercased()) })
        else { return nil }
        let profiles = (parts.queryItems ?? []).filter { $0.name == "profile" }
        guard profiles.count <= 1 else { return nil }
        var profileId: UID?
        if let profile = profiles.first {
            guard let id = profile.value.flatMap({ UID($0.lowercased()) }) else { return nil }
            profileId = id
        }
        self.init(route: route, itemId: id, profileId: profileId)
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = route.rawValue
        parts.path = "/\(itemId)"
        parts.queryItems = profileId.map { [URLQueryItem(name: "profile", value: $0.description)] }
        // Every part is a fixed word or a UID, which make a valid URL.
        return parts.url!
    }

    /// The profile to browse as without Who's watching: the one named, when it is here and has no PIN.
    public func profile(in profiles: [Account]) -> Account? {
        guard let profileId else { return nil }
        return profiles.first { $0.id == profileId && !$0.hasPin }
    }

    /// Where the link goes, given the item as the profile's catalog has it:
    /// nil when it does not. The item decides, so Play on a show or season
    /// opens its details.
    public func target(_ item: Item?) -> DeepLinkTarget {
        guard let item, item.id == itemId else { return .unavailable }
        return route == .play && (item.kind == .movie || item.kind == .episode) ? .play(item) : .details(item)
    }
}

public enum DeepLinkTarget: Equatable, Sendable {
    case details(Item)
    case play(Item)
    /// Unknown, on another server or hidden from the profile; nothing of it is shown.
    case unavailable
}

extension AppModel {
    /// Holds a link from outside the app until a profile is browsing, a later
    /// one replacing it. At Who's watching the profile it names is picked
    /// when it has no PIN. Anything not one of ours is ignored.
    public func open(_ url: URL) async {
        guard let link = DeepLink(url) else { return }
        pendingLink = link
        if phase == .choosingProfile, activeProfile == nil { _ = await chooseLinkedProfile() }
    }

    /// False leaves Who's watching to show.
    func chooseLinkedProfile() async -> Bool {
        guard let profile = pendingLink?.profile(in: profiles) else { return false }
        launching.begin(.profile)
        return (try? await choose(profile)) != nil
    }

    /// The held link's target, once `catalog` is the browsing profile's and
    /// loaded; the link is then spent. A link for another profile goes
    /// under this one.
    public func takeLink(_ catalog: CatalogModel) -> DeepLinkTarget? {
        guard let link = pendingLink, phase == .browsing, catalog.loaded, catalog.profileId == activeProfile?.id
        else { return nil }
        pendingLink = nil
        return link.target(catalog.catalog.item(link.itemId))
    }
}

/// Acts on the held link once the browsing profile's catalog has loaded:
/// details through `open`, play as the app's Play does, and for what the
/// profile cannot see a notice that leaves the screen as it is.
private struct LinkFollower: ViewModifier {
    @Environment(AppModel.self) private var app
    let catalog: CatalogModel?
    let browser: any VideoBrowser
    let open: (Item) -> Void

    private struct Cause: Hashable {
        var link: DeepLink?
        var catalog: ObjectIdentifier?
        var revision: Int?
    }

    func body(content: Content) -> some View {
        content.task(
            id: Cause(link: app.pendingLink, catalog: catalog.map(ObjectIdentifier.init), revision: catalog?.revision)
        ) {
            guard let catalog, let target = app.takeLink(catalog) else { return }
            switch target {
            case .details(let item): open(item)
            case .play(let item): browser.play(item, in: catalog.catalog)
            case .unavailable: app.live.say("Not available")
            }
        }
    }
}

extension View {
    public func followingLinks(
        _ catalog: CatalogModel?, browser: any VideoBrowser, open: @escaping (Item) -> Void
    ) -> some View {
        modifier(LinkFollower(catalog: catalog, browser: browser, open: open))
    }
}
