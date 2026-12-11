import CoreMotion
import HIDKit
import SwiftUI

/// Point by moving the phone: hold the pad and turn the phone; tap the pad to click.
struct AirMouseView: View {
    @Environment(InputHub.self) private var hub
    @State private var motion = AirMotion()
    @State private var holding = false
    @State private var pressStart: Date?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.surfaceEdge, lineWidth: 1))

            VStack(spacing: 14) {
                Capsule(style: .continuous)
                    .fill(holding ? Theme.accent.opacity(0.25) : Theme.key)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(holding ? Theme.accent : Theme.surfaceEdge, lineWidth: holding ? 2 : 1)
                    )
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "cursorarrow.motionlines")
                                .font(.system(size: 30, weight: .light))
                            Text(holding ? "Move the phone" : "Hold to point")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                            Text("Tap to click")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                        .foregroundStyle(holding ? Theme.accent : Theme.label)
                    )
                    .frame(width: 150)
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 18)
                    .contentShape(Capsule())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !holding else { return }
                                holding = true
                                pressStart = .now
                                hub.haptic(0.4)
                                motion.start(speed: hub.settings.airMouseSpeed) { dx, dy in
                                    hub.send([.move(dx: dx, dy: dy)])
                                }
                            }
                            .onEnded { _ in
                                holding = false
                                let travel = motion.stop()
                                if let start = pressStart, Date.now.timeIntervalSince(start) < 0.25, travel < 6 {
                                    hub.send(InputEvent.click(.left))
                                    hub.haptic()
                                }
                                pressStart = nil
                            }
                    )
                    .accessibilityLabel("Air mouse pad")
            }
            if !motion.available {
                Text("Motion sensors aren't available on this device.")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
                    .padding()
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .onDisappear { _ = motion.stop() }
    }
}

/// Gyroscope → pointer deltas. Uses gravity to separate turning left/right
/// from tilting up/down, so it works however the phone is held.
@Observable
final class AirMotion {
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var travel = 0.0
    var available: Bool { manager.isDeviceMotionAvailable }

    func start(speed: Double, onMove: @escaping @MainActor (Double, Double) -> Void) {
        guard manager.isDeviceMotionAvailable else { return }
        travel = 0
        manager.deviceMotionUpdateInterval = 1.0 / 100.0
        let gain = 22.0 * speed
        // Tilting up/down turns around the screen's horizontal axis, which is a
        // different phone axis in landscape.
        let orientation = OrientationController.current
        manager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let r = data.rotationRate
            let g = data.gravity
            // Yaw: rotation around the gravity axis. Pitch: rotation around the screen's x axis.
            let yaw = r.x * g.x + r.y * g.y + r.z * g.z
            let pitch: Double = switch orientation {
            case .landscapeRight: -r.y // camera on the left: screen right is the phone's -y
            case .landscapeLeft: r.y
            case .portraitUpsideDown: -r.x
            default: r.x
            }
            // Ignore sensor noise when held still.
            let dx = abs(yaw) < 0.02 ? 0 : yaw * gain
            let dy = abs(pitch) < 0.02 ? 0 : -pitch * gain
            MainActor.assumeIsolated {
                self?.travel += hypot(dx, dy)
                if dx != 0 || dy != 0 { onMove(dx, dy) }
            }
        }
    }

    /// Stops updates; returns how far the pointer moved.
    func stop() -> Double {
        manager.stopDeviceMotionUpdates()
        return travel
    }
}
