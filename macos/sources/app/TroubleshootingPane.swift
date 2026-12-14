import RabbitEarsKit
import SwiftUI

/// Preferences → Troubleshooting: this Mac's details, ways to hand them to
/// the server's admin, and what can be cleared, each confirmed first.
struct TroubleshootingPane: View {
    @Environment(AppModel.self) private var model
    @State private var capabilities = SystemCapabilities()
    @State private var details: TroubleshootingDetails?
    @State private var status: String?
    @State private var sending = false
    @State private var confirming: LocalClear?
    @State private var pending = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let details {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(details.rows, id: \.self) { row in
                        GridRow {
                            Text(row.label).foregroundStyle(Theme.secondary)
                            Text(row.value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.system(size: 12))
                if !details.errors.isEmpty {
                    heading("Recent errors")
                    ForEach(details.errors, id: \.self) { Text($0).font(.system(size: 12)).textSelection(.enabled) }
                }
                HStack(spacing: 10) {
                    Button("Copy details") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(details.text, forType: .string)
                        status = "Copied"
                    }
                    Button("Send to server log") { send(details) }.disabled(sending)
                    if let status { Text(status).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
                .buttonStyle(SecondaryButtonStyle())
                ForEach(LocalClear.shown(downloads: model.downloads != nil), id: \.self) { clear in
                    SettingRow(
                        title: clear.title, detail: clear.detail(details.sizes, online: details.online),
                        callout: clear.callout
                    ) {
                        Button("\(clear.button)\u{2026}", role: .destructive) { confirm(clear) }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(clear != .reset && !details.online)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task { details = await model.troubleshooting(facts: capabilities.facts()) }
        .confirmationDialog(
            confirming?.question(device: "Mac") ?? "",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { clear in
            Button(clear.button, role: .destructive) { Task { await model.clear(clear) } }
            Button("Cancel", role: .cancel) {}
        } message: { clear in
            Text(clear.body(device: "Mac", pending: pending))
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }

    /// The count of unsent changes is read as the question is asked.
    private func confirm(_ clear: LocalClear) {
        Task {
            pending = await model.pendingChanges()
            confirming = clear
        }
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
}
