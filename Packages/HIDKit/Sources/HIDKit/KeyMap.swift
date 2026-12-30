/// Character ↔ key mappings for a US ANSI host keyboard layout.
///
/// HID sends physical key positions, so typed text is only correct when the
/// host uses a matching layout. Other layouts can be added as more tables.
public enum KeyMap {
    public struct Stroke: Equatable, Sendable {
        public var key: KeyUsage
        public var shift: Bool
    }

    private static let unshifted: [Character: KeyUsage] = {
        var map: [Character: KeyUsage] = [:]
        for (offset, ch) in "abcdefghijklmnopqrstuvwxyz".enumerated() {
            map[ch] = KeyUsage(0x04 + UInt8(offset))
        }
        for (offset, ch) in "1234567890".enumerated() {
            map[ch] = KeyUsage(0x1E + UInt8(offset))
        }
        let rest: [(Character, KeyUsage)] = [
            (" ", .space), ("\n", .returnKey), ("\r", .returnKey), ("\t", .tab),
            // Windows line breaks: two characters in the text, but one Character in Swift.
            ("\r\n", .returnKey),
            ("-", .minus), ("=", .equal), ("[", .leftBracket), ("]", .rightBracket),
            ("\\", .backslash), (";", .semicolon), ("'", .quote), ("`", .grave),
            (",", .comma), (".", .period), ("/", .slash),
        ]
        for (ch, key) in rest { map[ch] = key }
        return map
    }()

    private static let shifted: [Character: KeyUsage] = {
        var map: [Character: KeyUsage] = [:]
        for (offset, ch) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() {
            map[ch] = KeyUsage(0x04 + UInt8(offset))
        }
        for (offset, ch) in "!@#$%^&*()".enumerated() {
            map[ch] = KeyUsage(0x1E + UInt8(offset))
        }
        let rest: [(Character, KeyUsage)] = [
            ("_", .minus), ("+", .equal), ("{", .leftBracket), ("}", .rightBracket),
            ("|", .backslash), (":", .semicolon), ("\"", .quote), ("~", .grave),
            ("<", .comma), (">", .period), ("?", .slash),
        ]
        for (ch, key) in rest { map[ch] = key }
        return map
    }()

    /// Typographic characters iOS keyboards produce, folded to ASCII.
    private static let folds: [Character: Character] = [
        "‘": "'", "’": "'", "“": "\"", "”": "\"", "–": "-", "—": "-",
        "…": ".", "\u{00A0}": " ",
    ]

    public static func stroke(for character: Character) -> Stroke? {
        let ch = folds[character] ?? character
        if let key = unshifted[ch] { return Stroke(key: key, shift: false) }
        if let key = shifted[ch] { return Stroke(key: key, shift: true) }
        return nil
    }

    /// Events that type `text`. Characters with no key are skipped and reported in `skipped`.
    public static func events(typing text: String) -> (events: [InputEvent], skipped: Int) {
        var events: [InputEvent] = []
        var skipped = 0
        for ch in text {
            if ch == "…" {
                for _ in 0..<3 { events += InputEvent.tap(.period) }
                continue
            }
            guard let stroke = stroke(for: ch) else {
                skipped += 1
                continue
            }
            events += InputEvent.tap(stroke.key, stroke.shift ? .shift : [])
        }
        return (events, skipped)
    }

    // MARK: X11 keysyms (for the VNC transport)

    private static let keysyms: [UInt8: UInt32] = {
        var map: [UInt8: UInt32] = [:]
        for (ch, key) in unshifted where ch.isASCII && ch != "\n" && ch != "\r" && ch != "\r\n" && ch != "\t" {
            map[key.rawValue] = UInt32(ch.asciiValue!)
        }
        let special: [(KeyUsage, UInt32)] = [
            (.returnKey, 0xFF0D), (.escape, 0xFF1B), (.backspace, 0xFF08), (.tab, 0xFF09),
            (.capsLock, 0xFFE5), (.printScreen, 0xFF61), (.scrollLock, 0xFF14), (.pause, 0xFF13),
            (.insert, 0xFF63), (.home, 0xFF50), (.pageUp, 0xFF55), (.deleteForward, 0xFFFF),
            (.end, 0xFF57), (.pageDown, 0xFF56), (.rightArrow, 0xFF53), (.leftArrow, 0xFF51),
            (.downArrow, 0xFF54), (.upArrow, 0xFF52),
            (.leftControl, 0xFFE3), (.leftShift, 0xFFE1), (.leftAlt, 0xFFE9), (.leftGUI, 0xFFE7),
            (.rightControl, 0xFFE4), (.rightShift, 0xFFE2), (.rightAlt, 0xFFEA), (.rightGUI, 0xFFE8),
        ]
        for (key, sym) in special { map[key.rawValue] = sym }
        for n in 0..<12 { map[0x3A + UInt8(n)] = 0xFFBE + UInt32(n) }   // F1–F12
        for n in 0..<8 { map[0x68 + UInt8(n)] = 0xFFCA + UInt32(n) }    // F13–F20
        return map
    }()

    /// X11 keysym for a key, or nil if there is none.
    public static func keysym(for key: KeyUsage) -> UInt32? {
        keysyms[key.rawValue]
    }

    // MARK: Labels

    public static func label(for key: KeyUsage) -> String {
        switch key {
        case .returnKey: return "Return"
        case .escape: return "Esc"
        case .backspace: return "⌫"
        case .deleteForward: return "⌦"
        case .tab: return "Tab"
        case .space: return "Space"
        case .capsLock: return "Caps"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "PgUp"
        case .pageDown: return "PgDn"
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .insert: return "Ins"
        case .printScreen: return "PrtSc"
        case .leftControl, .rightControl: return "⌃"
        case .leftShift, .rightShift: return "⇧"
        case .leftAlt, .rightAlt: return "⌥"
        case .leftGUI, .rightGUI: return "⌘"
        default: break
        }
        if (0x3A...0x45).contains(key.rawValue) { return "F\(key.rawValue - 0x3A + 1)" }
        if (0x68...0x6F).contains(key.rawValue) { return "F\(key.rawValue - 0x68 + 13)" }
        if let ch = unshifted.first(where: { $0.value == key && $0.key != "\n" && $0.key != "\r" && $0.key != "\r\n" && $0.key != "\t" })?.key {
            return String(ch).uppercased()
        }
        return String(format: "0x%02X", key.rawValue)
    }

    /// Keys a macro editor can offer, in a sensible order.
    public static let pickerKeys: [KeyUsage] = {
        var keys: [KeyUsage] = (0x04...0x1D).map { KeyUsage($0) }           // A–Z
        keys += (0x1E...0x27).map { KeyUsage($0) }                          // 1–0
        keys += [.returnKey, .escape, .backspace, .deleteForward, .tab, .space,
                 .minus, .equal, .leftBracket, .rightBracket, .backslash, .semicolon,
                 .quote, .grave, .comma, .period, .slash,
                 .upArrow, .downArrow, .leftArrow, .rightArrow,
                 .home, .end, .pageUp, .pageDown, .insert, .printScreen, .capsLock]
        keys += (0x3A...0x45).map { KeyUsage($0) }                          // F1–F12
        keys += (0x68...0x6F).map { KeyUsage($0) }                          // F13–F20
        return keys
    }()
}
