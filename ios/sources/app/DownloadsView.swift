import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Preferences' Downloads: the profile's own settings and downloads. Wi-Fi
/// only and the storage allowance are the iPhone's, for every profile.
struct DownloadsPreferences: View {
    let store: DownloadStore
    let profile: Account

    static let allowances: [Int64] = [5, 10, 20, 50, 100, 200, 500].map { $0 << 30 }

    var body: some View {
        List {
            settings
            keep
            device
            downloaded
        }
        .pulling { await store.sync(profile: profile.id) }
        .preferencesPage("Downloads")
    }

    private var preferences: Binding<DownloadSettings> {
        Binding(get: { store.settings(profile.id) }, set: { store.setSettings($0, for: profile.id) })
    }

    private var settings: some View {
        Section("For \(profile.name)") {
            Toggle(isOn: preferences.preferLocal) {
                SettingText(
                    title: "Prefer downloads",
                    detail: "Play what\u{2019}s on this iPhone from here, even with the server in reach.")
            }
            Picker(selection: preferences.quality) {
                ForEach(DownloadQuality.choices(music: false), id: \.self) { Text($0.label).tag($0) }
            } label: {
                SettingText(title: "Quality", detail: "What Download picks first. Music is Original or AAC 256.")
            }
            Toggle(isOn: preferences.confirmBig) {
                SettingText(title: "Ask before big downloads", detail: "Over 50 titles or a fifth of the space.")
            }
        }
        .preferencesRows()
    }

    @ViewBuilder private var keep: some View {
        let libraries = store.libraries.filter { $0.kind != .music }
        if !libraries.isEmpty {
            Section {
                ForEach(libraries, id: \.id) { library in
                    Toggle(
                        isOn: Binding(
                            get: { store.settings(profile.id).keeps(library) },
                            set: { preferences.wrappedValue.keep[library.id] = $0 })
                    ) {
                        Text(library.name).font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("Keep watched: \(library.name)")
                }
            } header: {
                Text("Keep watched")
            } footer: {
                Text("Off removes a title once watched.")
            }
            .preferencesRows()
        }
    }

    private var device: some View {
        Section("On this iPhone, for every profile") {
            @Bindable var store = store
            Toggle(isOn: $store.wifiOnly) {
                SettingText(title: "Wi-Fi only", detail: "Wait for Wi-Fi to download. Low Data Mode always waits.")
            }
            VStack(spacing: 8) {
                Picker(selection: $store.allowanceBytes) {
                    ForEach(Self.allowances, id: \.self) { Text(Format.bytes($0)).tag($0) }
                } label: {
                    SettingText(
                        title: "Space", detail: "\(Format.bytes(store.usedBytes)) used. Beyond it, downloads wait.")
                }
                ProgressView(
                    value: Double(min(store.usedBytes, store.allowanceBytes)), total: Double(store.allowanceBytes)
                )
                .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
        }
        .preferencesRows()
    }

    @ViewBuilder private var downloaded: some View {
        let requests = store.requests(for: profile.id)
        Section("Downloaded \u{00B7} \(requests.count)") {
            if requests.isEmpty {
                Text("Nothing downloaded. Download is in a title\u{2019}s More menu.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            ForEach(requests) { row($0) }
        }
        .preferencesRows()
    }

    private func row(_ request: DownloadRequest) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(request.target.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("\(Format.bytes(store.sizeBytes(request))) · \(request.quality.label) · \(store.state(request))")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if store.failed(request) {
                Button("Retry", systemImage: "arrow.clockwise") { store.retry(request) }.labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
            }
            Button("Remove \(request.target.name)", systemImage: "trash", role: .destructive) {
                store.remove(request.target, profile: profile.id)
            }
            .labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
        // The row's buttons each act alone, not the row as a whole.
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
    }
}
