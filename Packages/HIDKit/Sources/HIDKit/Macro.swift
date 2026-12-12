import Foundation

/// One step of a macro.
public enum MacroStep: Codable, Hashable, Sendable {
    case combo(KeyCombo)
    case text(String)
    case delay(milliseconds: Int)
    case consumer(ConsumerUsage)
    case system(SystemAction)
    case click(MouseButton)
    /// Hold a key until a matching `keyUp` (or the macro ends).
    case keyDown(KeyUsage)
    case keyUp(KeyUsage)
    /// Hold a mouse button, e.g. to drag or to grab a Quest panel's handle.
    case buttonDown(MouseButton)
    case buttonUp(MouseButton)
    /// Wheel clicks: positive dy scrolls up, positive dx scrolls right.
    case scroll(dx: Int, dy: Int)
    /// Move the pointer by this many pixels.
    case move(dx: Int, dy: Int)
    case repeatSteps(count: Int, steps: [MacroStep])

    public func summary(platform: HostPlatform) -> String {
        switch self {
        case let .combo(combo):
            return combo.modifiers.glyphs + (combo.key.map(KeyMap.label(for:)) ?? "")
        case let .text(text):
            return "Type “\(text.count > 24 ? String(text.prefix(24)) + "…" : text)”"
        case let .delay(ms):
            return "Wait \(ms) ms"
        case let .consumer(usage):
            return MediaKey.allCases.first { $0.usage == usage }?.title ?? String(format: "Consumer 0x%03X", usage.rawValue)
        case let .system(action):
            return action.title
        case let .click(button):
            return "\(button.title) click"
        case let .keyDown(key):
            return "Hold \(KeyMap.label(for: key))"
        case let .keyUp(key):
            return "Release \(KeyMap.label(for: key))"
        case let .buttonDown(button):
            return "Hold \(button.title.lowercased()) button"
        case let .buttonUp(button):
            return "Release \(button.title.lowercased()) button"
        case let .scroll(dx, dy):
            var parts: [String] = []
            if dy != 0 { parts.append(dy > 0 ? "up \(dy)" : "down \(-dy)") }
            if dx != 0 { parts.append(dx > 0 ? "right \(dx)" : "left \(-dx)") }
            return "Scroll " + (parts.isEmpty ? "0" : parts.joined(separator: ", "))
        case let .move(dx, dy):
            return "Move pointer \(dx), \(dy)"
        case let .repeatSteps(count, steps):
            return "Repeat \(count)× (\(steps.count) step\(steps.count == 1 ? "" : "s"))"
        }
    }
}

/// A button on a macro page.
public struct Macro: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    /// SF Symbol name, or a single emoji.
    public var icon: String
    /// Index into the app's tint palette.
    public var tint: Int
    public var steps: [MacroStep]

    public init(id: UUID = UUID(), title: String, icon: String, tint: Int = 0, steps: [MacroStep]) {
        self.id = id
        self.title = title
        self.icon = icon
        self.tint = tint
        self.steps = steps
    }
}

public struct MacroPage: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var macros: [Macro]
    /// The kind of device this page was made for; the panel opens on it when that's the device in use.
    public var platform: HostPlatform?

    public init(id: UUID = UUID(), name: String, macros: [Macro], platform: HostPlatform? = nil) {
        self.id = id
        self.name = name
        self.macros = macros
        self.platform = platform
    }
}

public extension Macro {
    /// False when a step is a system action the platform doesn't have.
    func isAvailable(on platform: HostPlatform) -> Bool {
        steps.allSatisfy { step in
            if case let .system(action) = step { return action.isAvailable(on: platform) }
            return true
        }
    }
}

/// A macro expanded into timed chunks of events.
public enum MacroPlan {
    public enum Item: Equatable, Sendable {
        case events([InputEvent])
        case wait(milliseconds: Int)
    }

    public static func expand(_ steps: [MacroStep], platform: HostPlatform) -> [Item] {
        var items: [Item] = []
        var held: [InputEvent] = []
        for step in steps {
            switch step {
            case let .combo(combo):
                items.append(.events(combo.events))
            case let .text(text):
                items.append(.events(KeyMap.events(typing: text).events))
            case let .delay(ms):
                items.append(.wait(milliseconds: max(0, ms)))
            case let .consumer(usage):
                items.append(.events(InputEvent.press(usage)))
            case let .system(action):
                if let steps = action.steps(for: platform) {
                    items += expand(steps, platform: platform)
                }
            case let .click(button):
                items.append(.events(InputEvent.click(button)))
            case let .keyDown(key):
                items.append(.events([.key(key, down: true)]))
                held.append(.key(key, down: false))
            case let .keyUp(key):
                items.append(.events([.key(key, down: false)]))
                held.removeAll { $0 == .key(key, down: false) }
            case let .buttonDown(button):
                items.append(.events([.button(button, down: true)]))
                held.append(.button(button, down: false))
            case let .buttonUp(button):
                items.append(.events([.button(button, down: false)]))
                held.removeAll { $0 == .button(button, down: false) }
            case let .scroll(dx, dy):
                items.append(.events([.scroll(dx: Double(dx), dy: Double(dy))]))
            case let .move(dx, dy):
                items.append(.events([.move(dx: Double(dx), dy: Double(dy))]))
            case let .repeatSteps(count, inner):
                for _ in 0..<min(max(count, 0), 200) {
                    items += expand(inner, platform: platform)
                }
            }
        }
        // Never leave a key or button stuck down.
        if !held.isEmpty { items.append(.events(held)) }
        return items
    }

