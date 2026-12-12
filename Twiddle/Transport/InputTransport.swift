import Foundation
import HIDKit

/// Where input goes: Bluetooth HID, Wi-Fi (VNC), or a log in the simulator.
enum TransportKind: String, CaseIterable, Identifiable, Codable {
    case bluetooth, wifi

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bluetooth: "Bluetooth"
        case .wifi: "Wi-Fi"
        }
    }

    var symbol: String {
        switch self {
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .wifi: "wifi"
        }
    }
}

enum TransportStatus: Equatable {
    case off
    case unavailable(String)
    case unauthorized
    /// Advertising and waiting for a computer to pair or reconnect.
    case waiting
    case connecting(String)
    case connected(String)
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .off: "Off"
        case let .unavailable(why): why
        case .unauthorized: "Bluetooth permission needed"
        case .waiting: "Ready to pair"
        case let .connecting(name): "Connecting to \(name)…"
        case let .connected(name): name
        case let .failed(why): why
        }
    }
}

@MainActor
protocol InputTransport: AnyObject {
    var kind: TransportKind { get }
    var status: TransportStatus { get }
    func start()
    func stop()
    func send(_ events: [InputEvent])
}

/// A device connected to the phone at the same time as others.
struct ConnectedHost: Identifiable, Equatable {
    /// Stable across connections: "ble:<central UUID>".
    let id: String
    let since: Date
}

/// A transport that can stay connected to several devices and send to one at a time.
@MainActor
protocol MultiHostTransport: InputTransport {
    var hosts: [ConnectedHost] { get }
    var activeHostID: String? { get }
    /// Called when the device getting input changes (nil: none connected).
    var onActiveHostChanged: ((String?) -> Void)? { get set }
    /// Let go of everything on the current device and send to `id` from now on.
    func activate(_ id: String)
}
