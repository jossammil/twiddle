import HIDKit
import Observation
import UIKit

/// The one place the UI sends input through. Applies sticky modifiers,
/// plays macros, and forwards events to the active transport.
@Observable
final class InputHub {
    enum ModifierState { case off, once, locked }

    let settings: AppSettings
    let bluetooth: BLEHIDTransport
    /// Wi-Fi: the computer's built-in screen sharing.
    let wifi = VNCTransport()
    /// Connects from the phone to computers that won't pair from their side.
    let connector = HostConnector()
    let simulated: SimulatedTransport?
    /// What Twiddle remembers about each device it has controlled.
    let profiles = DeviceProfiles()
    /// Texts read off a screen or pasted in, for this session only.
    let clips = Clips()
    /// A device seen for the first time, waiting to be named.
    var newDeviceID: String?

    /// Modifiers applied to the next key or click only.
    private(set) var oneShot: Modifiers = []
    /// Modifiers held down until tapped again.
    private(set) var locked: Modifiers = []
    private(set) var isRunningMacro = false
    private(set) var lastNotice: String?
    /// The layout editor is open over the main screen.
    var editingLayout = false

    @ObservationIgnored private var macroTask: Task<Void, Never>?
    @ObservationIgnored private let impact = UIImpactFeedbackGenerator(style: .light)

    init(settings: AppSettings) {
        self.settings = settings
        bluetooth = BLEHIDTransport(advertisedName: settings.advertisedName)
        #if targetEnvironment(simulator)
        simulated = SimulatedTransport()
        #else
        simulated = nil
        #endif
        let connector = connector
        bluetooth.onHostsChanged = { connector.hostsChanged($0) }
        bluetooth.stayVisible = settings.stayVisible
        bluetooth.onActiveHostChanged = { [weak self] in self?.activeHostChanged($0) }
        simulated?.onActiveHostChanged = { [weak self] in self?.activeHostChanged($0) }
    }

    // MARK: Devices

    /// The transport in use, if it can hold several devices at once.
    var multiHost: MultiHostTransport? { transport as? MultiHostTransport }

    var activeProfile: DeviceProfile? {
        multiHost?.activeHostID.flatMap { profiles[$0] }
    }

    /// The connection pill: the device's name once it has one.
    var statusLabel: String {
        guard status.isConnected, let multiHost, let profile = activeProfile else { return status.label }
        let others = multiHost.hosts.count - 1
        return others > 0 ? "\(profile.name) +\(others)" : profile.name
    }

    /// Make the next connected device the one that gets input.
    func switchToNextDevice() {
        guard let multiHost, multiHost.hosts.count > 1 else {
            notice("Only one device is connected")
            return
        }
        let ids = multiHost.hosts.map(\.id)
        let next = ids.firstIndex(of: multiHost.activeHostID ?? "").map { ids[($0 + 1) % ids.count] } ?? ids[0]
        activate(next)
    }

    /// The saved profile for a device, or a fresh one (saved only if the user saves it).
    func profile(for id: String) -> DeviceProfile {
        profiles[id] ?? freshProfile(for: id)
    }

    /// A first guess for a device never seen before, from what the dongle knows about it.
    private func freshProfile(for id: String) -> DeviceProfile {
        var name = profiles.unusedName()
        var platform = settings.platform
        if let dongle = bluetooth.dongle(for: id) {
            switch BLEHIDTransport.dongleOutput(id) {
            case .usb:
                name = "Dongle USB"
            case .bluetooth:
                let reported = dongle.status?.bluetoothName ?? "Bluetooth device"
                name = reported
                let lower = reported.lowercased()
                if lower.contains("quest") || lower.contains("oculus") || lower.contains("meta") {
                    platform = .quest
                } else if lower.contains("tv") || lower.contains("chromecast") || lower.contains("android") {
                    platform = .androidTV
                }
            default:
                name = "USB dongle"
            }
            if profiles.all.contains(where: { $0.name == name }) { name += " \(profiles.all.count + 1)" }
        }
        return DeviceProfile(id: id, name: name, platform: platform, layoutID: settings.activeLayoutID,
                             pointerSpeed: settings.pointerSpeed, scrollSpeed: settings.scrollSpeed)
    }

    func activate(_ id: String) {
        haptic()
        multiHost?.activate(id)
    }

    private func activeHostChanged(_ id: String?) {
        guard let id else { return }
        if var profile = profiles[id] {
            profile.lastUsed = .now
            profiles[id] = profile
            apply(profile)
            if (multiHost?.hosts.count ?? 0) > 1 { notice("Now controlling \(profile.name)") }
        } else {
            let profile = freshProfile(for: id)
            profiles[id] = profile
            apply(profile)
            newDeviceID = id
        }
    }

    private func apply(_ profile: DeviceProfile) {
        if settings.platform != profile.platform { settings.platform = profile.platform }
        if let layout = profile.layoutID, layout != settings.activeLayoutID,
           settings.layouts.contains(where: { $0.id == layout }) {
            settings.activeLayoutID = layout
        }
        if let speed = profile.pointerSpeed, speed != settings.pointerSpeed { settings.pointerSpeed = speed }
        if let speed = profile.scrollSpeed, speed != settings.scrollSpeed { settings.scrollSpeed = speed }
    }

    /// Settings changed while a device is in use become that device's.
    func rememberForActiveDevice() {
        guard let id = multiHost?.activeHostID, var profile = profiles[id] else { return }
        profile.platform = settings.platform
        profile.layoutID = settings.activeLayoutID
        profile.pointerSpeed = settings.pointerSpeed
        profile.scrollSpeed = settings.scrollSpeed
        if profile != profiles[id] { profiles[id] = profile }
    }

