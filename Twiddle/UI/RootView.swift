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
    @Environment(Updater.self) private var updater
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("panel") private var panel: Panel = .function
    @SceneStorage("drawerOpen") private var drawerOpen = true
    @SceneStorage("pointerMode") private var pointerMode: PointerMode = .trackpad
    @State private var showSettings = false
    @State private var showDevices = false
    @State private var editorAlignment: Alignment = .bottom
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        Group {
            if verticalSizeClass == .compact {
                landscape
            } else {
                portrait
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.spring(duration: 0.3), value: drawerOpen)
        .animation(.spring(duration: 0.3), value: panel)
        .animation(.spring(duration: 0.3), value: hub.settings.layout)
        .overlay(alignment: editorAlignment) {
            if hub.editingLayout {
                LayoutEditor(alignment: $editorAlignment)
                    .padding(10)
                    .transition(.move(edge: editorAlignment == .top ? .top : .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: hub.editingLayout)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showDevices) { DevicesView() }
        .overlay(alignment: .top) {
            NewDeviceBanner()
                .padding(.top, 44)
                .padding(.horizontal, 12)
                .animation(.spring(duration: 0.3), value: hub.newDeviceID)
        }
        // Whatever is set while a device is in use is remembered for that device.
        .onChange(of: hub.settings.platform) { _, _ in hub.rememberForActiveDevice() }
        .onChange(of: hub.settings.activeLayoutID) { _, _ in hub.rememberForActiveDevice() }
        .onChange(of: hub.settings.pointerSpeed) { _, _ in hub.rememberForActiveDevice() }
        .onChange(of: hub.settings.scrollSpeed) { _, _ in hub.rememberForActiveDevice() }
        .onChange(of: hub.settings.stayVisible) { _, visible in hub.bluetooth.stayVisible = visible }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { hub.releaseAll() }
            if phase == .active, hub.settings.autoCheckUpdates {
                updater.check(channel: hub.settings.updateChannel)
            }
        }
        .onChange(of: updater.state) { _, state in
            if case let .available(info) = state, !showSettings {
                hub.notice(info.version == "0.0.0" ? "Nightly build \(info.build) is ready — see Settings"
                                                    : "Twiddle \(info.version) is ready — see Settings")
            }
        }
        .onChange(of: hub.status.isConnected, initial: true) { _, _ in updateIdleTimer() }
        .onChange(of: hub.settings.keepAwake) { _, _ in updateIdleTimer() }
        .onChange(of: hub.settings.transport) { _, _ in hub.applyTransport() }
        .onChange(of: hub.settings.wifiTarget) { _, _ in hub.applyTransport() }
        .onChange(of: hub.settings.orientation) { _, lock in
            OrientationController.shared.apply(lock) { hub.notice($0) }
        }
    }

    private var portrait: some View {
        let p = hub.settings.layout.portrait
        let keysShown = drawerOpen || !p.showPad
        return VStack(spacing: 8) {
            TopBar(pointerMode: $pointerMode, drawerOpen: $drawerOpen, showSettings: $showSettings, showDevices: $showDevices)
            if p.keysOnTop || !p.showPad {
                portraitKeys(p, shown: keysShown)
            }
            if p.showPad {
                padBlock(placement: p.clickBar,
                         size: p.clickBar == .beside ? p.clickBarSize : (drawerOpen ? p.clickBarSize : p.clickBarSize + 18),
                         scroll: p.scrollStrip, barOnLeft: false)
            }
            if !p.keysOnTop && p.showPad {
                portraitKeys(p, shown: keysShown)
            }
        }
    }

    @ViewBuilder
    private func portraitKeys(_ p: PortraitLayout, shown: Bool) -> some View {
        HStack(spacing: 8) {
            ModifierBar()
            Spacer(minLength: 4)
            PanelPicker(panel: $panel, drawerOpen: $drawerOpen)
        }
        if shown {
            panelContent(fixedHeight: p.showPad ? p.drawerHeight : nil)
                .transition(.move(edge: p.keysOnTop ? .top : .bottom).combined(with: .opacity))
        }
    }

    /// Phone on its side: trackpad on one side, keys on the other.
    private var landscape: some View {
        let l = hub.settings.layout.landscape
        let keysShown = drawerOpen || !l.showPad
        let columnWidth: CGFloat = keysShown ? l.keysWidth : (l.slimColumnWhenHidden ? 190 : 0)
        let topBarInColumn = l.compactTopBar && l.showPad && columnWidth > 0
        return VStack(spacing: 6) {
            if !topBarInColumn {
                TopBar(pointerMode: $pointerMode, drawerOpen: $drawerOpen, showSettings: $showSettings, showDevices: $showDevices)
            }
            HStack(alignment: .top, spacing: 10) {
                if l.showPad && l.padSide == .left {
                    padBlock(placement: l.clickBar, size: l.clickBarSize, scroll: l.scrollStrip, barOnLeft: true)
                }
                if !l.showPad {
                    keysColumn(shown: true, topBar: false)
                } else if columnWidth > 0 {
                    keysColumn(shown: keysShown, topBar: topBarInColumn)
                        .frame(width: columnWidth)
                        .transition(.move(edge: l.padSide == .left ? .trailing : .leading).combined(with: .opacity))
                }
                if l.showPad && l.padSide == .right {
                    padBlock(placement: l.clickBar, size: l.clickBarSize, scroll: l.scrollStrip, barOnLeft: false)
                }
            }
        }
    }

    private func keysColumn(shown: Bool, topBar: Bool) -> some View {
        VStack(spacing: 8) {
            if topBar {
                TopBar(pointerMode: $pointerMode, drawerOpen: $drawerOpen, showSettings: $showSettings, showDevices: $showDevices)
            }
            HStack {
                ModifierBar()
                Spacer(minLength: 0)
            }
            HStack {
                PanelPicker(panel: $panel, drawerOpen: $drawerOpen)
                Spacer(minLength: 0)
            }
            if shown {
                panelContent(fixedHeight: nil)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The trackpad with its click bar. `barOnLeft` picks the side for a bar beside it.
    @ViewBuilder
    private func padBlock(placement: ClickBarPlacement, size: Double, scroll: Bool, barOnLeft: Bool) -> some View {
        let bar = ClickBar(height: size, vertical: placement == .beside, showScroll: scroll)
        switch placement {
        case .below:
            VStack(spacing: 8) { pointerSurface; bar }
        case .above:
            VStack(spacing: 8) { bar; pointerSurface }
        case .beside:
            HStack(spacing: 8) {
                if barOnLeft { bar }
                pointerSurface
                if !barOnLeft { bar }
            }
        case .hidden:
            pointerSurface
        }
    }

    private var pointerSurface: some View {
        Group {
            switch pointerMode {
            case .trackpad: TrackpadSurface()
            case .airMouse: AirMouseView()
            }
        }
        .frame(maxHeight: .infinity)
        .overlay(alignment: .top) { NoticeBanner() }
    }

    /// `fixedHeight` nil: fill the space left over, scrolling if needed.
    @ViewBuilder
    private func panelContent(fixedHeight: CGFloat?) -> some View {
        switch panel {
        case .macros:
            MacroPanel().frame(height: fixedHeight).frame(maxHeight: fixedHeight == nil ? .infinity : nil)
        case .apps:
            Group {
                if hub.settings.platform.hasAppSearch { LauncherPanel() } else { MacroPanel() }
            }
            .frame(height: fixedHeight).frame(maxHeight: fixedHeight == nil ? .infinity : nil)
        case .keyboard, .function, .media:
            ScrollView { simplePanel }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: fixedHeight)
                .frame(maxHeight: fixedHeight == nil ? .infinity : nil)
        }
    }

    @ViewBuilder
    private var simplePanel: some View {
        switch panel {
        case .keyboard: KeyboardPanel()
        case .function: FunctionPanel()
        default: MediaPanel()
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = hub.settings.keepAwake && hub.status.isConnected
    }
}

struct TopBar: View {
    @Environment(InputHub.self) private var hub
    @Environment(Updater.self) private var updater
    @Binding var pointerMode: PointerMode
    @Binding var drawerOpen: Bool
    @Binding var showSettings: Bool
    @Binding var showDevices: Bool

    var body: some View {
        HStack(spacing: 4) {
            iconButton("gearshape.fill", label: updateReady ? "Settings, update available" : "Settings") { showSettings = true }
                .overlay(alignment: .topTrailing) {
                    if updateReady {
                        Circle().fill(Theme.accent).frame(width: 9, height: 9).offset(x: -6, y: 6)
                    }
                }
            Spacer(minLength: 0)
            Button {
                if hub.multiHost != nil { showDevices = true } else { showSettings = true }
            } label: {
                HStack(spacing: 7) {
                    StatusDot(status: hub.status)
                    Image(systemName: hub.activeProfile?.platform.symbol ?? hub.transport.kind.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(hub.statusLabel)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .foregroundStyle(Theme.label)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().strokeBorder(Theme.surfaceEdge, lineWidth: 1))
            }
            .accessibilityLabel("Connection: \(hub.statusLabel)")
            .accessibilityHint(hub.multiHost != nil ? "Shows connected devices" : "")
            Spacer(minLength: 0)
            iconButton(pointerMode == .trackpad ? "cursorarrow.motionlines" : "rectangle.and.hand.point.up.left",
                       label: pointerMode == .trackpad ? "Switch to air mouse" : "Switch to trackpad") {
                pointerMode = pointerMode == .trackpad ? .airMouse : .trackpad
            }
            OrientationButton()
            iconButton(drawerOpen ? "keyboard.chevron.compact.down" : "keyboard",
                       label: drawerOpen ? "Hide keys" : "Show keys") {
                drawerOpen.toggle()
            }
        }
        .frame(height: 40)
    }

    private var updateReady: Bool {
        if case .available = updater.state { true } else { false }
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

/// Tap: switch between portrait and landscape. Hold: choose a side or auto-rotate.
struct OrientationButton: View {
    @Environment(InputHub.self) private var hub

    var body: some View {
        let settings = hub.settings
        Menu {
            Picker("Screen", selection: Binding(get: { settings.orientation }, set: { choose($0) })) {
                ForEach(OrientationLock.allCases) { lock in
                    Label(lock.title, systemImage: lock.symbol).tag(lock)
                }
            }
            Divider()
            Menu {
                Picker("Layout", selection: Binding(get: { settings.activeLayoutID }, set: { settings.activeLayoutID = $0 })) {
                    ForEach(settings.layouts) { Text($0.name).tag($0.id) }
                }
            } label: {
                Label("Layout: \(settings.layout.name)", systemImage: "rectangle.3.group")
            }
            Button("Edit Layout…", systemImage: "slider.horizontal.3") { hub.editingLayout = true }
        } label: {
            Image(systemName: settings.orientation.symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.label)
                .frame(width: 38, height: 38)
        } primaryAction: {
            hub.haptic(0.4)
            choose(settings.orientation.isLandscape ? .portrait : settings.lastLandscape)
        }
        .accessibilityLabel("Screen orientation: \(settings.orientation.title)")
        .accessibilityHint("Tap to switch between portrait and landscape. Hold for more choices and screen layouts.")
    }

    private func choose(_ lock: OrientationLock) {
        if lock.isLandscape { hub.settings.lastLandscape = lock }
        hub.settings.orientation = lock
    }
}

struct PanelPicker: View {
    @Environment(InputHub.self) private var hub
    @Binding var panel: Panel
    @Binding var drawerOpen: Bool

    var body: some View {
        HStack(spacing: 2) {
            // App tiles open apps through the host's search, which Android devices don't have.
            ForEach(Panel.allCases.filter { $0 != .apps || hub.settings.platform.hasAppSearch }) { p in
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
