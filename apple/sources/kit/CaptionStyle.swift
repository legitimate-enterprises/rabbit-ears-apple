import CoreText
import MediaAccessibility
import SwiftUI

/// How subtitle cues are drawn: the user's system caption appearance
/// (Accessibility > Subtitles & Captioning), each opacity folded into its
/// color.
struct CaptionStyle {
    var foreground: CGColor
    /// Behind each line of text.
    var background: CGColor
    /// Behind the whole cue.
    var window: CGColor
    var windowRadius: CGFloat
    var font: CTFontDescriptor
    /// Of the platform's cue size; 1 is the system's default.
    var scale: CGFloat
    var edge: MACaptionAppearanceTextEdgeStyle

    /// MediaAccessibility's values for the user domain.
    struct Reading {
        var foreground: CGColor
        var foregroundOpacity: CGFloat
        var background: CGColor
        var backgroundOpacity: CGFloat
        var window: CGColor
        var windowOpacity: CGFloat
        var windowRadius: CGFloat
        var font: CTFontDescriptor
        var relativeSize: CGFloat
        var edge: MACaptionAppearanceTextEdgeStyle

        /// Each value's behavior is not consulted: `useValue` and
        /// `useContentIfAvailable` both mean the user's value here, because
        /// cues reach the renderer with their markup and settings stripped
        /// and so never carry a style of their own.
        static func system() -> Self {
            var behavior = MACaptionAppearanceBehavior.useValue
            return Self(
                foreground: MACaptionAppearanceCopyForegroundColor(.user, &behavior).takeRetainedValue(),
                foregroundOpacity: MACaptionAppearanceGetForegroundOpacity(.user, &behavior),
                background: MACaptionAppearanceCopyBackgroundColor(.user, &behavior).takeRetainedValue(),
                backgroundOpacity: MACaptionAppearanceGetBackgroundOpacity(.user, &behavior),
                window: MACaptionAppearanceCopyWindowColor(.user, &behavior).takeRetainedValue(),
                windowOpacity: MACaptionAppearanceGetWindowOpacity(.user, &behavior),
                windowRadius: MACaptionAppearanceGetWindowRoundedCornerRadius(.user, &behavior),
                font: MACaptionAppearanceCopyFontDescriptorForStyle(.user, &behavior, .default).takeRetainedValue(),
                relativeSize: MACaptionAppearanceGetRelativeCharacterSize(.user, &behavior),
                edge: MACaptionAppearanceGetTextEdgeStyle(.user, &behavior))
        }
    }

    init(_ reading: Reading) {
        foreground = reading.foreground.copy(alpha: reading.foregroundOpacity) ?? reading.foreground
        background = reading.background.copy(alpha: reading.backgroundOpacity) ?? reading.background
        window = reading.window.copy(alpha: reading.windowOpacity) ?? reading.window
        windowRadius = reading.windowRadius
        font = reading.font
        scale = reading.relativeSize
        edge = reading.edge == .undefined ? .none : reading.edge
    }

    func font(size: CGFloat) -> CTFont { CTFontCreateWithFontDescriptor(font, size * scale, nil) }
}

/// The system caption style, read again whenever the user changes it.
@MainActor
@Observable
final class CaptionAppearance {
    static let shared = CaptionAppearance()
    static let changed = Notification.Name(kMACaptionAppearanceSettingsChangedNotification as String)

    private(set) var style: CaptionStyle
    @ObservationIgnored private let read: () -> CaptionStyle.Reading
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init(
        center: NotificationCenter = .default, read: @escaping () -> CaptionStyle.Reading = CaptionStyle.Reading.system
    ) {
        self.read = read
        style = CaptionStyle(read())
        observer = center.addObserver(forName: Self.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    private func reload() { style = CaptionStyle(read()) }
}

/// A subtitle cue in the user's system caption style. `size` is its point
/// size at the system's default character size.
public struct CaptionText: View {
    let text: String
    let size: CGFloat

    public init(_ text: String, size: CGFloat) {
        self.text = text
        self.size = size
    }

    public var body: some View {
        let style = CaptionAppearance.shared.style
        var lines = AttributedString(text)
        lines.backgroundColor = Color(cgColor: style.background)
        // The line backgrounds sit under clear glyphs, so an edge shadows only the visible glyphs.
        return Text(lines).foregroundStyle(.clear)
            .overlay {
                Text(text).foregroundStyle(Color(cgColor: style.foreground))
                    .edged(style.edge, by: size * style.scale / 18)
            }
            .font(Font(style.font(size: size))).multilineTextAlignment(.center)
            .padding(.horizontal, size / 2).padding(.vertical, size / 5)
            .background(Color(cgColor: style.window), in: .rect(cornerRadius: style.windowRadius))
    }
}

extension View {
    @ViewBuilder
    fileprivate func edged(_ edge: MACaptionAppearanceTextEdgeStyle, by step: CGFloat) -> some View {
        switch edge {
        case .raised: shadow(color: .black, radius: 0, x: step, y: step)
        case .depressed: shadow(color: .black, radius: 0, x: -step, y: -step)
        case .uniform:
            shadow(color: .black, radius: 0, x: step, y: 0).shadow(color: .black, radius: 0, x: -step, y: 0)
                .shadow(color: .black, radius: 0, x: 0, y: step).shadow(color: .black, radius: 0, x: 0, y: -step)
        case .dropShadow: shadow(color: .black.opacity(0.8), radius: step * 2, x: step, y: step)
        default: self
        }
    }
}
