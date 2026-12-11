import SwiftUI

/// Lists nearby computers and connects to one from the phone's side.
struct ConnectView: View {
    @Environment(InputHub.self) private var hub
    @State private var showAll = false

    private var connector: HostConnector { hub.connector }

    var body: some View {
        List {
            Section {
                HStack {
                    StatusDot(status: hub.status)
                    Text(hub.status.label)
                }
            } footer: {
                Text("Use this when the computer is signed in to the same Apple ID as this iPhone. It already knows the iPhone, so it hides Twiddle from its Bluetooth list. On the computer, open Bluetooth settings and keep them open, then tap the computer below.")
            }

            if !connector.saved.isEmpty {
                Section {
                    ForEach(connector.saved) { host in
                        HostRow(name: host.name, detail: detail(for: host.id), symbol: "laptopcomputer")
                            .swipeActions {
                                Button("Forget", role: .destructive) { connector.forget(host.id) }
                            }
                            .contextMenu {
                                Button("Connect", systemImage: "link") { connector.connect(host.id, name: host.name) }
                                Button("Forget", systemImage: "trash", role: .destructive) { connector.forget(host.id) }
                            }
                    }
                    Toggle("Let the computer take over", isOn: Bindable(connector).handOff)
                } header: {
                    Text("Your computers")
                } footer: {
                    Text("Twiddle reconnects to these whenever it's open and they're in range. Letting the computer take over gives a steadier pointer: after connecting, the iPhone lets go and the computer reconnects by itself. Swipe left to forget a computer.")
                }
            }

            Section {
                if !connector.bluetoothOn {
                    Text(hub.simulated != nil ? "Bluetooth isn't available in the simulator." : "Turn on Bluetooth to look for computers.")
                        .foregroundStyle(.secondary)
                } else if candidates.isEmpty {
                    Text("Looking… Make sure the computer is awake with its Bluetooth settings open.")
                        .foregroundStyle(.secondary)
                }
                ForEach(candidates) { device in
                    Button {
                        hub.haptic()
                        connector.connect(device.id, name: device.name ?? "Computer")
                    } label: {
                        HostRow(name: device.name ?? "Unnamed device",
                                detail: device.isApple ? "Apple device" : nil,
                                symbol: device.isApple ? "apple.logo" : "dot.radiowaves.left.and.right",
                                rssi: device.rssi)
                    }
                    .tint(.primary)
                }
                Toggle("Show unnamed devices", isOn: $showAll)
            } header: {
                HStack {
                    Text("Nearby")
                    if connector.isScanning { ProgressView().controlSize(.small) }
                }
            }
        }
        .navigationTitle("Connect from iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { connector.startScanning() }
        .onDisappear { connector.stopScanning() }
    }

    private var candidates: [HostConnector.Nearby] {
        connector.visibleNearby.filter { showAll || $0.name != nil }
    }

    private func detail(for id: UUID) -> String {
        switch connector.links[id] {
        case .connecting: "Waiting for it to accept…"
        case .linked: hub.status.isConnected ? "Connected from iPhone" : "Linked — waiting for the computer to start Twiddle's keyboard and mouse"
        case .handingOff: "Handing over to the computer…"
        case .handedOff: "Connected — the computer took over"
        case let .failed(why): why
        case nil: hub.status.isConnected ? "Connected" : "Not connected"
        }
    }
}

private struct HostRow: View {
    var name: String
    var detail: String?
    var symbol: String
    var rssi: Int?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 26)
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let rssi {
                Image(systemName: "cellularbars", variableValue: Double(min(max(rssi + 95, 0), 50)) / 50)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Signal \(rssi) dBm")
            }
        }
    }
}
