import SwiftUI

/// The "Updates" rows in Settings.
struct UpdateSection: View {
    @Environment(InputHub.self) private var hub
    @Environment(Updater.self) private var updater
    @State private var showUpdate: BuildInfo?

    var body: some View {
        @Bindable var settings = hub.settings
        Section {
            LabeledContent("Installed", value: Updater.currentDescription)
            Picker("Channel", selection: $settings.updateChannel) {
                ForEach(UpdateChannel.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Check automatically", isOn: $settings.autoCheckUpdates)
            switch updater.state {
            case let .available(info):
                Button {
                    showUpdate = info
                } label: {
                    Label(info.version == "0.0.0" ? "Get nightly build \(info.build)" : "Get Twiddle \(info.version)",
                          systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
            case .checking:
                HStack {
                    Text("Checking…")
                    Spacer()
                    ProgressView()
                }
            default:
                Button("Check for Updates", systemImage: "arrow.clockwise") {
                    updater.check(channel: settings.updateChannel, force: true)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            switch updater.state {
            case .upToDate: Text("You have the newest build.")
            case let .failed(message): Text(message).foregroundStyle(Theme.warning)
            default: EmptyView()
            }
        }
        .onChange(of: settings.updateChannel) { _, channel in
            updater.check(channel: channel, force: true)
        }
        .sheet(item: $showUpdate) { UpdateSheet(info: $0) }
    }
}

extension BuildInfo: Identifiable {
    var id: String { commit }
}

/// What's new, and how to install it.
struct UpdateSheet: View {
    let info: BuildInfo
    @Environment(Updater.self) private var updater
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.version == "0.0.0" ? "Nightly build \(info.build)" : "Twiddle \(info.version)")
                            .font(.title3.weight(.semibold))
                        Text("You have: \(Updater.currentDescription)")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }

                let changes = Updater.newChanges(in: info)
                if !changes.isEmpty {
                    Section("What's new") {
                        ForEach(changes.prefix(12)) { change in
                            Text(change.summary).font(.subheadline)
                        }
                    }
                }

                ForEach(updater.installers) { installer in
                    installSection(installer)
                }

                Section {
                    Button("Download in Safari", systemImage: "safari") { updater.download(info) }
                    Button(copied ? "Link copied" : "Copy download link", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.url = info.ipaURL
                        copied = true
                    }
                } header: {
                    Text(updater.installers.isEmpty ? "Install" : "Other ways")
                } footer: {
                    Text("Open the downloaded Twiddle.ipa with the app you used to install Twiddle. Your settings and macros are kept.")
                }
            }
            .navigationTitle("Update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func installSection(_ installer: Updater.Installer) -> some View {
        Section {
            Button {
                Task { await updater.install(info, with: installer) }
            } label: {
                Label(installer == .liveContainer ? "Copy link and open LiveContainer" : "Update with \(installer.name)",
                      systemImage: "arrow.down.app.fill")
                    .font(.body.weight(.semibold))
            }
        } header: {
            Text(installer.name)
        } footer: {
            if installer == .liveContainer {
                Text("LiveContainer installs apps from its own app list, so Twiddle copies the download link and switches back to it. There, tap + → Install from URL, paste, and choose to replace Twiddle.")
            }
        }
    }
}
