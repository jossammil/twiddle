import HIDKit
import SwiftUI

/// "Fn": system keys, F1–F12 and navigation.
struct FunctionPanel: View {
    @Environment(InputHub.self) private var hub

    private let systemKeys: [MediaKey] = [.brightnessDown, .brightnessUp, .missionControl, .search, .dictation, .doNotDisturb]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { hub.system(.sleep) } label: { Image(systemName: "moon.zzz") }
                    .accessibilityLabel("Sleep")
                ForEach(systemKeys, id: \.self) { key in
                    Button { hub.media(key) } label: { Image(systemName: key.symbol) }
                        .accessibilityLabel(key.title)
                }
            }
            .buttonStyle(KeyButtonStyle(height: 42, font: .system(size: 16, weight: .medium)))

            row([.escape] + (0x3A...0x3F).map { KeyUsage($0) })
            row([.deleteForward] + (0x40...0x45).map { KeyUsage($0) })

            HStack(spacing: 6) {
                key(.home, "Home")
                key(.returnKey, "Enter")
                hold(.upArrow)
                key(.tab, "Tab")
                key(.pageUp, "PgUp")
            }
            HStack(spacing: 6) {
                key(.end, "End")
                hold(.leftArrow)
                hold(.downArrow)
                hold(.rightArrow)
                key(.pageDown, "PgDn")
            }
        }
    }

    private func row(_ keys: [KeyUsage]) -> some View {
        HStack(spacing: 6) {
            ForEach(keys, id: \.self) { k in
                HoldKey(height: 42, onDown: { hub.keyDown(k) }, onUp: { hub.keyUp(k) }) {
                    Text(KeyMap.label(for: k)).font(.system(size: 15, weight: .medium, design: .rounded))
                }
            }
        }
    }

    private func key(_ k: KeyUsage, _ title: String) -> some View {
        HoldKey(height: 42, onDown: { hub.keyDown(k) }, onUp: { hub.keyUp(k) }) {
            Text(title).font(.system(size: 15, weight: .medium, design: .rounded))
        }
    }

    private func hold(_ k: KeyUsage) -> some View {
        HoldKey(height: 42, onDown: { hub.keyDown(k) }, onUp: { hub.keyUp(k) }) {
            Image(systemName: {
                switch k {
                case .upArrow: "arrowtriangle.up.fill"
                case .downArrow: "arrowtriangle.down.fill"
                case .leftArrow: "arrowtriangle.left.fill"
                default: "arrowtriangle.right.fill"
                }
            }())
            .font(.system(size: 13))
        }
    }
}

/// "▶": media transport and volume.
struct MediaPanel: View {
    @Environment(InputHub.self) private var hub

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                media(.previousTrack)
                media(.playPause)
                media(.nextTrack)
            }
            HStack(spacing: 8) {
                media(.mute)
                repeating(.volumeDown)
                repeating(.volumeUp)
            }
            HStack(spacing: 8) {
                repeating(.brightnessDown)
                repeating(.brightnessUp)
                Button { hub.system(.sleep) } label: { Image(systemName: "moon.zzz") }
                    .buttonStyle(KeyButtonStyle(height: 48))
                    .accessibilityLabel("Sleep")
            }
        }
    }

    private func media(_ key: MediaKey) -> some View {
        Button { hub.media(key) } label: {
            Image(systemName: key.symbol).font(.system(size: 22))
        }
        .buttonStyle(KeyButtonStyle(height: 64))
        .accessibilityLabel(key.title)
    }

    /// Held down, the host repeats it (volume, brightness).
    private func repeating(_ key: MediaKey) -> some View {
        HoldKey(height: key == .volumeUp || key == .volumeDown ? 64 : 48,
                onDown: {
                    hub.haptic()
                    hub.send([.consumer(key.usage, down: true)])
                },
                onUp: { hub.send([.consumer(key.usage, down: false)]) }) {
            Image(systemName: key.symbol).font(.system(size: 20))
        }
        .accessibilityLabel(key.title)
    }
}
