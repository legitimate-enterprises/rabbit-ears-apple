import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Each app's sizes and the two colors that differ; the rest is the canvas palette.
private struct SplashLook {
    var glyph: CGFloat
    var title: CGFloat
    var titleTop: CGFloat
    var serverTop: CGFloat
    var belowTop: CGFloat
    var belowHeight: CGFloat
    var inset: CGFloat
    var serverSpacing: CGFloat
    var lock: CGFloat
    var server: CGFloat
    var heldSpacing: CGFloat
    var heldFont: Font
    var slot: CGFloat
    var rowSpacing: CGFloat
    var label: CGFloat
    var listWidth: CGFloat
    var check: CGFloat
    var mark: CGFloat
    var line: CGFloat
    var primary: Color
    var ring: Color

    #if os(tvOS)
        static let current = SplashLook(
            glyph: 150, title: 56, titleTop: 36, serverTop: 12, belowTop: 36, belowHeight: 320, inset: 0,
            serverSpacing: 12, lock: 24, server: 30, heldSpacing: 40, heldFont: .system(size: 30), slot: 56,
            rowSpacing: 20, label: 30, listWidth: 440, check: 16, mark: 32, line: 3, primary: Color(hex: Palette.light),
            ring: .white.opacity(0.12))
    #elseif os(macOS)
        static let current = SplashLook(
            glyph: 64, title: 20, titleTop: 14, serverTop: 5, belowTop: 14, belowHeight: 140, inset: 32,
            serverSpacing: 5, lock: 9, server: 12, heldSpacing: 14, heldFont: .system(size: 13), slot: 24,
            rowSpacing: 9, label: 12.5, listWidth: 186, check: 7, mark: 14, line: 1.5, primary: Color(hex: 0xE8E8ED),
            ring: .white.opacity(0.14))
    #else
        static let current = SplashLook(
            glyph: 104, title: 26, titleTop: 18, serverTop: 6, belowTop: 14, belowHeight: 170, inset: 32,
            serverSpacing: 6, lock: 11, server: 13, heldSpacing: 16, heldFont: .subheadline, slot: 28,
            rowSpacing: 10, label: 13.5, listWidth: 200, check: 8, mark: 16, line: 1.5,
            primary: Color(hex: Palette.light), ring: .white.opacity(0.14))
    #endif
}

private let look = SplashLook.current
private let ground = Color(hex: Palette.ground)
private let amber = Color(hex: Palette.amber)
private let secondary = Color(hex: Palette.secondary)

/// Covers a launch, and each start of browsing after it, until the screen
/// beneath is ready: the brand, the server it opens, and the work under way.
/// `glyph` draws the app's mark at a size; `actions` are the held launch's
/// Try Again and Sign out, in the app's own button styles.
public struct LaunchSplash<Glyph: View, Actions: View>: View {
    @Environment(AppModel.self) private var model
    @State private var arrived = false
    let glyph: (CGFloat) -> Glyph
    let actions: Actions

    public init(glyph: @escaping (CGFloat) -> Glyph, @ViewBuilder actions: () -> Actions) {
        self.glyph = glyph
        self.actions = actions()
    }

    public var body: some View {
        let steps = model.launching.steps
        VStack(spacing: 0) {
            Spacer()
            glyph(look.glyph)
            Text(AppModel.productName).font(.system(size: look.title, weight: .bold)).foregroundStyle(look.primary)
                .padding(.top, look.titleTop)
            server.padding(.top, look.serverTop).opacity(steps.rows.isEmpty ? 0 : 1)
            Group {
                if model.libraryUpdate == .unreachable {
                    held
                } else {
                    #if os(tvOS)
                        // Holds the remote's focus while the splash covers: a control is focused only by
                        // appearing or by taking over from one that goes, never by being enabled.
                        LaunchList(steps: steps).focusable().focusEffectDisabled()
                    #else
                        LaunchList(steps: steps)
                    #endif
                }
            }
            .padding(.top, look.belowTop)
            // The brand stays where it is whichever shows beneath it.
            .frame(height: look.belowHeight, alignment: .top)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, look.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(arrived ? 1 : 0)
        .scaleEffect(arrived ? 1 : 0.97)
        #if os(macOS)
            .background(ground)
        #else
            .background(ground.ignoresSafeArea())
        #endif
        .animation(.easeOut(duration: LaunchPace.fadeIn), value: steps.rows.isEmpty)
        .onAppear {
            withAnimation(.easeOut(duration: LaunchPace.fadeIn)) {
                arrived = true
            } completion: {
                model.launching.introduce()
            }
        }
        .accessibilityElement(children: model.libraryUpdate == .unreachable ? .contain : .ignore)
        .accessibilityLabel(steps.rows.dropFirst(steps.ticked).first?.stage.label ?? AppModel.productName)
    }

    /// A server that has never said its name shows by its address.
    private var server: some View {
        let name = model.serverName == AppModel.productName ? model.lastServer : model.serverName
        return HStack(spacing: look.serverSpacing) {
            Image(systemName: model.serverEncrypted ? "lock.fill" : "lock.open.fill").font(.system(size: look.lock))
                .foregroundStyle(Color(hex: model.serverEncrypted ? Palette.green : Palette.red))
            Text(name).font(.system(size: look.server)).foregroundStyle(secondary).lineLimit(1)
                .contentTransition(.opacity)
        }
        .animation(.easeInOut(duration: LaunchPace.rename), value: name)
    }

    private var held: some View {
        VStack(spacing: look.heldSpacing) {
            Text("Your library needs an update, and the server can’t be reached.")
                .font(look.heldFont).foregroundStyle(secondary).multilineTextAlignment(.center)
            actions
        }
    }
}

/// Three slots over the launch's rows: the last one done, the current one
/// and the next. The rows slide up a slot as each is ticked.
private struct LaunchList: View {
    let steps: LaunchSteps

