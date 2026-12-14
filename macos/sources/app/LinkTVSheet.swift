import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Link a TV, from This device: the code a TV shows, the device behind it,
/// then Link this TV or Cancel. Escape closes it undecided.
struct LinkTVSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var link: LinkTVModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let link { content(link) }
        }
        .padding(28)
        .frame(width: 380)
        .background(Theme.card)
        .onExitCommand { dismiss() }
        .onAppear { if link == nil, let client = model.client { link = LinkTVModel(client: client) } }
        .task(id: link?.code) { await link?.look() }
    }

    @ViewBuilder
    private func content(_ link: LinkTVModel) -> some View {
        switch link.state {
        case .needsAdult:
            Text("Link a TV").font(.system(size: 20, weight: .bold))
            Text(LinkTVModel.needsAdult).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            HStack {
                Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle(fullWidth: true, height: 40))
                    .keyboardShortcut(.cancelAction)
                Button("Switch profile") {
                    dismiss()
                    Task { await model.switchProfile() }
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 40))
            }
        case .done(let title, let detail):
            Text(title).font(.system(size: 20, weight: .bold))
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 40))
                .keyboardShortcut(.defaultAction)
        case .entering, .found:
            Text("Link a TV").font(.system(size: 20, weight: .bold))
            Text("Enter the code shown on the TV.").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            LabeledField(label: "Code", error: link.error) {
                TextField("", text: Binding(get: { link.code }, set: { link.enter($0) }), prompt: Text("XXXX-XXXX"))
                    .font(.system(size: 15, design: .monospaced)).autocorrectionDisabled().accessibilityLabel("Code")
            }
            if case .found(let device) = link.state {
                found(device, link)
            } else {
                Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle(fullWidth: true, height: 40))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder
    private func found(_ device: DeviceLinkPreview, _ link: LinkTVModel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "tv").font(.system(size: 24)).foregroundStyle(Theme.amber).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.deviceName).font(.system(size: 13, weight: .semibold))
                Group {
                    Text("\(device.platform.name) · \(LinkTVModel.asked(device))")
                    Text(LinkTVModel.expires(device))
                }
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        if let warning = link.warning {
            Text(warning).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.red)
        }
        HStack {
            Button("Cancel") { decide(link, false) }.buttonStyle(SecondaryButtonStyle(fullWidth: true, height: 40))
            Button("Link this TV") { decide(link, true) }.buttonStyle(PrimaryButtonStyle(fullWidth: true, height: 40))
                .keyboardShortcut(.defaultAction)
        }
        .disabled(link.deciding)
        Text("The TV will show \(model.activeProfile?.name ?? "")’s household. PINs still apply.")
            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
    }

    private func decide(_ link: LinkTVModel, _ yes: Bool) {
        Task { await link.decide(link: yes, as: model.activeProfile?.name ?? "") }
    }
}
