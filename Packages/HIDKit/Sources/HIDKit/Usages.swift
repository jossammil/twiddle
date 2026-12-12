/// HID usage constants used by Twiddle.
///
/// Values come from the USB HID Usage Tables (Keyboard/Keypad page 0x07,
/// Consumer page 0x0C, Generic Desktop page 0x01).

/// A key on the Keyboard/Keypad usage page (0x07).
public struct KeyUsage: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public init(_ raw: UInt8) { self.rawValue = raw }

    public var isModifier: Bool { (0xE0...0xE7).contains(rawValue) }

    /// Bit in the keyboard report's modifier byte, if this is a modifier key.
    public var modifierBit: Modifiers? {
        guard isModifier else { return nil }
        return Modifiers(rawValue: 1 << (rawValue - 0xE0))
    }

    // Letters
    public static let a = KeyUsage(0x04), b = KeyUsage(0x05), c = KeyUsage(0x06), d = KeyUsage(0x07)
    public static let e = KeyUsage(0x08), f = KeyUsage(0x09), g = KeyUsage(0x0A), h = KeyUsage(0x0B)
    public static let i = KeyUsage(0x0C), j = KeyUsage(0x0D), k = KeyUsage(0x0E), l = KeyUsage(0x0F)
    public static let m = KeyUsage(0x10), n = KeyUsage(0x11), o = KeyUsage(0x12), p = KeyUsage(0x13)
    public static let q = KeyUsage(0x14), r = KeyUsage(0x15), s = KeyUsage(0x16), t = KeyUsage(0x17)
    public static let u = KeyUsage(0x18), v = KeyUsage(0x19), w = KeyUsage(0x1A), x = KeyUsage(0x1B)
    public static let y = KeyUsage(0x1C), z = KeyUsage(0x1D)
    // Digits
    public static let digit1 = KeyUsage(0x1E), digit2 = KeyUsage(0x1F), digit3 = KeyUsage(0x20)
    public static let digit4 = KeyUsage(0x21), digit5 = KeyUsage(0x22), digit6 = KeyUsage(0x23)
    public static let digit7 = KeyUsage(0x24), digit8 = KeyUsage(0x25), digit9 = KeyUsage(0x26)
    public static let digit0 = KeyUsage(0x27)
    // Control
    public static let returnKey = KeyUsage(0x28), escape = KeyUsage(0x29), backspace = KeyUsage(0x2A)
    public static let tab = KeyUsage(0x2B), space = KeyUsage(0x2C)
    // Punctuation (US ANSI positions)
    public static let minus = KeyUsage(0x2D), equal = KeyUsage(0x2E)
    public static let leftBracket = KeyUsage(0x2F), rightBracket = KeyUsage(0x30)
    public static let backslash = KeyUsage(0x31), semicolon = KeyUsage(0x33)
    public static let quote = KeyUsage(0x34), grave = KeyUsage(0x35)
    public static let comma = KeyUsage(0x36), period = KeyUsage(0x37), slash = KeyUsage(0x38)
    public static let capsLock = KeyUsage(0x39)
    // Function keys
    public static let f1 = KeyUsage(0x3A), f2 = KeyUsage(0x3B), f3 = KeyUsage(0x3C), f4 = KeyUsage(0x3D)
    public static let f5 = KeyUsage(0x3E), f6 = KeyUsage(0x3F), f7 = KeyUsage(0x40), f8 = KeyUsage(0x41)
    public static let f9 = KeyUsage(0x42), f10 = KeyUsage(0x43), f11 = KeyUsage(0x44), f12 = KeyUsage(0x45)
    public static let printScreen = KeyUsage(0x46), scrollLock = KeyUsage(0x47), pause = KeyUsage(0x48)
    public static let insert = KeyUsage(0x49), home = KeyUsage(0x4A), pageUp = KeyUsage(0x4B)
    public static let deleteForward = KeyUsage(0x4C), end = KeyUsage(0x4D), pageDown = KeyUsage(0x4E)
    public static let rightArrow = KeyUsage(0x4F), leftArrow = KeyUsage(0x50)
    public static let downArrow = KeyUsage(0x51), upArrow = KeyUsage(0x52)
    public static let f13 = KeyUsage(0x68), f14 = KeyUsage(0x69), f15 = KeyUsage(0x6A)
    public static let f16 = KeyUsage(0x6B), f17 = KeyUsage(0x6C), f18 = KeyUsage(0x6D)
    public static let f19 = KeyUsage(0x6E), f20 = KeyUsage(0x6F)
    /// The Windows/Android "menu" key.
    public static let application = KeyUsage(0x65)
    // Modifiers
    public static let leftControl = KeyUsage(0xE0), leftShift = KeyUsage(0xE1)
    public static let leftAlt = KeyUsage(0xE2), leftGUI = KeyUsage(0xE3)
    public static let rightControl = KeyUsage(0xE4), rightShift = KeyUsage(0xE5)
    public static let rightAlt = KeyUsage(0xE6), rightGUI = KeyUsage(0xE7)
}

