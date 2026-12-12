import HIDKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(InputHub.self) private var hub
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var confirmReset = false
    @State private var showPairingHelp = false

    var body: some View {
        @Bindable var settings = hub.settings
        NavigationStack {
            Form {
                Section {
                    HStack {
                        StatusDot(status: hub.status)
                        Text(hub.status.label)
                        Spacer()
                        if hub.bluetooth.ledState & 0x02 != 0 {
                            Text("Caps Lock").font(.caption).foregroundStyle(Theme.warning)
                        }
                    }
                    Picker("Connection", selection: $settings.transport) {
                        Text("Bluetooth").tag(TransportKind.bluetooth)
                        Text("Wi-Fi (Screen Sharing)").tag(TransportKind.wifi)
                    }
                    if settings.transport == .wifi {
                        NavigationLink {
                            WiFiSetupView()
                        } label: {
                            LabeledContent {
                                Text(settings.wifiTarget?.name ?? "Not set up")
                            } label: {
                                Label("Computer", systemImage: "wifi")
                            }
                        }
                    } else {
                        LabeledContent("Pairing name") {
                            TextField("Twiddle", text: $settings.advertisedName)
                                .multilineTextAlignment(.trailing)
                                .autocorrectionDisabled()
                                .onSubmit { hub.bluetooth.advertisedName = settings.advertisedName }
                        }
                        NavigationLink {
                            ConnectView()
                        } label: {
                            Label("Connect from iPhone", systemImage: "laptopcomputer.and.iphone")
                        }
                        Button("How to pair", systemImage: "questionmark.circle") { showPairingHelp = true }
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    if settings.transport == .wifi {
                        Text("Wi-Fi uses the Mac's built-in Screen Sharing on your network — smoother than Bluetooth, and still nothing to install.")
                    } else {
                        Text("Twiddle shows up as a Bluetooth keyboard and mouse. Pair it from the computer's own Bluetooth settings — nothing to install. If the computer uses the same Apple ID as this iPhone, it won't list Twiddle: use Connect from iPhone instead.")
                    }
                }

                Section("Computer") {
                    Picker("Computer type", selection: $settings.platform) {
                        ForEach(HostPlatform.allCases) { Text($0.displayName).tag($0) }
                    }
                }

                Section {
                    LabeledSlider(title: "Tracking speed", value: $settings.pointerSpeed, range: 0.5...4)
                    Toggle("Acceleration", isOn: $settings.acceleration)
                    Toggle("Tap to click", isOn: $settings.tapToClick)
                    LabeledSlider(title: "Air mouse speed", value: $settings.airMouseSpeed, range: 0.3...3)
                    if settings.transport == .bluetooth {
                    Picker("Pointer updates", selection: $settings.motionRate) {
                        Text("Auto").tag(-1.0)
                        Text("30 per second").tag(30.0)
                        Text("50 per second").tag(50.0)
                        Text("66 per second").tag(66.0)
                        Text("90 per second").tag(90.0)
                        Text("No limit").tag(0.0)
                    }
                    }
                } header: {
                    Text("Pointer")
                } footer: {
                    if settings.transport == .bluetooth {
                        Text("Auto measures how fast the Bluetooth link is and stays under it. If the pointer lags behind your finger, use fewer updates; if it looks choppy, try more.")
                    }
                }

                if settings.transport == .bluetooth {
                Section {
                    LinkStatsRows(stats: hub.bluetooth.stats)
                    Toggle("Show on trackpad", isOn: $settings.showLinkStats)
                    Button("Measure again", systemImage: "gauge.with.dots.needle.50percent") {
                        hub.bluetooth.measureLink()
                    }
                    .disabled(!hub.status.isConnected || hub.bluetooth.stats.measuring)
                } header: {
                    Text("Bluetooth link")
                } footer: {
                    Text("Measured after connecting. \"Busy\" counts the times iOS couldn't keep up; if it keeps rising, try fewer pointer updates.")
                }
                }

                Section {
                    Picker("Orientation", selection: $settings.orientation) {
                        ForEach(OrientationLock.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Layout", selection: $settings.activeLayoutID) {
                        ForEach(settings.layouts) { Text($0.name).tag($0.id) }
                    }
                    Button("Edit Layout…", systemImage: "rectangle.3.group") {
                        dismiss()
                        hub.editingLayout = true
                    }
                } header: {
                    Text("Screen")
                } footer: {
                    Text("Layouts arrange the trackpad, click buttons and keys. You can also switch layouts or edit them by holding the rotate button at the top.")
                }

                Section {
                    LabeledSlider(title: "Scroll speed", value: $settings.scrollSpeed, range: 0.03...0.4)
                    Toggle("Natural scrolling", isOn: $settings.naturalScroll)
                    Toggle("Scroll momentum", isOn: $settings.scrollInertia)
                    NavigationLink {
                        GestureSettingsView()
                    } label: {
                        LabeledContent("Gestures & edge scrolling") {
                            Text(settings.edgeScroll == .off && !settings.bottomEdgeHorizontal ? "" : "Edges on")
                        }
                    }
                } header: {
                    Text("Scrolling & Gestures")
                } footer: {
                    Text("Natural: content follows your fingers. Choose what three- and four-finger swipes, taps and pinches do, and turn on one-finger scrolling along the trackpad's edges.")
                }

                Section("Feedback") {
                    Toggle("Haptics", isOn: $settings.haptics)
                    Toggle("Keep screen awake while connected", isOn: $settings.keepAwake)
                }

                Section {
                    Stepper(value: $settings.launcherWait, in: 300...2000, step: 100) {
                        LabeledContent("App tiles wait", value: "\(Int(settings.launcherWait)) ms")
                    }
                    ShareLink(item: LibraryExport(data: library.exportData()),
                              preview: SharePreview("Twiddle macros", image: Image(systemName: "square.grid.3x3"))) {
                        Label("Export…", systemImage: "square.and.arrow.up")
                    }
                    Button("Import…", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Restore Defaults", systemImage: "arrow.counterclockwise", role: .destructive) { confirmReset = true }
                } header: {
                    Text("Macros & Apps")
                } footer: {
                    Text("App tiles open the computer's search, type the app's name and press Return. If a name gets typed into the wrong window, make them wait longer.")
                }

                UpdateSection()

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.versionString)
                    LabeledContent("HID layout", value: "v\(ReportDescriptor.version)")
                    Link(destination: URL(string: "https://github.com/jossammil/twiddle")!) {
                        Label("Source code (MIT)", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        hub.bluetooth.advertisedName = settings.advertisedName
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case let .success(url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    try library.importData(Data(contentsOf: url))
                    hub.notice("Imported macros")
                } catch {
                    hub.notice("Couldn't read that file")
                }
            }
            .confirmationDialog("Replace all macros and apps with the defaults?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Restore Defaults", role: .destructive) { library.resetToDefaults() }
            }
            .sheet(isPresented: $showPairingHelp) { PairingHelp() }
        }
    }
}

struct LinkStatsRows: View {
    let stats: LinkStats

    var body: some View {
        LabeledContent("Link speed", value: stats.measuring ? "Measuring…" : stats.capacity.map { "\(Int($0)) reports/s" } ?? "—")
        LabeledContent("Send buffer", value: stats.buffer.map { stats.bufferIsDeep ? "\($0)+ reports" : "\($0) reports" } ?? "—")
        LabeledContent("Auto rate", value: "\(Int(stats.targetRate))/s")
        LabeledContent("Sent last second", value: "\(stats.sentPerSecond)")
        LabeledContent("Busy", value: "\(stats.busyCount)")
    }
}

extension LinkStats {
    /// One line for the trackpad overlay.
    var summary: String {
        if measuring { return "Measuring Bluetooth link…" }
        let link = capacity.map { "link \(Int($0))/s" } ?? "link ?"
        let buf = buffer.map { bufferIsDeep ? "buf \($0)+" : "buf \($0)" } ?? "buf ?"
        return "\(link) · \(buf) · rate \(Int(targetRate))/s · sent \(sentPerSecond)/s · busy \(busyCount)"
    }
}

private struct LabeledSlider: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            HStack {
                Image(systemName: "tortoise").foregroundStyle(.secondary)
                Slider(value: $value, in: range)
                Image(systemName: "hare").foregroundStyle(.secondary)
            }
        }
    }
}

