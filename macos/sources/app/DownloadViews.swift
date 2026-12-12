import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct DownloadButton: View {
    let target: DownloadTarget

    var body: some View {
        DownloadMenu(target)
            .menuStyle(.button).buttonStyle(SecondaryButtonStyle()).fixedSize()
    }
}

/// Preferences' Downloads: the profile's downloads. Wi-Fi only and the
/// space used are the Mac's, for every profile. Each change takes effect as
/// it is made.
struct DownloadsSection: View {
    let store: DownloadStore
    let profile: Account

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 14) {
            heading("For \(profile.name)")
            SettingRow(title: "Play downloads", detail: "Play from downloads when possible.") {
                Toggle("Play downloads", isOn: preferences.preferLocal).toggleStyle(.switch)
            }
            SettingRow(title: "Ask before big downloads", detail: "Over 50 titles or 20% of free space.") {
                Toggle("Ask before big downloads", isOn: preferences.confirmBig).toggleStyle(.switch)
            }
            ForEach(store.libraries, id: \.id) { library in
                SettingRow(title: "Quality: \(library.name)") {
                    Picker(
                        "Quality: \(library.name)",
                        selection: Binding(
                            get: { store.settings(profile.id).quality(library) },
                            set: { quality in
                                var qualities = preferences.wrappedValue.qualities ?? [:]
                                qualities[library.id] = quality
                                preferences.wrappedValue.qualities = qualities
                            })
                    ) {
                        ForEach(DownloadQuality.choices(music: library.kind == .music), id: \.self) {
                            Text($0.label).tag($0)
                        }
                    }
                }
            }
            ForEach(store.libraries.filter { $0.kind != .music }, id: \.id) { library in
                SettingRow(title: "Keep watched: \(library.name)") {
                    Toggle(
                        "Keep watched: \(library.name)",
                        isOn: Binding(
                            get: { store.settings(profile.id).keeps(library) },
                            set: { preferences.wrappedValue.keep[library.id] = $0 })
                    )
                    .toggleStyle(.switch)
                }
            }
            Divider()
            heading("On this Mac, for every profile")
            SettingRow(title: "Wi-Fi only") { Toggle("Wi-Fi only", isOn: $store.wifiOnly).toggleStyle(.switch) }
            SettingRow(title: "Space", detail: "\(Format.bytes(store.usedBytes)) used") { EmptyView() }
            Divider()
            heading("Downloaded")
            list
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }

    private var preferences: Binding<DownloadSettings> {
        Binding(get: { store.settings(profile.id) }, set: { store.setSettings($0, for: profile.id) })
    }

    @ViewBuilder private var list: some View {
        let requests = store.requests(for: profile.id)
        if requests.isEmpty {
            Text("Nothing downloaded. Download is beside a title's Play or in its More menu.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        } else {
            VStack(spacing: 0) {
                ForEach(requests) { request in
                    if request.id != requests.first?.id { Divider() }
                    row(request)
                }
            }
        }
    }

    private func row(_ request: DownloadRequest) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(request.target.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(Format.bytes(store.sizeBytes(request))) · \(request.quality.label) · \(store.state(request))")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if store.failed(request) {
                Button("Retry") { store.retry(request) }.buttonStyle(SecondaryButtonStyle())
            }
            Button("Remove") { store.remove(request.target, profile: profile.id) }.buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Remove \(request.target.name)")
        }
        .padding(.vertical, 6)
    }
}

/// The label and caption wrap in the leading column; every control sits in the trailing one.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        // Outside a Form, LabeledContent hugs its label, so the label column takes the slack instead.
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.labelsHidden().fixedSize()
        }
    }
}