    /// The events of a plan with no waits in it, sent at once.
    public static func immediateEvents(_ steps: [MacroStep], platform: HostPlatform) -> [InputEvent] {
        expand(steps, platform: platform).flatMap { item -> [InputEvent] in
            if case let .events(events) = item { return events }
            return []
        }
    }
}

public extension SystemAction {
    var title: String {
        switch self {
        case .missionControl: "Mission Control"
        case .appWindows: "App Windows"
        case .nextSpace: "Next Space"
        case .previousSpace: "Previous Space"
        case .showDesktop: "Show Desktop"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .search: "Search"
        case .appSwitcher: "Switch App"
        case .closeWindow: "Close Window"
        case .quitApp: "Quit App"
        case .screenshot: "Screenshot"
        case .lockScreen: "Lock Screen"
        case .copy: "Copy"
        case .paste: "Paste"
        case .cut: "Cut"
        case .undo: "Undo"
        case .redo: "Redo"
        case .selectAll: "Select All"
        case .find: "Find"
        case .save: "Save"
        case .newTab: "New Tab"
        case .home: "Home"
        case .back: "Back"
        case .forward: "Forward"
        case .recents: "Recent Apps"
        case .menu: "Menu"
        case .assistant: "Assistant"
        case .addressBar: "Address Bar"
        case .reload: "Reload"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .closeTab: "Close Tab"
        }
    }

    var symbol: String {
        switch self {
        case .missionControl: "rectangle.3.group"
        case .appWindows: "macwindow.on.rectangle"
        case .nextSpace: "arrow.right.square"
        case .previousSpace: "arrow.left.square"
        case .showDesktop: "menubar.dock.rectangle"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        case .search: "magnifyingglass"
        case .appSwitcher: "square.on.square"
        case .closeWindow: "xmark.square"
        case .quitApp: "power"
        case .screenshot: "camera.viewfinder"
        case .lockScreen: "lock"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .cut: "scissors"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .selectAll: "selection.pin.in.out"
        case .find: "text.magnifyingglass"
        case .save: "square.and.arrow.down"
        case .newTab: "plus.square.on.square"
        case .home: "house"
        case .back: "chevron.backward"
        case .forward: "chevron.forward"
        case .recents: "square.stack"
        case .menu: "line.3.horizontal"
        case .assistant: "mic.circle"
        case .addressBar: "link"
        case .reload: "arrow.clockwise"
        case .nextTab: "arrow.right.to.line"
        case .previousTab: "arrow.left.to.line"
        case .closeTab: "xmark"
        }
    }
}

public extension MouseButton {
    var title: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .middle: "Middle"
        case .back: "Back"
        case .forward: "Forward"
        }
    }
}

/// Media and system keys sent on the consumer page.
public enum MediaKey: String, CaseIterable, Codable, Sendable {
    case playPause, nextTrack, previousTrack, mute, volumeUp, volumeDown
    case brightnessUp, brightnessDown, missionControl, launchpad, search, dictation, doNotDisturb
    case fastForward, rewind, channelUp, channelDown, power

    public var usage: ConsumerUsage {
        switch self {
        case .playPause: .playPause
        case .nextTrack: .nextTrack
        case .previousTrack: .previousTrack
        case .mute: .mute
        case .volumeUp: .volumeUp
        case .volumeDown: .volumeDown
        case .brightnessUp: .brightnessUp
        case .brightnessDown: .brightnessDown
        case .missionControl: .showAllWindows
        case .launchpad: .showAllApplications
        case .search: .search
        case .dictation: .voiceCommand
        case .doNotDisturb: .doNotDisturb
        case .fastForward: .fastForward
        case .rewind: .rewind
        case .channelUp: .channelUp
        case .channelDown: .channelDown
        case .power: .power
        }
    }

    public var title: String {
        switch self {
        case .playPause: "Play/Pause"
        case .nextTrack: "Next Track"
        case .previousTrack: "Previous Track"
        case .mute: "Mute"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .brightnessUp: "Brightness Up"
        case .brightnessDown: "Brightness Down"
        case .missionControl: "Mission Control"
        case .launchpad: "Apps"
        case .search: "Search"
        case .dictation: "Dictation"
        case .doNotDisturb: "Do Not Disturb"
        case .fastForward: "Fast Forward"
        case .rewind: "Rewind"
        case .channelUp: "Channel Up"
        case .channelDown: "Channel Down"
        case .power: "Power"
        }
    }

    public var symbol: String {
        switch self {
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.end.fill"
        case .previousTrack: "backward.end.fill"
        case .mute: "speaker.slash.fill"
        case .volumeUp: "speaker.wave.3.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .brightnessUp: "sun.max.fill"
        case .brightnessDown: "sun.min"
        case .missionControl: "rectangle.3.group"
        case .launchpad: "square.grid.3x3"
        case .search: "magnifyingglass"
        case .dictation: "mic"
        case .doNotDisturb: "moon.fill"
        case .fastForward: "forward.fill"
        case .rewind: "backward.fill"
        case .channelUp: "chevron.up.square"
        case .channelDown: "chevron.down.square"
        case .power: "power"
        }
    }
}
