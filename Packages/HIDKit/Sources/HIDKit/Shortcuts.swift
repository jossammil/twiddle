/// The kind of computer Twiddle is controlling. Shortcuts and scroll defaults depend on it.
public enum HostPlatform: String, CaseIterable, Codable, Sendable, Identifiable {
    case mac, windows, linux, ipad

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mac: "macOS"
        case .windows: "Windows"
        case .linux: "Linux / ChromeOS"
        case .ipad: "iPadOS"
        }
    }

    /// Whether the host's own default inverts the wheel ("natural" scrolling).
    public var defaultNaturalScroll: Bool { self == .mac || self == .ipad }

    /// The modifier used for app shortcuts (copy, paste, …).
    public var primary: Modifiers { self == .mac || self == .ipad ? .command : .control }
}

/// System actions with per-platform key combos.
public enum SystemAction: String, CaseIterable, Codable, Sendable {
    case missionControl, appWindows, nextSpace, previousSpace, showDesktop
    case zoomIn, zoomOut, search, appSwitcher, closeWindow, quitApp, screenshot, lockScreen
    case copy, paste, cut, undo, redo, selectAll, find, save, newTab

    public func combo(for platform: HostPlatform) -> KeyCombo {
        let p = platform.primary
        switch (self, platform) {
        case (.copy, _): return KeyCombo(p, .c)
        case (.paste, _): return KeyCombo(p, .v)
        case (.cut, _): return KeyCombo(p, .x)
        case (.undo, _): return KeyCombo(p, .z)
        case (.redo, .mac), (.redo, .ipad): return KeyCombo([.command, .shift], .z)
        case (.redo, _): return KeyCombo(.control, .y)
        case (.selectAll, _): return KeyCombo(p, .a)
        case (.find, _): return KeyCombo(p, .f)
        case (.save, _): return KeyCombo(p, .s)
        case (.newTab, _): return KeyCombo(p, .t)
        case (.zoomIn, _): return KeyCombo(p, .equal)
        case (.zoomOut, _): return KeyCombo(p, .minus)
        case (.closeWindow, .windows), (.closeWindow, .linux): return KeyCombo(.control, .w)
        case (.closeWindow, _): return KeyCombo(.command, .w)
        case (.quitApp, .windows), (.quitApp, .linux): return KeyCombo(.option, .f4)
        case (.quitApp, _): return KeyCombo(.command, .q)

        case (.missionControl, .mac): return KeyCombo(.control, .upArrow)
        case (.missionControl, .windows): return KeyCombo(.command, .tab)
        case (.missionControl, .linux): return KeyCombo(.command, nil)
        case (.missionControl, .ipad): return KeyCombo(.command, .upArrow)

        case (.appWindows, .mac): return KeyCombo(.control, .downArrow)
        case (.appWindows, _): return SystemAction.missionControl.combo(for: platform)

        case (.nextSpace, .mac): return KeyCombo(.control, .rightArrow)
        case (.nextSpace, .windows): return KeyCombo([.control, .command], .rightArrow)
        case (.nextSpace, .linux): return KeyCombo([.control, .option], .rightArrow)
        case (.nextSpace, .ipad): return KeyCombo(.command, .tab)

        case (.previousSpace, .mac): return KeyCombo(.control, .leftArrow)
        case (.previousSpace, .windows): return KeyCombo([.control, .command], .leftArrow)
        case (.previousSpace, .linux): return KeyCombo([.control, .option], .leftArrow)
        case (.previousSpace, .ipad): return KeyCombo([.command, .shift], .tab)

        case (.showDesktop, .mac): return KeyCombo(.command, .f3)
        case (.showDesktop, .ipad): return KeyCombo(.command, .h)
        case (.showDesktop, _): return KeyCombo(.command, .d)

        case (.search, .windows): return KeyCombo(.command, .s)
        case (.search, .linux): return KeyCombo(.command, nil)
        case (.search, _): return KeyCombo(.command, .space)

        case (.appSwitcher, .windows), (.appSwitcher, .linux): return KeyCombo(.option, .tab)
        case (.appSwitcher, _): return KeyCombo(.command, .tab)

        case (.screenshot, .mac): return KeyCombo([.command, .shift], .digit4)
        case (.screenshot, .ipad): return KeyCombo([.command, .shift], .digit4)
        case (.screenshot, .windows): return KeyCombo([.command, .shift], .s)
        case (.screenshot, .linux): return KeyCombo([], .printScreen)

        case (.lockScreen, .mac): return KeyCombo([.control, .command], .q)
        case (.lockScreen, .windows): return KeyCombo(.command, .l)
        case (.lockScreen, .linux): return KeyCombo(.command, .l)
        case (.lockScreen, .ipad): return KeyCombo([.control, .command], .q)
        }
    }
}