struct StatusDot: View {
    var status: TransportStatus

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .shadow(color: color.opacity(0.7), radius: status.isConnected ? 4 : 0)
    }

    private var color: Color {
        switch status {
        case .connected: Theme.accent
        case .waiting, .connecting: Theme.warning
        case .off: Theme.secondaryLabel
        default: Theme.danger
        }
    }
}

struct PairingHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Mac") {
                    Text("Keep Twiddle open. On the Mac open System Settings → Bluetooth, find “Twiddle” (or your iPhone's name) under Nearby Devices and click Connect. Accept the pairing request on the iPhone.")
                    Text("Mac signed in to your Apple ID? It already knows this iPhone, so it won't list Twiddle. In Twiddle go to Settings → Connect from iPhone, keep the Mac's Bluetooth settings open, and tap the Mac.")
                    Text("If the Keyboard Setup Assistant appears, follow it or close it — choose ANSI if asked.")
                }
                Section("Windows") {
                    Text("Settings → Bluetooth & devices → Add device → Bluetooth, then pick Twiddle.")
                }
                Section("iPad, Linux, Android, ChromeOS") {
                    Text("Open Bluetooth settings and pair with Twiddle like any keyboard.")
                }
                Section("Trouble?") {
                    Text("After updating Twiddle, or if it connects but nothing moves: forget the device on the computer, forget it on the iPhone (Settings → Bluetooth), then pair again.")
                    Text("In LiveContainer, Twiddle only sends input while it's on screen. Installed directly (SideStore, AltStore, Xcode), it keeps working in the background.")
                }
            }
            .navigationTitle("Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct LibraryExport: Transferable {
    var data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }
            .suggestedFileName("Twiddle Macros.json")
    }
}

extension Bundle {
    var versionString: String {
        let v = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
}
