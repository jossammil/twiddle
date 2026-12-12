import Foundation
import HIDKit
import Observation
import UIKit

/// Which way the screen faces. Locking matters when the phone lies flat on a
/// desk, where iOS can't tell which way is up.
enum OrientationLock: String, CaseIterable, Identifiable {
    case auto, portrait
    /// Camera on the left (UIKit calls this landscape right: home side on the right).
    case landscapeCameraLeft
    /// Camera on the right.
    case landscapeCameraRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Rotate automatically"
        case .portrait: "Portrait"
        case .landscapeCameraLeft: "Landscape, camera on left"
        case .landscapeCameraRight: "Landscape, camera on right"
        }
    }

    var symbol: String {
        switch self {
        case .auto: "arrow.triangle.2.circlepath"
        case .portrait: "iphone"
        case .landscapeCameraLeft, .landscapeCameraRight: "iphone.landscape"
        }
    }

    var isLandscape: Bool { self == .landscapeCameraLeft || self == .landscapeCameraRight }

    var mask: UIInterfaceOrientationMask {
        switch self {
        case .auto: .allButUpsideDown
        case .portrait: .portrait
        case .landscapeCameraLeft: .landscapeRight
        case .landscapeCameraRight: .landscapeLeft
        }
    }
}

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
    /// How long app tiles wait for the search box to open, in milliseconds.
    var launcherWait: Double { didSet { save(launcherWait, "launcherWait") } }
    var edgeScroll: EdgeScroll { didSet { save(edgeScroll.rawValue, "edgeScroll") } }
    var edgeWidth: Double { didSet { save(edgeWidth, "edgeWidth") } }
    var bottomEdgeHorizontal: Bool { didSet { save(bottomEdgeHorizontal, "bottomEdgeHorizontal") } }
    /// Gestures the user reassigned.
    var gestureBindings: [TrackpadGesture: GestureAction] {
        didSet { defaults.set(try? JSONEncoder().encode(gestureBindings), forKey: "gestureBindings") }
    }
    var airMouseSpeed: Double { didSet { save(airMouseSpeed, "airMouseSpeed") } }
    var haptics: Bool { didSet { save(haptics, "haptics") } }
    var keepAwake: Bool { didSet { save(keepAwake, "keepAwake") } }
    /// Keep advertising while connected, so a second device can connect too.
    var stayVisible: Bool { didSet { save(stayVisible, "stayVisible") } }
    var advertisedName: String { didSet { save(advertisedName, "advertisedName") } }
    var transport: TransportKind { didSet { save(transport.rawValue, "transport") } }
    /// Most pointer reports per second over Bluetooth; -1 = automatic, 0 = no limit.
    var motionRate: Double { didSet { save(motionRate, "motionRate2") } }
    var showLinkStats: Bool { didSet { save(showLinkStats, "showLinkStats") } }
    var orientation: OrientationLock { didSet { save(orientation.rawValue, "orientation") } }
    /// The landscape side the orientation button goes to.
    var lastLandscape: OrientationLock { didSet { save(lastLandscape.rawValue, "lastLandscape") } }
    var updateChannel: UpdateChannel { didSet { save(updateChannel.rawValue, "updateChannel") } }
    var autoCheckUpdates: Bool { didSet { save(autoCheckUpdates, "autoCheckUpdates") } }
    /// The computer to control over Wi-Fi (password kept in the Keychain).
    var wifiTarget: VNCTarget? {
        didSet { defaults.set(wifiTarget.flatMap { try? JSONEncoder().encode($0) }, forKey: "wifiTarget") }
    }
    /// Screen pixels per unit of motion over Wi-Fi.
    var wifiSpeed: Double { didSet { save(wifiSpeed, "wifiSpeed") } }
    /// Saved screen layouts; edits to the active one apply live.
    var layouts: [ScreenLayout] {
        didSet { defaults.set(try? JSONEncoder().encode(layouts), forKey: "layouts") }
    }
    var activeLayoutID: UUID { didSet { save(activeLayoutID.uuidString, "activeLayoutID") } }

    /// The layout in use. Setting it updates the saved copy.
    var layout: ScreenLayout {
        get { layouts.first { $0.id == activeLayoutID } ?? layouts.first ?? ScreenLayout.Preset.padLeft.layout }
        set {
            if let i = layouts.firstIndex(where: { $0.id == newValue.id }) {
                layouts[i] = newValue
            } else {
                layouts.append(newValue)
            }
            activeLayoutID = newValue.id
        }
    }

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
        launcherWait = defaults.object(forKey: "launcherWait") as? Double ?? 600
        edgeScroll = EdgeScroll(rawValue: defaults.string(forKey: "edgeScroll") ?? "") ?? .off
        edgeWidth = defaults.object(forKey: "edgeWidth") as? Double ?? 36
        bottomEdgeHorizontal = defaults.object(forKey: "bottomEdgeHorizontal") as? Bool ?? false
        gestureBindings = defaults.data(forKey: "gestureBindings")
            .flatMap { try? JSONDecoder().decode([TrackpadGesture: GestureAction].self, from: $0) } ?? [:]
        airMouseSpeed = defaults.object(forKey: "airMouseSpeed") as? Double ?? 1.0
        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
        keepAwake = defaults.object(forKey: "keepAwake") as? Bool ?? true
        stayVisible = defaults.object(forKey: "stayVisible") as? Bool ?? true
        advertisedName = defaults.string(forKey: "advertisedName") ?? "Twiddle"
        transport = TransportKind(rawValue: defaults.string(forKey: "transport") ?? "") ?? .bluetooth
        // Key renamed when Auto became the default, so earlier fixed choices start over.
        motionRate = defaults.object(forKey: "motionRate2") as? Double ?? -1
        showLinkStats = defaults.object(forKey: "showLinkStats") as? Bool ?? false
        orientation = OrientationLock(rawValue: defaults.string(forKey: "orientation") ?? "") ?? .portrait
        lastLandscape = OrientationLock(rawValue: defaults.string(forKey: "lastLandscape") ?? "") ?? .landscapeCameraLeft
        updateChannel = UpdateChannel(rawValue: defaults.string(forKey: "updateChannel") ?? "")
            ?? Updater.builtChannel ?? .nightly
        autoCheckUpdates = defaults.object(forKey: "autoCheckUpdates") as? Bool ?? true
        wifiTarget = defaults.data(forKey: "wifiTarget").flatMap { try? JSONDecoder().decode(VNCTarget.self, from: $0) }
        wifiSpeed = defaults.object(forKey: "wifiSpeed") as? Double ?? 1.0
        let saved = defaults.data(forKey: "layouts").flatMap { try? JSONDecoder().decode([ScreenLayout].self, from: $0) } ?? []
        let layouts = saved.isEmpty ? ScreenLayout.presets : saved
        self.layouts = layouts
        if saved.isEmpty {
            // Keep the presets' ids stable from now on, so the chosen layout survives a relaunch.
            defaults.set(try? JSONEncoder().encode(layouts), forKey: "layouts")
        }
        activeLayoutID = defaults.string(forKey: "activeLayoutID").flatMap(UUID.init(uuidString:))
            .flatMap { id in layouts.contains { $0.id == id } ? id : nil } ?? layouts[0].id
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
        s.edgeScroll = edgeScroll
        s.edgeWidth = edgeWidth
        s.bottomEdgeHorizontal = bottomEdgeHorizontal
        s.bindings = gestureBindings
        return s
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }
}
