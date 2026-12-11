import Foundation

/// One step of a macro.
public enum MacroStep: Codable, Hashable, Sendable {
    case combo(KeyCombo)
    case text(String)
    case delay(milliseconds: Int)
    case consumer(ConsumerUsage)
    case system(SystemAction)
    case click(MouseButton)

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

    public init(id: UUID = UUID(), name: String, macros: [Macro]) {
        self.id = id
        self.name = name
        self.macros = macros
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
                items.append(.events(action.combo(for: platform).events))
            case let .click(button):
                items.append(.events(InputEvent.click(button)))
            }
        }
        return items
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
        }
    }
}
