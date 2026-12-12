import HIDKit
import SwiftUI

/// The connected devices, which one gets input, and the devices Twiddle remembers.
struct DevicesView: View {
    @Environment(InputHub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @State private var editing: DeviceProfile?

    var body: some View {
        @Bindable var settings = hub.settings
        NavigationStack {
            Form {
                Section {
                    HStack {
                        StatusDot(status: hub.status)
                        Text(hub.status.label)
                    }
                    if let multiHost = hub.multiHost {
                        ForEach(multiHost.hosts) { host in
                            let profile = hub.profiles[host.id]
                            let active = host.id == multiHost.activeHostID
                            HStack {
                                Button {
                                    hub.activate(host.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: profile?.platform.symbol ?? "questionmark.circle")
                                            .frame(width: 28)
                                            .foregroundStyle(active ? Theme.accent : Theme.secondaryLabel)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(profile?.name ?? "New device").foregroundStyle(Theme.label)
                                            Text(active ? "Getting input" : "Connected · tap to switch")
                                                .font(.caption)
                                                .foregroundStyle(Theme.secondaryLabel)
                                        }
                                        Spacer()
                                        if active { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                                    }
                                }
                                Button {
                                    editing = hub.profile(for: host.id)
                                } label: {
                                    Image(systemName: "info.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Edit \(profile?.name ?? "device")")
                            }
                        }
                    }
                } header: {
                    Text("Connected")
                } footer: {
                    if (hub.multiHost?.hosts.count ?? 0) > 1 {
                        Text("Input goes to one device at a time. Four-finger tap also switches (Settings → Gestures).")
                    }
                }

                if hub.settings.transport == .bluetooth {
                    Section {
                        Toggle("Let a second device connect", isOn: $settings.stayVisible)
                    } footer: {
                        Text("Twiddle stays visible over Bluetooth while connected, so you can use, say, a Mac and the USB dongle together and switch between them here.")
                    }
                }

                let connected = Set(hub.multiHost?.hosts.map(\.id) ?? [])
                let remembered = hub.profiles.all.filter { !connected.contains($0.id) }.sorted { $0.lastUsed > $1.lastUsed }
                if !remembered.isEmpty {
                    Section {
                        ForEach(remembered) { profile in
                            Button {
                                editing = profile
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: profile.platform.symbol).frame(width: 28).foregroundStyle(Theme.secondaryLabel)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name).foregroundStyle(Theme.label)
                                        Text(profile.platform.displayName).font(.caption).foregroundStyle(Theme.secondaryLabel)
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            for i in offsets { hub.profiles[remembered[i].id] = nil }
                        }
                    } header: {
                        Text("Remembered")
                    } footer: {
                        Text("Each device keeps its own computer type, layout and speeds; they switch over when it connects.")
                    }
                }
            }
            .navigationTitle("Devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $editing) { profile in
                DeviceEditor(profile: profile)
            }
        }
    }
}

/// Name a device and say what it is.
struct DeviceEditor: View {
    @Environment(InputHub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @State var profile: DeviceProfile

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $profile.name)
                    Picker("Kind", selection: $profile.platform) {
                        ForEach(HostPlatform.allCases) { platform in
                            Label(platform.displayName, systemImage: platform.symbol).tag(platform)
                        }
                    }
                    Picker("Layout", selection: Binding(get: { profile.layoutID ?? hub.settings.activeLayoutID },
                                                        set: { profile.layoutID = $0 })) {
                        ForEach(hub.settings.layouts) { Text($0.name).tag($0.id) }
                    }
                } footer: {
                    Text("Kind sets the shortcuts (⌘ or Ctrl, Home and Back on Quest and Google TV) and which macro page opens.")
                }
                Section {
                    Button("Forget This Device", role: .destructive) {
                        hub.profiles[profile.id] = nil
                        dismiss()
                    }
                } footer: {
                    Text("Forgets the name and settings only. To unpair, remove Twiddle in the device's Bluetooth settings.")
                }
            }
            .navigationTitle(profile.name.isEmpty ? "Device" : profile.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if profile.name.trimmingCharacters(in: .whitespaces).isEmpty { profile.name = hub.profiles.unusedName() }
                        hub.profiles[profile.id] = profile
                        if hub.multiHost?.activeHostID == profile.id {
                            hub.settings.platform = profile.platform
                            if let layout = profile.layoutID { hub.settings.activeLayoutID = layout }
                        }
                        if hub.newDeviceID == profile.id { hub.newDeviceID = nil }
                        dismiss()
                    }
                }
            }
        }
    }
}

/// "New device connected — name it" over the top of the screen.
struct NewDeviceBanner: View {
    @Environment(InputHub.self) private var hub
    @State private var editing: DeviceProfile?

    var body: some View {
        if let id = hub.newDeviceID, let profile = hub.profiles[id] {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("New device connected").font(.subheadline.weight(.semibold))
                    Text("Name it and say what it is").font(.caption).foregroundStyle(Theme.secondaryLabel)
                }
                Spacer(minLength: 8)
                Button("Name It") { editing = profile }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(.black)
                Button {
                    hub.newDeviceID = nil
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityLabel("Not now")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial))
            .frame(maxWidth: 480)
            .sheet(item: $editing) { profile in
                DeviceEditor(profile: profile)
            }
        }
    }
}