    var transport: InputTransport {
        if settings.transport == .wifi { return wifi }
        if let simulated { return simulated }
        return bluetooth
    }

    var status: TransportStatus { transport.status }

    func start() {
        applyTransport()
    }

    /// Starts the chosen connection and stops the other.
    func applyTransport() {
        if settings.transport == .wifi {
            (simulated as InputTransport?)?.stop()
            if simulated == nil { bluetooth.stop() }
            wifi.speed = settings.wifiSpeed
            wifi.configure(settings.wifiTarget)
            wifi.start()
        } else {
            wifi.stop()
            transport.start()
            if simulated == nil { connector.start() }
        }
    }

    // MARK: Raw

    func send(_ events: [InputEvent]) {
        guard !events.isEmpty else { return }
        bluetooth.motionRate = settings.motionRate
        if wifi.speed != settings.wifiSpeed { wifi.speed = settings.wifiSpeed }
        transport.send(events)
    }

    func haptic(_ intensity: CGFloat = 0.7) {
        guard settings.haptics else { return }
        impact.impactOccurred(intensity: intensity)
    }

    // MARK: Modifiers

    func state(of modifier: Modifiers) -> ModifierState {
        if locked.contains(modifier) { return .locked }
        if oneShot.contains(modifier) { return .once }
        return .off
    }

    /// Tap: on for the next key. Tap again: lock (held down). Tap again: off.
    func toggle(_ modifier: Modifiers) {
        haptic(0.5)
        switch state(of: modifier) {
        case .off:
            oneShot.insert(modifier)
        case .once:
            oneShot.remove(modifier)
            locked.insert(modifier)
            send(modifier.usages.map { .key($0, down: true) })
        case .locked:
            locked.remove(modifier)
            send(modifier.usages.map { .key($0, down: false) })
        }
    }

    /// Wraps `events` in the pending one-shot modifiers and clears them.
    private func withOneShot(_ events: [InputEvent]) -> [InputEvent] {
        let mods = oneShot.subtracting(locked)
        guard !mods.isEmpty else { return events }
        oneShot = []
        return mods.usages.map { .key($0, down: true) } + events + mods.usages.reversed().map { .key($0, down: false) }
    }

    // MARK: Keys & buttons

    func tap(_ key: KeyUsage, _ modifiers: Modifiers = []) {
        haptic()
        send(withOneShot(KeyCombo(modifiers, key).events))
    }

    func combo(_ combo: KeyCombo) {
        haptic()
        send(withOneShot(combo.events))
    }

    func perform(_ action: SystemAction) {
        guard let steps = action.steps(for: settings.platform) else {
            notice("\(action.title) isn't available on \(settings.platform.displayName)")
            return
        }
        haptic()
        send(withOneShot(MacroPlan.immediateEvents(steps, platform: settings.platform)))
    }

    /// Hold a key down (host auto-repeats) — pair with `keyUp`.
    func keyDown(_ key: KeyUsage) {
        haptic()
        let mods = oneShot.subtracting(locked)
        send(mods.usages.map { .key($0, down: true) } + [.key(key, down: true)])
    }

    func keyUp(_ key: KeyUsage) {
        let mods = oneShot.subtracting(locked)
        oneShot = []
        send([.key(key, down: false)] + mods.usages.reversed().map { .key($0, down: false) })
    }

    func button(_ button: MouseButton, down: Bool) {
        if down {
            haptic()
            let mods = oneShot.subtracting(locked)
            send(mods.usages.map { .key($0, down: true) } + [.button(button, down: true)])
        } else {
            let mods = oneShot.subtracting(locked)
            oneShot = []
            send([.button(button, down: false)] + mods.usages.reversed().map { .key($0, down: false) })
        }
    }

    func media(_ key: MediaKey) {
        haptic()
        send(InputEvent.press(key.usage))
    }

    func system(_ control: SystemControl) {
        haptic()
        send([.system(control, down: true), .system(control, down: false)])
    }

    // MARK: Text & macros

    func type(_ text: String) {
        let (events, skipped) = KeyMap.events(typing: text)
        // A single key typed after tapping ⌘/⌃/⌥ becomes a shortcut (⌘ then "c" → ⌘C).
        send(text.count == 1 ? withOneShot(events) : events)
        if skipped > 0 {
            notice("Skipped \(skipped) character\(skipped == 1 ? "" : "s") that can't be typed")
        }
    }

    func run(_ steps: [MacroStep]) {
        haptic()
        macroTask?.cancel()
        let plan = MacroPlan.expand(steps, platform: settings.platform)
        isRunningMacro = true
        macroTask = Task { [weak self] in
            for item in plan {
                guard let self, !Task.isCancelled else { break }
                switch item {
                case let .events(events):
                    self.send(events)
                    try? await Task.sleep(for: .milliseconds(25))
                case let .wait(ms):
                    try? await Task.sleep(for: .milliseconds(ms))
                }
            }
            self?.isRunningMacro = false
        }
    }

    func cancelMacro() {
        macroTask?.cancel()
        send([.releaseAll])
        isRunningMacro = false
    }

    /// Lets go of everything (app backgrounded, view gone).
    func releaseAll() {
        macroTask?.cancel()
        oneShot = []
        locked = []
        send([.releaseAll])
    }

    func notice(_ text: String) {
        lastNotice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.lastNotice == text { self?.lastNotice = nil }
        }
    }
}
