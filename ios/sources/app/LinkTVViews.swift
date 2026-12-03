import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Link a TV, from This iPhone: the code a TV shows, the device behind it,
/// then Link this TV or Cancel.
struct LinkTVPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var link: LinkTVModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let link { content(link) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .preferencesPage("Link a TV")
        .onAppear { if link == nil, let client = model.client { link = LinkTVModel(client: client) } }
        .task(id: link?.code) { await link?.look() }
    }

    @ViewBuilder
    private func content(_ link: LinkTVModel) -> some View {
        switch link.state {
        case .needsAdult:
            Text(LinkTVModel.needsAdult).font(.system(size: 15)).foregroundStyle(Theme.secondary)
            Button("Switch profile") { Task { await model.switchProfile() } }.buttonStyle(SecondaryButtonStyle())
        case .done(let title, let detail):
            Text(title).font(.system(size: 22, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 15)).foregroundStyle(Theme.secondary)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
        case .entering, .found:
            Text("Enter the code shown on the TV.").font(.system(size: 15)).foregroundStyle(Theme.secondary)
            LabeledField(label: "Code", error: link.error) {
                TextField("", text: Binding(get: { link.code }, set: { link.enter($0) }), prompt: Text("XXXX-XXXX"))
                    .font(.system(size: 17, design: .monospaced)).keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled().accessibilityLabel("Code")
            }
            if case .found(let device) = link.state { found(device, link) }
        }
    }

    @ViewBuilder
    private func found(_ device: DeviceLinkPreview, _ link: LinkTVModel) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "tv").font(.system(size: 28)).foregroundStyle(Theme.amber).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.deviceName).font(.system(size: 15, weight: .semibold))
                Group {
                    Text("\(device.platform.name) · \(LinkTVModel.asked(device))")
                    Text(LinkTVModel.expires(device))
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        if let warning = link.warning {
            Text(warning).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.error)
        }
        HStack(spacing: 12) {
            Button("Link this TV") { decide(link, true) }.buttonStyle(PrimaryButtonStyle(fullWidth: true))
            Button("Cancel") { decide(link, false) }.buttonStyle(SecondaryButtonStyle(fullWidth: true))
        }
        .disabled(link.deciding)
        Text("The TV will show \(model.activeProfile?.name ?? "")\u{2019}s household. PINs still apply.")
            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }

    private func decide(_ link: LinkTVModel, _ yes: Bool) {
        Task { await link.decide(link: yes, as: model.activeProfile?.name ?? "") }
    }
}
