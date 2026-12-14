import Foundation
import Observation

/// The Google Cast SDK, as the Cast button reaches it.
@MainActor
public protocol CastSDK: AnyObject {
    /// Initializes the SDK for `appID`, which starts discovery; false when it refuses the ID.
    func start(appID: String) -> Bool
    /// Opens the SDK's device picker.
    func showPicker()
}

/// Casting's switch: nothing reaches the SDK, and so the SDK reaches no
/// network, until the person presses Cast; without a registered app ID not even then.
@MainActor
@Observable
public final class CastLauncher {
    /// The registered app ID; nil while it is the placeholder or unset.
    public let appID: String?
    public private(set) var started = false
    @ObservationIgnored private let sdk: any CastSDK

    public init(appID: String, sdk: any CastSDK) {
        self.appID = appID.isEmpty || appID == "REPLACE_ME" ? nil : appID
        self.sdk = sdk
    }

    /// The Cast button shows.
    public var configured: Bool { appID != nil }

    /// The Cast button's press: the first starts the SDK, and each opens the picker.
    public func press() {
        guard let appID else { return }
        if !started { started = sdk.start(appID: appID) }
        if started { sdk.showPicker() }
    }
}
