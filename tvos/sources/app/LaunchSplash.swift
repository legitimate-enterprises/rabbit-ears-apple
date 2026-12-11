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
            StationGlyph(size: 150)
            Text(AppModel.productName).font(.system(size: 56, weight: .bold)).foregroundStyle(Theme.light)
                .padding(.top, 36)
            server.padding(.top, 12).opacity(steps.rows.isEmpty ? 0 : 1)
            Group {
                if model.libraryUpdate == .unreachable {
                    held
                } else {
                    // Holds the remote's focus while the splash covers: a control is focused only by
                    // appearing or by taking over from one that goes, never by being enabled.
                    LaunchList(steps: steps).focusable().focusEffectDisabled()
                }
            }
            .padding(.top, 36)
            // The brand stays where it is whichever shows beneath it.
            .frame(height: 320, alignment: .top)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(arrived ? 1 : 0)
        .scaleEffect(arrived ? 1 : 0.97)
        .background(Theme.ground.ignoresSafeArea())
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
        return HStack(spacing: 12) {
            Image(systemName: model.serverEncrypted ? "lock.fill" : "lock.open.fill").font(.system(size: 24))
                .foregroundStyle(model.serverEncrypted ? Theme.green : Theme.red)
            Text(name).font(.system(size: 30)).foregroundStyle(Theme.secondary).lineLimit(1)
                .contentTransition(.opacity)
        }
        .animation(.easeInOut(duration: LaunchPace.rename), value: name)
    }

    private var held: some View {
        VStack(spacing: 40) {
            Text("Your library needs an update, and the server can't be reached.")
                .font(.system(size: 30)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            HStack(spacing: 28) {
                Button("Try again") { Task { await model.retryLibraryUpdate() } }
                    .buttonStyle(TVButtonStyle(primary: true))
                Button("Sign out") { Task { await model.signOut() } }.buttonStyle(TVButtonStyle())
            }
        }
    }
}

/// Three slots over the launch's rows: the last one done, the current one
/// and the next. The rows slide up a slot as each is ticked.
private struct LaunchList: View {
    let steps: LaunchSteps
    private static let slot: CGFloat = 56

    var body: some View {
        // The last row stays in the middle slot, ticked, until the splash lifts.
        let current = min(steps.ticked, steps.rows.count - 1)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 20) {
                    LaunchMark(spinning: index == current && index >= steps.ticked, done: index < steps.ticked)
                    Text(row.stage.label).font(.system(size: 30)).foregroundStyle(Theme.light).lineLimit(1)
                }
                .frame(height: Self.slot)
                .opacity(index == current ? 1 : index == current - 1 ? 0.5 : index == current + 1 ? 0.4 : 0)
                .transition(.opacity)
            }
        }
        .offset(y: Self.slot * CGFloat(1 - current))
        // As wide as the longest label, so a row coming or going moves none sideways.
        .frame(width: 440, height: Self.slot * 3, alignment: .topLeading)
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
            Circle().stroke(Theme.control, lineWidth: 3)
            LaunchSpinner().opacity(spinning ? 1 : 0)
            Circle().fill(Theme.amber)
                .overlay {
                    Image(systemName: "checkmark").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.ground)
                }
                .opacity(done ? 1 : 0)
        }
        .frame(width: 32, height: 32)
    }
}

/// The current row's half ring. Core Animation turns it, so it goes on
/// turning while the main actor is busy making the screen beneath.
private struct LaunchSpinner: UIViewRepresentable {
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
                arc.strokeColor = UIColor(Theme.amber).cgColor
                arc.lineWidth = 3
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
