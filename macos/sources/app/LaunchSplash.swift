import AppKit
import RabbitEarsKit
import SwiftUI

/// Covers a launch, and each start of browsing after it, until the screen
/// beneath is ready: the brand, the server it opens, and the work under way.
struct LaunchSplash: View {
    @Environment(AppModel.self) private var model
    @State private var arrived = false

    var body: some View {
        let steps = model.launching.steps
        VStack(spacing: 0) {
            Spacer()
            StationGlyph(size: 64)
            Text(AppModel.productName).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.primary)
                .padding(.top, 14)
            server.padding(.top, 5).opacity(steps.rows.isEmpty ? 0 : 1)
            Group {
                if model.libraryUpdate == .unreachable { held } else { LaunchList(steps: steps) }
            }
            .padding(.top, 14)
            // The brand stays where it is whichever shows beneath it.
            .frame(height: 140, alignment: .top)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(arrived ? 1 : 0)
        .scaleEffect(arrived ? 1 : 0.97)
        .background(Theme.ground)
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
        return HStack(spacing: 5) {
            Image(systemName: model.serverEncrypted ? "lock.fill" : "lock.open.fill").font(.system(size: 9))
                .foregroundStyle(model.serverEncrypted ? Theme.green : Theme.red)
            Text(name).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                .contentTransition(.opacity)
        }
        .animation(.easeInOut(duration: LaunchPace.rename), value: name)
    }

    private var held: some View {
        VStack(spacing: 14) {
            Text("Your library needs an update, and the server can't be reached.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            Button("Try again") { Task { await model.retryLibraryUpdate() } }.buttonStyle(SecondaryButtonStyle())
            Button("Sign out") { Task { await model.signOut() } }.buttonStyle(.plain)
                .foregroundStyle(Theme.secondary)
        }
    }
}

/// Three slots over the launch's rows: the last one done, the current one
/// and the next. The rows slide up a slot as each is ticked.
private struct LaunchList: View {
    let steps: LaunchSteps
    private static let slot: CGFloat = 24

    var body: some View {
        // The last row stays in the middle slot, ticked, until the splash lifts.
        let current = min(steps.ticked, steps.rows.count - 1)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 9) {
                    LaunchMark(spinning: index == current && index >= steps.ticked, done: index < steps.ticked)
                    Text(row.stage.label).font(.system(size: 12.5)).foregroundStyle(Theme.primary).lineLimit(1)
                }
                .frame(height: Self.slot)
                .opacity(index == current ? 1 : index == current - 1 ? 0.5 : index == current + 1 ? 0.4 : 0)
                .transition(.opacity)
            }
        }
        .offset(y: Self.slot * CGFloat(1 - current))
        // As wide as the longest label, so a row coming or going moves none sideways.
        .frame(width: 186, height: Self.slot * 3, alignment: .topLeading)
        .clipped()
        .animation(.easeInOut(duration: LaunchPace.slide), value: steps)
    }
}

/// A step's mark: a ring, a spinner over it while under way, a tick once done. Watch Together's waiting list
/// marks each device with it too.
struct LaunchMark: View {
    let spinning: Bool
    let done: Bool

    var body: some View {
        ZStack {
            Circle().stroke(Theme.border, lineWidth: 1.5)
            LaunchSpinner().opacity(spinning ? 1 : 0)
            Circle().fill(Theme.amber)
                .overlay {
                    Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(Theme.ground)
                }
                .opacity(done ? 1 : 0)
        }
        .frame(width: 14, height: 14)
    }
}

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
                arc.strokeColor = NSColor(Theme.amber).cgColor
                arc.lineWidth = 1.5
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
    func launchReports(_ catalog: CatalogModel?) -> some View { modifier(LaunchReports(catalog: catalog)) }
}
