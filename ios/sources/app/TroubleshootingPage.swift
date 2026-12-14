import RabbitEarsKit
import SwiftUI

/// Preferences → Troubleshooting: this device's details, ways to hand them
/// to the server's admin, and what can be cleared, each confirmed first.
struct TroubleshootingPage: View {
    @Environment(AppModel.self) private var model
    @State private var capabilities = SystemCapabilities()
    @State private var details: TroubleshootingDetails?
    @State private var status: String?
    @State private var sending = false
    @State private var confirming: LocalClear?
    @State private var pending = 0

    var body: some View {
        List {
            if let details {
                Section {
                    ForEach(details.rows, id: \.self) { SettingText(title: $0.label, detail: $0.value) }
                }
                .textSelection(.enabled)
                .preferencesRows()
                if !details.errors.isEmpty {
                    Section("Recent errors") {
                        ForEach(details.errors, id: \.self) { Text($0).font(.system(size: 13)) }
                    }
                    .textSelection(.enabled)
                    .preferencesRows()
                }
                Section {
                    Button("Copy details") {
                        UIPasteboard.general.string = details.text
                        status = "Copied"
                    }
                    .frame(minHeight: 44)
                    Button("Send to server log") { send(details) }.frame(minHeight: 44).disabled(sending)
                } footer: {
                    if let status { Text(status) }
                }
                .preferencesRows()
                Section {
                    ForEach(LocalClear.shown(downloads: model.downloads != nil), id: \.self) { clear in
                        Button {
                            confirm(clear)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                SettingText(title: clear.title).foregroundStyle(Theme.error)
                                if let callout = clear.callout {
                                    Text(callout).font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                                }
                                Text(clear.detail(details.sizes, online: details.online))
                                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(clear != .reset && !details.online)
                    }
                }
                .preferencesRows()
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .preferencesPage("Troubleshooting")
        .task { details = await model.troubleshooting(facts: capabilities.facts()) }
        .confirmationDialog(
            confirming?.question(device: UIDevice.current.model) ?? "",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible, presenting: confirming
        ) { clear in
            Button(clear.button, role: .destructive) { Task { await model.clear(clear) } }
            Button("Cancel", role: .cancel) {}
        } message: { clear in
            Text(clear.body(device: UIDevice.current.model, pending: pending))
        }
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
