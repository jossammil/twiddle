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

    /// Make the next connected device the one that gets input.
    func switchToNextDevice() {
        notice("Only one device is connected")
    }

    func notice(_ text: String) {
        lastNotice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.lastNotice == text { self?.lastNotice = nil }
        }
    }
}