    var body: some View {
        // The last row stays in the middle slot, ticked, until the splash lifts.
        let current = min(steps.ticked, steps.rows.count - 1)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: look.rowSpacing) {
                    LaunchMark(spinning: index == current && index >= steps.ticked, done: index < steps.ticked)
                    Text(row.stage.label).font(.system(size: look.label)).foregroundStyle(look.primary).lineLimit(1)
                }
                .frame(height: look.slot)
                .opacity(index == current ? 1 : index == current - 1 ? 0.5 : index == current + 1 ? 0.4 : 0)
                .transition(.opacity)
            }
        }
        .offset(y: look.slot * CGFloat(1 - current))
        // As wide as the longest label, so a row coming or going moves none sideways.
        .frame(width: look.listWidth, height: look.slot * 3, alignment: .topLeading)
        .clipped()
        .animation(.easeInOut(duration: LaunchPace.slide), value: steps)
    }
}

/// A step's mark: a ring, a spinner over it while under way, a tick once done. Watch Together's waiting list
/// marks each device with it too.
public struct LaunchMark: View {
    let spinning: Bool
    let done: Bool

    public init(spinning: Bool, done: Bool) {
        self.spinning = spinning
        self.done = done
    }

    public var body: some View {
        ZStack {
            Circle().stroke(look.ring, lineWidth: look.line)
            LaunchSpinner().opacity(spinning ? 1 : 0)
            Circle().fill(amber)
                .overlay {
                    Image(systemName: "checkmark").font(.system(size: look.check, weight: .heavy))
                        .foregroundStyle(ground)
                }
                .opacity(done ? 1 : 0)
        }
        .frame(width: look.mark, height: look.mark)
    }
}

#if os(macOS)
    /// The current row's half ring. Core Animation turns it, so it goes on
    /// turning while the main actor is busy making the screen beneath.
    struct LaunchSpinner: NSViewRepresentable {
        func makeNSView(context: Context) -> Arc { Arc() }
        func updateNSView(_ view: Arc, context: Context) {}

        final class Arc: NSView {
            private let arc = CAShapeLayer()

            override func layout() {
                super.layout()
                arc.frame = bounds
                let path = CGMutablePath()
                path.addArc(
                    center: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2, startAngle: 0,
                    endAngle: .pi, clockwise: false)
                arc.path = path
            }

            // The system drops a layer's animations when it leaves a window.
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard window != nil else { return }
                if arc.superlayer == nil {
                    wantsLayer = true
                    arc.fillColor = nil
                    arc.strokeColor = NSColor(amber).cgColor
                    arc.lineWidth = look.line
                    arc.lineCap = .round
                    layer?.addSublayer(arc)
                }
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                // Clockwise: AppKit's layers are not flipped.
                turn.toValue = -2 * Double.pi
                turn.duration = 0.8
                turn.repeatCount = .infinity
                arc.add(turn, forKey: "turn")
            }
        }
    }
#else
    /// The current row's half ring. Core Animation turns it, so it goes on
    /// turning while the main actor is busy making the screen beneath.
    struct LaunchSpinner: UIViewRepresentable {
        func makeUIView(context: Context) -> Arc { Arc() }
        func updateUIView(_ view: Arc, context: Context) {}

        final class Arc: UIView {
            private let arc = CAShapeLayer()

            override func layoutSubviews() {
                super.layoutSubviews()
                arc.frame = bounds
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                arc.path =
                    UIBezierPath(
                        arcCenter: center, radius: bounds.width / 2, startAngle: 0, endAngle: .pi, clockwise: true
                    ).cgPath
            }

            // The system drops a layer's animations when it leaves a window.
            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard window != nil else { return }
                if arc.superlayer == nil {
                    arc.fillColor = nil
                    arc.strokeColor = UIColor(amber).cgColor
                    arc.lineWidth = look.line
                    arc.lineCap = .round
                    layer.addSublayer(arc)
                }
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.toValue = 2 * Double.pi
                turn.duration = 0.8
                turn.repeatCount = .infinity
                arc.add(turn, forKey: "turn")
            }
        }
    }
#endif

/// Says the catalog's part of a launch to its splash.
private struct LaunchReports: ViewModifier {
    @Environment(AppModel.self) private var model
    let catalog: CatalogModel?

    func body(content: Content) -> some View {
        content
            .onChange(of: catalog.map(ObjectIdentifier.init), initial: true) {
                guard catalog != nil, let replica = model.sync?.replica else { return }
                // With no replica the catalog's read waits on the first snapshot.
                model.launching.begin(replica.isEmpty ? .downloading : .loading)
            }
            .onChange(of: catalog?.loaded == true) { _, loaded in
                guard loaded, let catalog else { return }
                model.launching.begin(.loading)
                model.launching.begin(.home)
                // Home does not show in place of this, so nothing will say it is ready.
                if catalog.error != nil, catalog.catalog.items.isEmpty { model.launching.handOff() }
            }
    }
}

extension View {
    public func launchReports(_ catalog: CatalogModel?) -> some View { modifier(LaunchReports(catalog: catalog)) }
}
