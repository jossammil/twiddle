/// A transport-neutral input event.
///
/// UI code emits these; a transport turns them into HID reports (Bluetooth,
/// USB dongle) or protocol messages (VNC).
public enum InputEvent: Sendable, Equatable {
    /// Press or release a key. Modifier keys are usages 0xE0...0xE7.
    case key(KeyUsage, down: Bool)
    /// Relative pointer motion in host pixels (fractions are accumulated).
    case move(dx: Double, dy: Double)
    case button(MouseButton, down: Bool)
    /// Scroll in wheel "clicks"; positive `dy` scrolls content up, positive `dx` scrolls right.
    case scroll(dx: Double, dy: Double)
    case consumer(ConsumerUsage, down: Bool)
    case system(SystemControl, down: Bool)
    /// Release every key and button.
    case releaseAll
}

/// A key plus modifiers, e.g. ⌘⇧4.
public struct KeyCombo: Hashable, Sendable, Codable {
    public var modifiers: Modifiers
    public var key: KeyUsage?

    public init(_ modifiers: Modifiers = [], _ key: KeyUsage?) {
        self.modifiers = modifiers
        self.key = key
    }

    /// Press modifiers, tap the key, release modifiers (reverse order).
    public var events: [InputEvent] {
        let mods = modifiers.usages
        var out: [InputEvent] = mods.map { .key($0, down: true) }
        if let key {
            out.append(.key(key, down: true))
            out.append(.key(key, down: false))
        }
        out += mods.reversed().map { .key($0, down: false) }
        return out
    }
}

public extension InputEvent {
    static func tap(_ key: KeyUsage, _ modifiers: Modifiers = []) -> [InputEvent] {
        KeyCombo(modifiers, key).events
    }

    static func click(_ button: MouseButton = .left, count: Int = 1) -> [InputEvent] {
        (0..<max(count, 1)).flatMap { _ in [InputEvent.button(button, down: true), .button(button, down: false)] }
    }

    static func press(_ usage: ConsumerUsage) -> [InputEvent] {
        [.consumer(usage, down: true), .consumer(usage, down: false)]
    }
}
