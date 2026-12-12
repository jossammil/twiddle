import Foundation

/// Where the left/right click buttons and scroll strip sit relative to the trackpad.
enum ClickBarPlacement: String, Codable, CaseIterable, Identifiable {
    case below, above, beside, hidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .below: "Below"
        case .above: "Above"
        case .beside: "Beside"
        case .hidden: "Hidden"
        }
    }
}

enum PadSide: String, Codable, CaseIterable, Identifiable {
    case left, right

    var id: String { rawValue }
    var title: String { self == .left ? "Left" : "Right" }
}

/// Phone on its side.
struct LandscapeLayout: Codable, Hashable {
    var showPad = true
    var padSide: PadSide = .left
    /// Width of the keys column while the keys are shown.
    var keysWidth: Double = 340
    /// While the keys are hidden: keep a slim column with the modifiers and panel picker,
    /// or give the whole screen to the trackpad.
    var slimColumnWhenHidden = true
    var clickBar: ClickBarPlacement = .below
    /// Height of the click bar (or width when it sits beside the trackpad).
    var clickBarSize: Double = 54
    var scrollStrip = true
    /// Put the top bar in the keys column so the trackpad runs the full height.
    var compactTopBar = false
}

/// Phone upright.
struct PortraitLayout: Codable, Hashable {
    var showPad = true
    var keysOnTop = false
    var clickBar: ClickBarPlacement = .below
    var clickBarSize: Double = 58
    var scrollStrip = true
    var drawerHeight: Double = 250
}

/// A named arrangement of the trackpad, click buttons and keys.
struct ScreenLayout: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var landscape = LandscapeLayout()
    var portrait = PortraitLayout()
    /// The built-in layout this one started from, for Reset.
    var preset: Preset?

    enum Preset: String, Codable, CaseIterable {
        case padLeft, padRight, fullTrackpad, keysOnly

        var layout: ScreenLayout {
            var l = ScreenLayout(name: name, preset: self)
            switch self {
            case .padLeft:
                break
            case .padRight:
                l.landscape.padSide = .right
            case .fullTrackpad:
                l.landscape.slimColumnWhenHidden = false
                l.landscape.keysWidth = 320
                l.landscape.clickBar = .beside
                l.landscape.clickBarSize = 64
                l.portrait.drawerHeight = 230
            case .keysOnly:
                l.landscape.showPad = false
                l.portrait.showPad = false
            }
            return l
        }

        var name: String {
            switch self {
            case .padLeft: "Pad left"
            case .padRight: "Pad right"
            case .fullTrackpad: "Full trackpad"
            case .keysOnly: "Keys only"
            }
        }
    }

    static var presets: [ScreenLayout] { Preset.allCases.map(\.layout) }

    /// Back to the preset this layout came from, keeping its id and name.
    func reset() -> ScreenLayout {
        var fresh = (preset ?? .padLeft).layout
        fresh.id = id
        fresh.name = name
        return fresh
    }
}
