import Foundation

/// A finger on the trackpad surface, in points.
public struct TouchPoint: Sendable, Equatable {
    public var id: Int
    public var x: Double
    public var y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public struct GestureSettings: Sendable, Equatable {
    /// Host pixels per point of finger travel at slow speed.
    public var pointerSpeed: Double = 1.6
    public var acceleration: Bool = true
    /// Wheel clicks per point of two-finger travel.
    public var scrollSpeed: Double = 0.12
    /// Content follows the fingers, like scrolling on the phone.
    public var naturalScroll: Bool = true
    public var tapToClick: Bool = true
    public var multiFingerGestures: Bool = true
    public var pinchToZoom: Bool = true
    public var scrollInertia: Bool = true
    public var platform: HostPlatform = .mac

    public init() {}
}

/// Turns raw multitouch frames into pointer, click, scroll and shortcut events.
///
/// - 1 finger: move. Tap: left click. Tap, then touch again and drag: drag.
/// - 2 fingers: scroll (with inertia), pinch to zoom. Tap: right click.
/// - 3 fingers: swipe left/right for spaces, up for Mission Control, down for app windows. Tap: middle click.
public struct GestureMapper: Sendable {
    public var settings: GestureSettings

    // Tunables
    static let tapMaxDuration = 0.22
    static let tapMaxTravel = 9.0
    static let dragWindow = 0.28
    static let swipeThreshold = 55.0
    static let pinchStep = 40.0
    static let decideDistance = 12.0

    private enum TwoFingerMode { case undecided, scroll, pinch }

    private var active: [Int: TouchPoint] = [:]
    private var sessionStart: Double = 0
    private var sessionMaxFingers = 0
    private var sessionTravel = 0.0
    private var lastCentroid: (x: Double, y: Double)?
    private var lastTime: Double = 0
    private var phaseStartCentroid: (x: Double, y: Double) = (0, 0)
    private var phaseStartSpread = 0.0
    private var pinchSteps = 0
    private var twoFingerMode = TwoFingerMode.undecided
    private var swipeFired = false
    private var lastTapEnd: Double = -10
    private var dragging = false
    private var scrollVelocity: (x: Double, y: Double) = (0, 0)
    private var inertia: (x: Double, y: Double)?
    private var lastTick: Double = 0
    /// Smoothed finger speed (points per second) for acceleration, so per-frame
    /// noise in touch samples doesn't make the gain jump around.
    private var smoothedSpeed = 0.0

    public init(settings: GestureSettings = GestureSettings()) {
        self.settings = settings
    }

    public var isTracking: Bool { !active.isEmpty }
    public var hasInertia: Bool { inertia != nil }

    /// Feed the complete set of touches currently on the surface after any change.
    public mutating func update(touches: [TouchPoint], time: Double) -> [InputEvent] {
        var out: [InputEvent] = []
        let previousCount = active.count
        let newActive = Dictionary(uniqueKeysWithValues: touches.map { ($0.id, $0) })

        // Session start
        if previousCount == 0 && !touches.isEmpty {
            inertia = nil
            sessionStart = time
            sessionMaxFingers = 0
            sessionTravel = 0
            swipeFired = false
            if touches.count == 1 && time - lastTapEnd < Self.dragWindow && settings.tapToClick {
                dragging = true
                out.append(.button(.left, down: true))
            }
        }

        active = newActive
        sessionMaxFingers = max(sessionMaxFingers, touches.count)

        if touches.isEmpty {
            out += endSession(time: time)
            lastCentroid = nil
            return out
        }

        let c = centroid(touches)
        if touches.count != previousCount || lastCentroid == nil {
            // Finger count changed: restart the phase so the pointer doesn't jump.
            lastCentroid = c
            lastTime = time
            phaseStartCentroid = c
            phaseStartSpread = spread(touches)
            pinchSteps = 0
            twoFingerMode = .undecided
            scrollVelocity = (0, 0)
            smoothedSpeed = 0
            return out
        }

        guard let last = lastCentroid else { return out }
        let dx = c.x - last.x
        let dy = c.y - last.y
        let dt = max(time - lastTime, 1.0 / 240.0)
        lastCentroid = c
        lastTime = time
        sessionTravel += hypot(dx, dy)

        switch touches.count {
        case 1:
            out += pointer(dx: dx, dy: dy, dt: dt)
        case 2:
            out += twoFinger(touches: touches, centroid: c, dx: dx, dy: dy, dt: dt)
        default:
            out += swipe(centroid: c)
        }
        return out
    }

    /// Advance scroll inertia. Call from a display link while `hasInertia`.
    public mutating func tick(time: Double) -> [InputEvent] {
        guard var v = inertia else { return [] }
        let dt = min(max(time - lastTick, 0), 0.05)
        lastTick = time
        let decay = pow(0.04, dt) // ~4% of speed left after one second
        v.x *= decay
        v.y *= decay
        if hypot(v.x, v.y) < 1.5 {
            inertia = nil
            return []
        }
        inertia = v
        return scrollEvents(dx: v.x * dt, dy: v.y * dt)
    }

