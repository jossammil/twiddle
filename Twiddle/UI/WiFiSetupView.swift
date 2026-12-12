import Network
import Observation
import SwiftUI

/// Picks the computer for Wi-Fi mode and signs in to its screen sharing.
struct WiFiSetupView: View {
    @Environment(InputHub.self) private var hub
    @State private var browser = ScreenSharingBrowser()
    @State private var name = ""
    @State private var host = ""
    @State private var port = "5900"
    @State private var serviceName: String?
    @State private var username = ""
    @State private var password = ""
    @State private var loaded = false

    var body: some View {
        @Bindable var settings = hub.settings
        Form {
            Section {
                HStack {
                    StatusDot(status: hub.wifi.status)
                    Text(hub.wifi.status.label)
                    Spacer()
                    if case .failed = hub.wifi.status {
                        Button("Retry") { hub.wifi.reconnect() }
                    }
                }
                if let screen = hub.wifi.screen, hub.wifi.status.isConnected {
                    LabeledContent("Screen", value: "\(screen.width) × \(screen.height)")
                }
            }

            Section {
                if browser.services.isEmpty {
                    Text(browser.failure ?? "Looking for Macs with Screen Sharing on…")
                        .foregroundStyle(.secondary)
                }
                ForEach(browser.services, id: \.self) { service in
                    Button {
                        name = service
                        serviceName = service
                        host = ""
                    } label: {
                        HStack {
                            Label(service, systemImage: "desktopcomputer")
                            Spacer()
                            if serviceName == service && host.isEmpty {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    .tint(.primary)
                }
            } header: {
                Text("Nearby")
            } footer: {
                Text("Macs on this network with Screen Sharing turned on. If yours isn't listed, type its address below.")
            }

            Section("Computer") {
                LabeledContent("Name") {
                    TextField("My Mac", text: $name).multilineTextAlignment(.trailing)
                }
                LabeledContent("Address") {
                    TextField(serviceName.map { "\($0) (nearby)" } ?? "mac-name.local or 192.168.1.20", text: $host)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledContent("Port") {
                    TextField("5900", text: $port).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                }
                LabeledContent("User name") {
                    TextField("Mac account name", text: $username)
                        .multilineTextAlignment(.trailing)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledContent("Password") {
                    SecureField("Mac password", text: $password)
                        .multilineTextAlignment(.trailing)
                        .textContentType(.password)
                }
                Button("Save and Connect", systemImage: "link") { save() }
                    .disabled(host.isEmpty && serviceName == nil)
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pointer speed")
                    HStack {
                        Image(systemName: "tortoise").foregroundStyle(.secondary)
                        Slider(value: $settings.wifiSpeed, in: 0.3...4)
                        Image(systemName: "hare").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Over Wi-Fi the Mac doesn't add its own acceleration, so this may need a different setting from Bluetooth.")
            }

            Section("Set up the Mac once") {
                Text("On the Mac, open System Settings → General → Sharing and turn on Screen Sharing.")
                Text("Click ⓘ next to it and make sure your account is allowed. The user name is your Mac account name, as shown there.")
                Text("While Twiddle is connected the Mac shows a Screen Sharing icon in the menu bar. Media and volume keys don't work over Wi-Fi; use Bluetooth for those.")
            }
        }
        .navigationTitle("Wi-Fi")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            browser.start()
            guard !loaded else { return }
            loaded = true
            if let target = hub.settings.wifiTarget {
                name = target.name
                host = target.host
                port = String(target.port)
                serviceName = target.serviceName
                username = target.username
                password = target.password
            }
        }
        .onDisappear { browser.stop() }
    }

    private func save() {
        var target = hub.settings.wifiTarget ?? VNCTarget(name: "")
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        target.name = name.isEmpty ? (trimmedHost.isEmpty ? serviceName ?? "Mac" : trimmedHost) : name
        target.host = trimmedHost
        target.serviceName = trimmedHost.isEmpty ? serviceName : nil
        target.port = UInt16(port) ?? 5900
        target.username = username.trimmingCharacters(in: .whitespaces)
        target.password = password
        hub.settings.transport = .wifi
        if hub.settings.wifiTarget == target {
            hub.wifi.reconnect() // Same target; the password may have changed.
        } else {
            hub.settings.wifiTarget = target
        }
    }
}

/// Finds computers advertising screen sharing (`_rfb._tcp`) with Bonjour.
@Observable
final class ScreenSharingBrowser {
    private(set) var services: [String] = []
    private(set) var failure: String?
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_rfb._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let names = results.compactMap { result -> String? in
                if case let .service(name, _, _, _) = result.endpoint { return name }
                return nil
            }
            MainActor.assumeIsolated { self?.services = Array(Set(names)).sorted() }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case let .failed(error) = state {
                    self?.failure = "Can't look for computers: \(error.localizedDescription)"
                } else if case .waiting = state {
                    self?.failure = "Allow Local Network access for Twiddle (or the app it runs in) in iOS Settings → Privacy & Security → Local Network."
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}
