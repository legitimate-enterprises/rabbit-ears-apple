import RabbitEarsAPI
import SwiftUI

public typealias SkipSeconds = Components.Schemas.SkipSeconds

extension Account {
    /// How far a player's skip controls jump, the server's default until it names one.
    public var skipForward: SkipSeconds { skipForwardSeconds ?? .standard }
    public var skipBack: SkipSeconds { skipBackSeconds ?? .standard }
}

extension AppModel {
    /// The active profile's, the default's while none is active.
    public var skipForward: SkipSeconds { activeProfile?.skipForward ?? .standard }
    public var skipBack: SkipSeconds { activeProfile?.skipBack ?? .standard }
}

extension SkipSeconds {
    /// The server's default, until a profile names one.
    public static let standard = Self._10

    public var seconds: Double { Double(rawValue) }
    public var label: String { "\(rawValue) seconds" }

    /// A skip control's name, as its accessibility label.
    public func control(forward: Bool) -> String { "\(forward ? "Forward" : "Back") \(label)" }
}

/// A skip control's arrow with its amount: SF Symbols' numbered arrow
/// where one exists, else the amount drawn over the plain arrow.
public struct SkipGlyph: View {
    /// The amounts SF Symbols numbers both `gobackward.N` and `goforward.N` for.
    static let numbered: Set<SkipSeconds> = [._10, ._30, ._60]

    let amount: SkipSeconds
    let forward: Bool
    let size: CGFloat

    public init(_ amount: SkipSeconds, forward: Bool, size: CGFloat) {
        (self.amount, self.forward, self.size) = (amount, forward, size)
    }

    static func symbol(_ amount: SkipSeconds, forward: Bool) -> (name: String, drawn: String?) {
        let plain = forward ? "goforward" : "gobackward"
        return numbered.contains(amount) ? ("\(plain).\(amount.rawValue)", nil) : (plain, "\(amount.rawValue)")
    }

    public var body: some View {
        let symbol = Self.symbol(amount, forward: forward)
        Image(systemName: symbol.name).font(.system(size: size))
            .overlay {
                if let drawn = symbol.drawn {
                    // Sized and placed to match the numbered symbols' digits inside the arrow's circle.
                    Text(drawn).font(.system(size: size * 0.45, weight: .semibold)).offset(y: size * 0.08)
                }
            }
    }
}

/// A player's skip button, in the 44-point circle its other buttons take.
public struct SkipButton: View {
    let amount: SkipSeconds
    let forward: Bool
    let size: CGFloat
    let action: () -> Void

    public init(_ amount: SkipSeconds, forward: Bool, size: CGFloat, action: @escaping () -> Void) {
        (self.amount, self.forward, self.size, self.action) = (amount, forward, size, action)
    }

    public var body: some View {
        Button(action: action) {
            SkipGlyph(amount, forward: forward, size: size).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(amount.control(forward: forward))
    }
}
