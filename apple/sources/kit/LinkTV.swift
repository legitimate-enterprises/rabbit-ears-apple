import Foundation
import Observation
import RabbitEarsAPI

public typealias DeviceLinkPreview = Components.Schemas.DeviceLinkPreview

extension Components.Schemas.Platform {
    /// The platform as the server's own pages name it.
    public var name: String {
        switch self {
        case .web: "Web"
        case .ios: "iOS"
        case .macos: "macOS"
        case .tvos: "Apple TV"
        case .android: "Android"
        case .roku: "Roku"
        }
    }
}

/// Link a TV from here, as the web's /link does: the adult enters the code
/// a TV shows, sees which device asked, and links it or turns it away.
@MainActor
@Observable
public final class LinkTVModel {
    public enum State: Equatable {
        /// No whole code yet, or one the server could not answer for.
        case entering
        case found(DeviceLinkPreview)
        case done(title: String, detail: String)
        /// The server takes a code only from the adult who signed in on this device, while their profile is active.
        case needsAdult
    }

    public static let needsAdult =
        "Only the adult who signed in on this device can link a TV. Switch to their profile first."

    public private(set) var code = ""
    public private(set) var state = State.entering
    public private(set) var error: String?
    /// While Link this TV or Cancel is on its way.
    public private(set) var deciding = false
    private let client: Client

    public init(client: Client) { self.client = client }

    /// A code as the TV shows it, `XXXX-XXXX`.
    public var complete: Bool { code.count == 9 }

    /// Takes what is typed as the code: its letters and digits, uppercased,
    /// at most eight, a dash after the fourth. A changed code starts over.
    public func enter(_ typed: String) {
        let kept = String(typed.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
        let next = kept.count > 4 ? "\(kept.prefix(4))-\(kept.dropFirst(4))" : kept
        guard next != code else { return }
        (code, state, error) = (next, .entering, nil)
    }

    /// Asks which device a whole code belongs to, once; each ask the server
    /// cannot answer counts against the adult. An answer for a code edited
    /// since is dropped.
    public func look() async {
        guard complete, state == .entering, error == nil else { return }
        let asked = code
        do {
            let preview = try await client.getDeviceLinkByCode(path: .init(code: asked)).ok.body.json
            guard code == asked else { return }
            state = .found(preview)
        } catch {
            guard code == asked else { return }
            fail(error)
        }
    }

    /// The warning for a device that asked from outside the server's network.
    public var warning: String? {
        guard case .found(let preview) = state, !preview.fromHomeNetwork else { return nil }
        return "This device asked from outside your home network. Link it only if it is a TV you are setting up "
            + "yourself right now."
    }

    /// Link this TV, or Cancel, which turns it away; `adult` is whose household the TV will show.
    public func decide(link: Bool, as adult: String) async {
        guard case .found(let preview) = state, !deciding else { return }
        deciding = true
        defer { deciding = false }
        do {
            if link {
                _ = try await client.approveDeviceLink(path: .init(code: code)).ok
                state = .done(title: "TV linked", detail: "\(preview.deviceName) will sign in to \(adult)'s household.")
            } else {
                _ = try await client.denyDeviceLink(path: .init(code: code)).noContent
                state = .done(title: "Not linked", detail: "\(preview.deviceName) was not signed in.")
            }
            error = nil
        } catch {
            fail(error)
        }
    }

    /// `Asked to sign in 2 minutes ago`.
    public static func asked(_ preview: DeviceLinkPreview, now: Date = .now) -> String {
        let minutes = Int(now.timeIntervalSince(preview.createdAt) / 60)
        let ago =
            minutes < 1
            ? "a moment ago" : minutes < 60 ? "\(count(minutes, "minute")) ago" : "\(count(minutes / 60, "hour")) ago"
        return "Asked to sign in \(ago)"
    }

    /// How long the code has left, to the minute begun.
    public static func expires(_ preview: DeviceLinkPreview, now: Date = .now) -> String {
        let minutes = Int((preview.expiresAt.timeIntervalSince(now) / 60).rounded(.up))
        return minutes <= 0 ? "The code has expired." : "The code expires in \(count(minutes, "minute"))."
    }

    private static func count(_ amount: Int, _ unit: String) -> String {
        "\(amount) \(unit)\(amount == 1 ? "" : "s")"
    }

    private func fail(_ failure: any Error) {
        switch APIError.from(failure)?.status {
        case 403: state = .needsAdult
        case 404:
            error =
                "That code is unknown, has expired or was already used. Check the code on the TV or ask it for a "
                + "new one."
        case 429: error = "Too many tries. Wait a few minutes and try again."
        default: error = AppError.from(failure, unauthorized: .signedOut).localizedDescription
        }
    }
}
