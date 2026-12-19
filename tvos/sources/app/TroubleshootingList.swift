import RabbitEarsKit
import SwiftUI

/// Preferences → Troubleshooting: this Apple TV's details, a way to send
/// them to the server's admin, and what can be cleared, each confirmed
/// first. Each detail takes the remote's focus, so a swipe scrolls to the next.
struct TroubleshootingList: View {
    @Environment(AppModel.self) private var model
    @State private var capabilities = SystemCapabilities()
    @State private var details: TroubleshootingDetails?
    @State private var status: String?
    @State private var sending = false
    @State private var confirming: LocalClear?
    @State private var pending = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let details {
                    ForEach(details.rows, id: \.self) { Detail(title: $0.label, value: $0.value) }
                    if !details.errors.isEmpty {
                        Text("Recent errors").font(.system(size: 28)).foregroundStyle(Theme.secondary).padding(.top, 12)
                        ForEach(details.errors, id: \.self) { Detail(title: nil, value: $0) }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Button {
                            send(details)
                        } label: {
                            Text("Send to server log").frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(TVButtonStyle())
                        .disabled(sending)
                        if let status { Text(status).font(.system(size: 26)).foregroundStyle(Theme.secondary) }
                    }
                    .padding(.top, 12)
                    Divider().padding(.vertical, 18)
                    ForEach(LocalClear.shown(downloads: model.downloads != nil), id: \.self) { clear in
                        VStack(alignment: .leading, spacing: 14) {
                            Button {
                                confirm(clear)
                            } label: {
                                ClearText(text: clear.title)
                            }
                            .buttonStyle(TVButtonStyle())
                            .disabled(clear != .reset && !details.online)
                            if let callout = clear.callout {
                                Text(callout).font(.system(size: 26, weight: .semibold)).foregroundStyle(.orange)
                            }
                            Text(clear.detail(details.sizes, online: details.online))
                                .font(.system(size: 26)).foregroundStyle(Theme.secondary)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .padding(.vertical, 12)
        }
        // The focused button grows past the list's edges.
        .scrollClipDisabled()
        .task { details = await model.troubleshooting(facts: capabilities.facts()) }
        .confirmationDialog(
            confirming?.question(device: "Apple TV") ?? "",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible, presenting: confirming
        ) { clear in
            Button(clear.button, role: .destructive) { perform(clear) }
            Button("Cancel", role: .cancel) {}
        } message: { clear in
            Text(clear.body(device: "Apple TV", pending: pending))
        }
    }

    /// The count of unsent changes is read as the question is asked.
    private func confirm(_ clear: LocalClear) {
        Task {
            pending = await model.pendingChanges()
            confirming = clear
        }
    }

    /// The Top Shelf's snapshot is a cache too; Home writes it again once browsing returns.
    private func perform(_ clear: LocalClear) {
        TopShelfStore.shared.keep(only: nil)
        Task { await model.clear(clear) }
    }

    private func send(_ details: TroubleshootingDetails) {
        sending = true
        Task {
            do {
                try await model.sendTroubleshooting(details)
                status = "Sent to your server"
            } catch {
                status = AppError.from(error).localizedDescription
            }
            sending = false
        }
    }

    /// Red, as it destroys; under focus, FocusLift's dark text reads on its light fill.
    private struct ClearText: View {
        @Environment(\.isFocused) private var focused
        let text: String

        var body: some View {
            let label = Text(text).frame(maxWidth: .infinity, alignment: .leading)
            if focused { label } else { label.foregroundStyle(Theme.red) }
        }
    }

    /// One detail, raised under focus.
    private struct Detail: View {
        @FocusState private var focused: Bool
        let title: String?
        let value: String

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                if let title { Text(title).font(.system(size: 24)).foregroundStyle(Theme.secondary) }
                Text(value).font(.system(size: 28)).foregroundStyle(Theme.light)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(focused ? Theme.control : .clear, in: .rect(cornerRadius: 12))
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .accessibilityElement(children: .combine)
        }
    }
}
