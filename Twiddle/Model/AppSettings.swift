import Foundation
import HIDKit
import Observation

/// User preferences, persisted in UserDefaults.
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var platform: HostPlatform { didSet { save(platform.rawValue, "platform") } }
    var pointerSpeed: Double { didSet { save(pointerSpeed, "pointerSpeed") } }
    var acceleration: Bool { didSet { save(acceleration, "acceleration") } }
    var scrollSpeed: Double { didSet { save(scrollSpeed, "scrollSpeed") } }
    var naturalScroll: Bool { didSet { save(naturalScroll, "naturalScroll") } }
    var scrollInertia: Bool { didSet { save(scrollInertia, "scrollInertia") } }
    var tapToClick: Bool { didSet { save(tapToClick, "tapToClick") } }
    var multiFingerGestures: Bool { didSet { save(multiFingerGestures, "multiFingerGestures") } }
    var pinchToZoom: Bool { didSet { save(pinchToZoom, "pinchToZoom") } }
    var airMouseSpeed: Double { didSet { save(airMouseSpeed, "airMouseSpeed") } }
    var haptics: Bool { didSet { save(haptics, "haptics") } }
    var keepAwake: Bool { didSet { save(keepAwake, "keepAwake") } }
    var advertisedName: String { didSet { save(advertisedName, "advertisedName") } }
    var transport: TransportKind { didSet { save(transport.rawValue, "transport") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let platform = HostPlatform(rawValue: defaults.string(forKey: "platform") ?? "") ?? .mac
        self.platform = platform
        pointerSpeed = defaults.object(forKey: "pointerSpeed") as? Double ?? 1.6
        acceleration = defaults.object(forKey: "acceleration") as? Bool ?? true
        scrollSpeed = defaults.object(forKey: "scrollSpeed") as? Double ?? 0.12
        naturalScroll = defaults.object(forKey: "naturalScroll") as? Bool ?? true
        scrollInertia = defaults.object(forKey: "scrollInertia") as? Bool ?? true
        tapToClick = defaults.object(forKey: "tapToClick") as? Bool ?? true
        multiFingerGestures = defaults.object(forKey: "multiFingerGestures") as? Bool ?? true
        pinchToZoom = defaults.object(forKey: "pinchToZoom") as? Bool ?? true
        airMouseSpeed = defaults.object(forKey: "airMouseSpeed") as? Double ?? 1.0
        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
        keepAwake = defaults.object(forKey: "keepAwake") as? Bool ?? true
        advertisedName = defaults.string(forKey: "advertisedName") ?? "Twiddle"
        transport = TransportKind(rawValue: defaults.string(forKey: "transport") ?? "") ?? .bluetooth
    }

    var gestureSettings: GestureSettings {
        var s = GestureSettings()
        s.pointerSpeed = pointerSpeed
        s.acceleration = acceleration
        s.scrollSpeed = scrollSpeed
        s.naturalScroll = naturalScroll
        s.scrollInertia = scrollInertia
        s.tapToClick = tapToClick
        s.multiFingerGestures = multiFingerGestures
        s.pinchToZoom = pinchToZoom
        s.platform = platform
        return s
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }
}
