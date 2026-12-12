import HIDKit
import SwiftUI

/// Left button · scroll strip · right button. Vertical when it sits beside the trackpad.
struct ClickBar: View {
    @Environment(InputHub.self) private var hub
    var height: CGFloat = 62
    var vertical = false
    var showScroll = true

    var body: some View {
        if vertical {
            VStack(spacing: 8) {
                ClickPad(button: .left)
                if showScroll {
                    ScrollStrip()
                }
                ClickPad(button: .right)
            }
            .frame(width: height)
        } else {
            HStack(spacing: 8) {
                ClickPad(button: .left)
                if showScroll {
                    ScrollStrip()
                        .frame(width: 58)
                }
                ClickPad(button: .right)
            }
            .frame(height: height)
        }
    }
}

private struct ClickPad: View {
    @Environment(InputHub.self) private var hub
    let button: MouseButton
    @State private var pressed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(pressed ? Theme.keyPressed : Theme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.surfaceEdge, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed {
                            pressed = true
                            hub.button(button, down: true)
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        hub.button(button, down: false)
                    }
            )
            .accessibilityLabel("\(button.title) click")
            .accessibilityAddTraits(.isButton)
    }
}

/// Drag up/down to scroll; tap the chevrons to scroll a step.
struct ScrollStrip: View {
    @Environment(InputHub.self) private var hub
    @State private var lastY: CGFloat?
    @State private var active = false
    @State private var stripHeight: CGFloat = 60

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(active ? Theme.keyPressed : Theme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.surfaceEdge, lineWidth: 1)
            )
            .overlay(
                VStack {
                    Image(systemName: "chevron.up")
                    Spacer()
                    Image(systemName: "chevron.down")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Theme.accent : Theme.secondaryLabel)
                .padding(.vertical, 10)
            )
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stripHeight = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        active = true
                        if let lastY {
                            let dy = value.location.y - lastY
                            // Faster than the trackpad: a short strip has to cover long pages.
                            let mapper = GestureMapper(settings: hub.settings.gestureSettings)
                            hub.send(mapper.scrollEvents(dx: 0, dy: dy * 2.2))
                        }
                        lastY = value.location.y
                    }
                    .onEnded { value in
                        active = false
                        lastY = nil
                        // A tap scrolls one step toward the tapped end.
                        if abs(value.translation.height) < 4 {
                            let up = value.location.y < stripHeight / 2
                            // Hosts with natural scrolling invert the wheel.
                            let pageUp: Double = hub.settings.platform.defaultNaturalScroll ? -3 : 3
                            hub.haptic(0.4)
                            hub.send([.scroll(dx: 0, dy: up ? pageUp : -pageUp)])
                        }
                    }
            )
            .accessibilityLabel("Scroll")
    }
}