    /// Stop everything (e.g. view disappeared).
    public mutating func cancel() -> [InputEvent] {
        active = [:]
        lastCentroid = nil
        inertia = nil
        if dragging {
            dragging = false
            return [.button(.left, down: false)]
        }
        return []
    }

    // MARK: Phases

    private mutating func pointer(dx: Double, dy: Double, dt: Double) -> [InputEvent] {
        var gain = settings.pointerSpeed
        if settings.acceleration {
            // Exponential smoothing with a ~45 ms time constant.
            let speed = hypot(dx, dy) / dt // points per second
            let alpha = 1 - exp(-dt / 0.045)
            smoothedSpeed += (speed - smoothedSpeed) * alpha
            // Gentle curve: the computer adds its own pointer acceleration on top.
            gain *= 0.8 + 0.8 * min(smoothedSpeed / 1000.0, 1.5)
        }
        return [.move(dx: dx * gain, dy: dy * gain)]
    }

    private mutating func twoFinger(touches: [TouchPoint], centroid c: (x: Double, y: Double),
                                    dx: Double, dy: Double, dt: Double) -> [InputEvent] {
        let pinchDelta = spread(touches) - phaseStartSpread
        if twoFingerMode == .undecided {
            // Wait for a clear signal, then compare how much the fingers spread
            // with how far they moved together. Pinching with one finger held
            // still moves the midpoint half as far as the spread changes.
            let travel = hypot(c.x - phaseStartCentroid.x, c.y - phaseStartCentroid.y)
            if max(abs(pinchDelta), travel) > Self.decideDistance {
                twoFingerMode = settings.pinchToZoom && abs(pinchDelta) > travel * 1.2 ? .pinch : .scroll
            }
        }
        switch twoFingerMode {
        case .pinch:
            let steps = Int((pinchDelta / Self.pinchStep).rounded(.towardZero))
            var out: [InputEvent] = []
            while pinchSteps < steps {
                pinchSteps += 1
                out += SystemAction.zoomIn.combo(for: settings.platform).events
            }
            while pinchSteps > steps {
                pinchSteps -= 1
                out += SystemAction.zoomOut.combo(for: settings.platform).events
            }
            return out
        case .scroll:
            let blend = 0.35
            scrollVelocity = (scrollVelocity.x * (1 - blend) + dx / dt * blend,
                              scrollVelocity.y * (1 - blend) + dy / dt * blend)
            return scrollEvents(dx: dx, dy: dy)
        case .undecided:
            return []
        }
    }

    private mutating func swipe(centroid c: (x: Double, y: Double)) -> [InputEvent] {
        guard settings.multiFingerGestures, !swipeFired else { return [] }
        let dx = c.x - phaseStartCentroid.x
        let dy = c.y - phaseStartCentroid.y
        guard max(abs(dx), abs(dy)) > Self.swipeThreshold else { return [] }
        swipeFired = true
        let action: SystemAction
        if abs(dx) > abs(dy) {
            // Fingers move left → reveal the space to the right, like a Mac trackpad.
            action = dx < 0 ? .nextSpace : .previousSpace
        } else {
            action = dy < 0 ? .missionControl : .appWindows
        }
        return action.combo(for: settings.platform).events
    }

    private mutating func endSession(time: Double) -> [InputEvent] {
        var out: [InputEvent] = []
        let duration = time - sessionStart
        let isTap = duration < Self.tapMaxDuration && sessionTravel < Self.tapMaxTravel

        if dragging {
            dragging = false
            out.append(.button(.left, down: false))
            // A quick second tap is a double click; don't start another drag from it.
            lastTapEnd = -10
            return out
        }

        if isTap && settings.tapToClick {
            switch sessionMaxFingers {
            case 1:
                out += InputEvent.click(.left)
                lastTapEnd = time
            case 2:
                out += InputEvent.click(.right)
            case 3:
                out += InputEvent.click(.middle)
            default:
                break
            }
        } else if sessionMaxFingers == 2 && twoFingerMode == .scroll && settings.scrollInertia {
            let speed = hypot(scrollVelocity.x, scrollVelocity.y)
            if speed > 250 {
                inertia = scrollVelocity
                lastTick = time
            }
        }
        return out
    }

    // MARK: Helpers

    /// Converts finger travel (points, UIKit axes) to wheel events.
    public func scrollEvents(dx: Double, dy: Double) -> [InputEvent] {
        let hostNatural = settings.platform.defaultNaturalScroll
        let sign: Double = settings.naturalScroll == hostNatural ? 1 : -1
        let k = settings.scrollSpeed
        let wheel = -dy * k * sign
        let pan = dx * k * sign
        guard wheel != 0 || pan != 0 else { return [] }
        return [.scroll(dx: pan, dy: wheel)]
    }

    private func centroid(_ touches: [TouchPoint]) -> (x: Double, y: Double) {
        let n = Double(touches.count)
        return (touches.reduce(0) { $0 + $1.x } / n, touches.reduce(0) { $0 + $1.y } / n)
    }

    private func spread(_ touches: [TouchPoint]) -> Double {
        guard touches.count >= 2 else { return 0 }
        let sorted = touches.sorted { $0.id < $1.id }
        return hypot(sorted[0].x - sorted[1].x, sorted[0].y - sorted[1].y)
    }
}
