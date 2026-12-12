/// The kind of computer Twiddle is controlling. Shortcuts and scroll defaults depend on it.
public enum HostPlatform: String, CaseIterable, Codable, Sendable, Identifiable {
    case mac, windows, linux, ipad, quest, androidTV

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mac: "macOS"
        case .windows: "Windows"
        case .linux: "Linux / ChromeOS"
        case .ipad: "iPadOS"
        case .quest: "Meta Quest"
        case .androidTV: "Google TV / Android"
        }
    }

    public var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .windows: "pc"
        case .linux: "desktopcomputer"
        case .ipad: "ipad"
        case .quest: "visionpro"
        case .androidTV: "tv"
        }
    }

    /// Android-based: Home and Back are consumer keys, Ctrl is the shortcut modifier.
    public var isAndroid: Bool { self == .quest || self == .androidTV }

    /// Whether the host's own default inverts the wheel ("natural" scrolling).
    public var defaultNaturalScroll: Bool { self == .mac || self == .ipad }

    /// The modifier used for app shortcuts (copy, paste, …).
    public var primary: Modifiers { self == .mac || self == .ipad ? .command : .control }

    /// Whether the launcher can open apps by name through a search box.
    public var hasAppSearch: Bool { !isAndroid }
}

/// System actions with per-platform keys.
public enum SystemAction: String, CaseIterable, Codable, Sendable {
    case missionControl, appWindows, nextSpace, previousSpace, showDesktop
    case zoomIn, zoomOut, search, appSwitcher, closeWindow, quitApp, screenshot, lockScreen
    case copy, paste, cut, undo, redo, selectAll, find, save, newTab
    case home, back, forward, recents, menu, assistant
    case addressBar, reload, nextTab, previousTab, closeTab

    /// What to send on `platform`, or nil when it has no equivalent there.
    public func steps(for platform: HostPlatform) -> [MacroStep]? {
        if let usage = consumerUsage(for: platform) {
            return [.consumer(usage)]
        }
        return combo(for: platform).map { [.combo($0)] }
    }

    public func isAvailable(on platform: HostPlatform) -> Bool { steps(for: platform) != nil }

    private func consumerUsage(for platform: HostPlatform) -> ConsumerUsage? {
        switch (self, platform.isAndroid) {
        case (.home, true), (.showDesktop, true): .acHome
        case (.back, true): .acBack
        case (.menu, true): .menu
        case (.assistant, true): .voiceCommand
        case (.search, true): .search
        default: nil
        }
    }

    /// The key combo for `platform`, or nil when the action isn't a key combo there.
    public func combo(for platform: HostPlatform) -> KeyCombo? {
        let p = platform.primary
        let android = platform.isAndroid
        switch (self, platform) {
        case (.copy, _): return KeyCombo(p, .c)
        case (.paste, _): return KeyCombo(p, .v)
        case (.cut, _): return KeyCombo(p, .x)
        case (.undo, _): return KeyCombo(p, .z)
        case (.redo, .mac), (.redo, .ipad): return KeyCombo([.command, .shift], .z)
        case (.redo, _): return android ? KeyCombo([.control, .shift], .z) : KeyCombo(.control, .y)
        case (.selectAll, _): return KeyCombo(p, .a)
        case (.find, _): return KeyCombo(p, .f)
        case (.save, _): return android ? nil : KeyCombo(p, .s)
        case (.newTab, _): return KeyCombo(p, .t)
        case (.zoomIn, _): return KeyCombo(p, .equal)
        case (.zoomOut, _): return KeyCombo(p, .minus)
        case (.closeWindow, .mac), (.closeWindow, .ipad): return KeyCombo(.command, .w)
        case (.closeWindow, _): return KeyCombo(.control, .w)
        case (.quitApp, .mac), (.quitApp, .ipad): return KeyCombo(.command, .q)
        case (.quitApp, .windows), (.quitApp, .linux): return KeyCombo(.option, .f4)
        case (.quitApp, _): return nil

        case (.missionControl, .mac): return KeyCombo(.control, .upArrow)
        case (.missionControl, .windows): return KeyCombo(.command, .tab)
        case (.missionControl, .linux): return KeyCombo(.command, nil)
        case (.missionControl, .ipad): return KeyCombo(.command, .upArrow)
        case (.missionControl, _): return KeyCombo(.option, .tab)

        case (.appWindows, .mac): return KeyCombo(.control, .downArrow)
        case (.appWindows, _): return SystemAction.missionControl.combo(for: platform)

        case (.nextSpace, .mac): return KeyCombo(.control, .rightArrow)
        case (.nextSpace, .windows): return KeyCombo([.control, .command], .rightArrow)
        case (.nextSpace, .linux): return KeyCombo([.control, .option], .rightArrow)
        case (.nextSpace, .ipad): return KeyCombo(.command, .tab)
        case (.nextSpace, _): return nil

        case (.previousSpace, .mac): return KeyCombo(.control, .leftArrow)
        case (.previousSpace, .windows): return KeyCombo([.control, .command], .leftArrow)
        case (.previousSpace, .linux): return KeyCombo([.control, .option], .leftArrow)
        case (.previousSpace, .ipad): return KeyCombo([.command, .shift], .tab)
        case (.previousSpace, _): return nil

        case (.showDesktop, .mac): return KeyCombo(.command, .f3)
        case (.showDesktop, .ipad): return KeyCombo(.command, .h)
        case (.showDesktop, _): return android ? nil : KeyCombo(.command, .d)

        case (.search, .windows): return KeyCombo(.command, .s)
        case (.search, .linux): return KeyCombo(.command, nil)
        case (.search, .mac), (.search, .ipad): return KeyCombo(.command, .space)
        case (.search, _): return nil

        case (.appSwitcher, .mac), (.appSwitcher, .ipad): return KeyCombo(.command, .tab)
        case (.appSwitcher, _): return KeyCombo(.option, .tab)

        case (.screenshot, .mac), (.screenshot, .ipad): return KeyCombo([.command, .shift], .digit4)
        case (.screenshot, .windows): return KeyCombo([.command, .shift], .s)
        case (.screenshot, _): return KeyCombo([], .printScreen)

        case (.lockScreen, .mac), (.lockScreen, .ipad): return KeyCombo([.control, .command], .q)
        case (.lockScreen, .windows), (.lockScreen, .linux): return KeyCombo(.command, .l)
        case (.lockScreen, _): return nil

        case (.home, .ipad): return KeyCombo(.command, .h)
        case (.home, _): return nil

        case (.back, .mac), (.back, .ipad): return KeyCombo(.command, .leftBracket)
        case (.back, _): return KeyCombo(.option, .leftArrow)
        case (.forward, .mac), (.forward, .ipad): return KeyCombo(.command, .rightBracket)
        case (.forward, _): return KeyCombo(.option, .rightArrow)

        case (.recents, _): return android ? KeyCombo(.option, .tab) : SystemAction.missionControl.combo(for: platform)
        case (.menu, .windows), (.menu, .linux): return KeyCombo([], .application)
        case (.menu, _): return nil
        case (.assistant, _): return nil

        case (.addressBar, _): return KeyCombo(p, .l)
        case (.reload, _): return KeyCombo(p, .r)
        case (.nextTab, _): return KeyCombo(.control, .tab)
        case (.previousTab, _): return KeyCombo([.control, .shift], .tab)
        case (.closeTab, _): return KeyCombo(p, .w)
        }
    }
}
