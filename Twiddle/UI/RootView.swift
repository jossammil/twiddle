import HIDKit
import SwiftUI

enum Panel: String, CaseIterable, Identifiable {
    case keyboard, function, media, macros, apps

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .keyboard: "textformat"
        case .function: "fn"
        case .media: "play.fill"
        case .macros: "number"
        case .apps: "square.grid.2x2.fill"
        }
    }

    var title: String {
        switch self {
        case .keyboard: "Keyboard"
        case .function: "Function keys"
        case .media: "Media"
        case .macros: "Macros"
        case .apps: "Apps"
        }
    }
}

enum PointerMode: String {
    case trackpad, airMouse
}

struct RootView: View {
    @Environment(InputHub.self) private var hub
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("panel") private var panel: Panel = .function
    @SceneStorage("drawerOpen") private var drawerOpen = true
    @SceneStorage("pointerMode") private var pointerMode: PointerMode = .trackpad
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 8) {
            TopBar(pointerMode: $pointerMode, drawerOpen: $drawerOpen, showSettings: $showSettings)

            Group {
                switch pointerMode {
                case .trackpad: TrackpadSurface()
                case .airMouse: AirMouseView()
                }
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .top) { NoticeBanner() }

            ClickBar(height: drawerOpen ? 58 : 76)

            HStack(spacing: 8) {
                ModifierBar()
                Spacer(minLength: 4)
                PanelPicker(panel: $panel, drawerOpen: $drawerOpen)
            }

            if drawerOpen {
                Group {
                    switch panel {
                    case .keyboard: KeyboardPanel()
                    case .function: FunctionPanel()
                    case .media: MediaPanel()
                    case .macros: MacroPanel().frame(height: 250)
                    case .apps: LauncherPanel().frame(height: 250)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.spring(duration: 0.3), value: drawerOpen)
        .animation(.spring(duration: 0.3), value: panel)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { hub.releaseAll() }
        }
        .onChange(of: hub.status.isConnected, initial: true) { _, _ in updateIdleTimer() }
        .onChange(of: hub.settings.keepAwake) { _, _ in updateIdleTimer() }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = hub.settings.keepAwake && hub.status.isConnected
    }
}

struct TopBar: View {
    @Environment(InputHub.self) private var hub
    @Binding var pointerMode: PointerMode
    @Binding var drawerOpen: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 10) {
            iconButton("gearshape.fill", label: "Settings") { showSettings = true }
            Spacer(minLength: 0)
            Button { showSettings = true } label: {
                HStack(spacing: 7) {
                    StatusDot(status: hub.status)
                    Image(systemName: hub.transport.kind.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(hub.status.label)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .foregroundStyle(Theme.label)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().strokeBorder(Theme.surfaceEdge, lineWidth: 1))
            }
            .accessibilityLabel("Connection: \(hub.status.label)")
            Spacer(minLength: 0)
            iconButton(pointerMode == .trackpad ? "cursorarrow.motionlines" : "rectangle.and.hand.point.up.left",
                       label: pointerMode == .trackpad ? "Switch to air mouse" : "Switch to trackpad") {
                pointerMode = pointerMode == .trackpad ? .airMouse : .trackpad
            }
            iconButton(drawerOpen ? "keyboard.chevron.compact.down" : "keyboard",
                       label: drawerOpen ? "Hide keys" : "Show keys") {
                drawerOpen.toggle()
            }
        }
        .frame(height: 40)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.label)
                .frame(width: 38, height: 38)
        }
        .accessibilityLabel(label)
    }
}

struct PanelPicker: View {
    @Environment(InputHub.self) private var hub
    @Binding var panel: Panel
    @Binding var drawerOpen: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Panel.allCases) { p in
                let selected = drawerOpen && panel == p
                Button {
                    hub.haptic(0.4)
                    if selected {
                        drawerOpen = false
                    } else {
                        panel = p
                        drawerOpen = true
                    }
                } label: {
                    Group {
                        if p == .function {
                            Text("Fn").font(.system(size: 14, weight: .bold, design: .rounded))
                        } else if p == .keyboard {
                            Text("Aa").font(.system(size: 14, weight: .bold, design: .rounded))
                        } else {
                            Image(systemName: p.symbol).font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .foregroundStyle(selected ? Color.black : Theme.label)
                    .frame(width: 34, height: 34)
                    .background(Capsule().fill(selected ? Theme.accent : .clear))
                }
                .accessibilityLabel(p.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().strokeBorder(Theme.surfaceEdge, lineWidth: 1))
    }
}

struct NoticeBanner: View {
    @Environment(InputHub.self) private var hub

    var body: some View {
        if let notice = hub.lastNotice {
            Text(notice)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(.ultraThinMaterial))
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