/// Keyboard report modifier byte. Bit order matches usages 0xE0...0xE7.
public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
    public var rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let control = Modifiers(rawValue: 1 << 0)
    public static let shift = Modifiers(rawValue: 1 << 1)
    /// Option on macOS, Alt on Windows/Linux.
    public static let option = Modifiers(rawValue: 1 << 2)
    /// Command on macOS, Windows key on Windows, Super on Linux.
    public static let command = Modifiers(rawValue: 1 << 3)
    public static let rightControl = Modifiers(rawValue: 1 << 4)
    public static let rightShift = Modifiers(rawValue: 1 << 5)
    public static let rightOption = Modifiers(rawValue: 1 << 6)
    public static let rightCommand = Modifiers(rawValue: 1 << 7)

    /// Left-hand modifier usages for each set bit, in a stable press order.
    public var usages: [KeyUsage] {
        (0..<8).compactMap { bit in
            rawValue & (1 << bit) != 0 ? KeyUsage(0xE0 + UInt8(bit)) : nil
        }
    }

    /// Short display string, using the macOS glyphs (⌃⌥⇧⌘).
    public var glyphs: String {
        var s = ""
        if contains(.control) || contains(.rightControl) { s += "⌃" }
        if contains(.option) || contains(.rightOption) { s += "⌥" }
        if contains(.shift) || contains(.rightShift) { s += "⇧" }
        if contains(.command) || contains(.rightCommand) { s += "⌘" }
        return s
    }
}

/// Usages on the Consumer page (0x0C).
public struct ConsumerUsage: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public init(_ raw: UInt16) { self.rawValue = raw }

    public static let brightnessUp = ConsumerUsage(0x006F)
    public static let brightnessDown = ConsumerUsage(0x0070)
    public static let doNotDisturb = ConsumerUsage(0x009B)
    public static let nextTrack = ConsumerUsage(0x00B5)
    public static let previousTrack = ConsumerUsage(0x00B6)
    public static let stop = ConsumerUsage(0x00B7)
    public static let eject = ConsumerUsage(0x00B8)
    public static let playPause = ConsumerUsage(0x00CD)
    public static let voiceCommand = ConsumerUsage(0x00CF)
    public static let mute = ConsumerUsage(0x00E2)
    public static let volumeUp = ConsumerUsage(0x00E9)
    public static let volumeDown = ConsumerUsage(0x00EA)
    public static let search = ConsumerUsage(0x0221)
    public static let showAllWindows = ConsumerUsage(0x029F)
    public static let showAllApplications = ConsumerUsage(0x02A2)
    public static let keyboardBrightnessUp = ConsumerUsage(0x0079)
    public static let keyboardBrightnessDown = ConsumerUsage(0x007A)
    // Remote-control and Android keys.
    public static let power = ConsumerUsage(0x0030)
    public static let menu = ConsumerUsage(0x0040)
    public static let channelUp = ConsumerUsage(0x009C)
    public static let channelDown = ConsumerUsage(0x009D)
    public static let fastForward = ConsumerUsage(0x00B3)
    public static let rewind = ConsumerUsage(0x00B4)
    /// AC Home: Home on Android.
    public static let acHome = ConsumerUsage(0x0223)
    /// AC Back: Back on Android.
    public static let acBack = ConsumerUsage(0x0224)
    public static let acForward = ConsumerUsage(0x0225)
}

/// Generic Desktop system control usages (0x81 power down, 0x82 sleep, 0x83 wake up).
public enum SystemControl: UInt8, Sendable, Codable, CaseIterable {
    case powerDown = 0
    case sleep = 1
    case wakeUp = 2

    public var bit: UInt8 { 1 << rawValue }
}

public enum MouseButton: Int, Sendable, Codable, CaseIterable {
    case left = 0, right = 1, middle = 2, back = 3, forward = 4

    public var bit: UInt8 { 1 << UInt8(rawValue) }
}
