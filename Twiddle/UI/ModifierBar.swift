import HIDKit
import SwiftUI

/// Sticky ⇧ ⌃ ⌥ ⌘. Tap: applies to the next key or click. Tap twice: locked down.
struct ModifierBar: View {
    @Environment(InputHub.self) private var hub

    private var items: [(Modifiers, String, String)] {
        let mac = hub.settings.platform == .mac || hub.settings.platform == .ipad
        return [
            (.shift, "⇧", "Shift"),
            (.control, "⌃", "Control"),
            (.option, mac ? "⌥" : "Alt", mac ? "Option" : "Alt"),
            (.command, mac ? "⌘" : "⊞", mac ? "Command" : "Windows key"),
        ]
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(items, id: \.1) { modifier, glyph, name in
                let state = hub.state(of: modifier)
                Button {
                    hub.toggle(modifier)
                } label: {
                    Text(glyph)
                        .overlay(alignment: .bottom) {
                            if state == .locked {
                                Capsule().fill(Color.black.opacity(0.7)).frame(width: 14, height: 2).offset(y: 9)
                            }
                        }
                }
                .buttonStyle(KeyButtonStyle(height: 38, font: .system(size: 17, weight: .semibold, design: .rounded),
                                            active: state != .off))
                .frame(width: 40)
                .accessibilityLabel(name)
                .accessibilityValue(state == .off ? "off" : state == .once ? "next key" : "locked")
            }
        }
    }
}
