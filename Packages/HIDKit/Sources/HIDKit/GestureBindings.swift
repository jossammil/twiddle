import Foundation

/// Trackpad gestures the user can assign to actions.
public enum TrackpadGesture: String, CaseIterable, Codable, Sendable, Identifiable {
    case threeSwipeLeft, threeSwipeRight, threeSwipeUp, threeSwipeDown, threeTap
    case fourSwipeLeft, fourSwipeRight, fourSwipeUp, fourSwipeDown, fourTap
    case pinchOut, pinchIn

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .threeSwipeLeft: "Three fingers left"
        case .threeSwipeRight: "Three fingers right"
        case .threeSwipeUp: "Three fingers up"
        case .threeSwipeDown: "Three fingers down"
        case .threeTap: "Three-finger tap"
        case .fourSwipeLeft: "Four fingers left"
        case .fourSwipeRight: "Four fingers right"
        case .fourSwipeUp: "Four fingers up"
        case .fourSwipeDown: "Four fingers down"
        case .fourTap: "Four-finger tap"
        case .pinchOut: "Pinch out"
        case .pinchIn: "Pinch in"
        }
    }

    public var symbol: String {
        switch self {
        case .threeSwipeLeft, .fourSwipeLeft: "arrow.left"
        case .threeSwipeRight, .fourSwipeRight: "arrow.right"
        case .threeSwipeUp, .fourSwipeUp: "arrow.up"
        case .threeSwipeDown, .fourSwipeDown: "arrow.down"
        case .threeTap, .fourTap: "hand.tap"
        case .pinchOut: "arrow.up.left.and.arrow.down.right"
        case .pinchIn: "arrow.down.right.and.arrow.up.left"
        }
    }

    static func swipe(fingers: Int, dx: Double, dy: Double) -> TrackpadGesture {
        let four = fingers >= 4
        if abs(dx) > abs(dy) {
            return dx < 0 ? (four ? .fourSwipeLeft : .threeSwipeLeft) : (four ? .fourSwipeRight : .threeSwipeRight)
        }
        return dy < 0 ? (four ? .fourSwipeUp : .threeSwipeUp) : (four ? .fourSwipeDown : .threeSwipeDown)
    }
}

/// What a gesture does.
public enum GestureAction: Codable, Hashable, Sendable {
    case none
    case system(SystemAction)
    case click(MouseButton)
    case media(MediaKey)
    /// A saved macro, run by the app (it may wait between steps).
    case macro(UUID)
    /// Make the next connected device the one that gets input.
    case switchDevice

    /// The steps to send right away, or nil when the app has to handle it.
    public var steps: [MacroStep]? {
        switch self {
        case .none: []
        case let .system(action): [.system(action)]
        case let .click(button): [.click(button)]
        case let .media(key): [.consumer(key.usage)]
        case .macro, .switchDevice: nil
        }
    }

    /// What a gesture does when the user hasn't changed it.
    public static func standard(for gesture: TrackpadGesture, platform: HostPlatform) -> GestureAction {
        let android = platform == .quest || platform == .androidTV
        switch gesture {
        // Fingers move left → reveal the space to the right, like a Mac trackpad.
        case .threeSwipeLeft: return android ? .system(.forward) : .system(.nextSpace)
        case .threeSwipeRight: return android ? .system(.back) : .system(.previousSpace)
        case .threeSwipeUp: return android ? .system(.home) : .system(.missionControl)
        case .threeSwipeDown: return android ? .system(.recents) : .system(.appWindows)
        case .threeTap: return .click(.middle)
        case .fourSwipeLeft: return .system(.forward)
        case .fourSwipeRight: return .system(.back)
        case .fourSwipeUp: return android ? .system(.home) : .system(.showDesktop)
        case .fourSwipeDown: return .system(.appSwitcher)
        case .fourTap: return .switchDevice
        case .pinchOut: return .system(.zoomIn)
        case .pinchIn: return .system(.zoomOut)
        }
    }
}
