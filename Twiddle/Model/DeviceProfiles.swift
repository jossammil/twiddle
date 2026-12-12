import Foundation
import HIDKit
import Observation

/// What Twiddle remembers about one device it controls: what to call it, what
/// kind of device it is, and the layout and speeds used with it.
struct DeviceProfile: Codable, Identifiable, Hashable {
    /// The host id from the transport, e.g. "ble:<UUID>".
    var id: String
    var name: String
    var platform: HostPlatform
    var layoutID: UUID?
    var pointerSpeed: Double?
    var scrollSpeed: Double?
    var lastUsed: Date = .now
}

/// Saved device profiles, kept in UserDefaults.
@Observable
final class DeviceProfiles {
    private(set) var all: [DeviceProfile] {
        didSet { defaults.set(try? JSONEncoder().encode(all), forKey: Self.key) }
    }
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "deviceProfiles"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([DeviceProfile].self, from: $0) } ?? []
    }

    subscript(id: String) -> DeviceProfile? {
        get { all.first { $0.id == id } }
        set {
            if let newValue {
                if let i = all.firstIndex(where: { $0.id == id }) { all[i] = newValue } else { all.append(newValue) }
            } else {
                all.removeAll { $0.id == id }
            }
        }
    }

    /// A name not used by another profile: "Device 2", "Device 3", …
    func unusedName() -> String {
        var n = all.count + 1
        while all.contains(where: { $0.name == "Device \(n)" }) { n += 1 }
        return "Device \(n)"
    }
}
