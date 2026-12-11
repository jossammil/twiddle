import SwiftUI

enum Theme {
    static let background = LinearGradient(
        colors: [Color(red: 0.07, green: 0.075, blue: 0.09), Color(red: 0.105, green: 0.11, blue: 0.13)],
        startPoint: .top, endPoint: .bottom
    )
    static let surface = Color(red: 0.165, green: 0.175, blue: 0.2)
    static let surfaceEdge = Color.white.opacity(0.07)
    static let key = Color(red: 0.2, green: 0.21, blue: 0.24)
    static let keyPressed = Color(red: 0.3, green: 0.315, blue: 0.355)
    static let label = Color.white.opacity(0.9)
    static let secondaryLabel = Color.white.opacity(0.5)
    static let accent = Color(red: 0.27, green: 0.85, blue: 0.66)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.3)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.4)

    /// Tile tints for macros and launcher apps.
    static let tints: [Color] = [
        Color(red: 0.3, green: 0.6, blue: 1.0),
        Color(red: 0.55, green: 0.58, blue: 0.65),
        Color(red: 0.3, green: 0.8, blue: 0.5),
        Color(red: 1.0, green: 0.42, blue: 0.4),
        Color(red: 0.65, green: 0.5, blue: 1.0),
        Color(red: 0.27, green: 0.85, blue: 0.8),
        Color(red: 1.0, green: 0.75, blue: 0.3),
    ]

    static func tint(_ index: Int) -> Color { tints[((index % tints.count) + tints.count) % tints.count] }

    static let corner: CGFloat = 14
}

/// A pressable key: calls `down`/`up` so callers can hold keys or buttons.
struct KeyButtonStyle: ButtonStyle {
    var tint: Color? = nil
    var height: CGFloat = 46
    var font: Font = .system(size: 17, weight: .medium, design: .rounded)
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(active ? Color.black : Theme.label)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? Theme.accent : (configuration.isPressed ? Theme.keyPressed : (tint ?? Theme.key)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Theme.surfaceEdge, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// A key that reports press and release separately (for held keys, buttons, auto-repeat).
struct HoldKey<Label: View>: View {
    var height: CGFloat = 46
    var tint: Color? = nil
    var onDown: () -> Void
    var onUp: () -> Void
    @ViewBuilder var label: () -> Label

    @State private var pressed = false

    var body: some View {
        label()
            .font(.system(size: 17, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.label)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(pressed ? Theme.keyPressed : (tint ?? Theme.key))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Theme.surfaceEdge, lineWidth: 1)
            )
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: pressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed {
                            pressed = true
                            onDown()
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        onUp()
                    }
            )
            .onDisappear {
                if pressed {
                    pressed = false
                    onUp()
                }
            }
    }
}

/// Shows an SF Symbol, or the string itself if it's an emoji.
struct IconView: View {
    var icon: String
    var size: CGFloat = 20

    var body: some View {
        if icon.unicodeScalars.first?.properties.isEmojiPresentation == true || icon.count == 1 && !icon.allSatisfy(\.isLetter) {
            Text(icon).font(.system(size: size))
        } else {
            Image(systemName: icon).font(.system(size: size, weight: .medium))
        }
    }
}
