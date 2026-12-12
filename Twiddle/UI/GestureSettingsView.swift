import HIDKit
import SwiftUI

/// Edge scrolling and what each multi-finger gesture does.
struct GestureSettingsView: View {
    @Environment(InputHub.self) private var hub
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var settings = hub.settings
        Form {
            Section {
                Picker("Side edges", selection: $settings.edgeScroll) {
                    ForEach(EdgeScroll.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Bottom edge scrolls sideways", isOn: $settings.bottomEdgeHorizontal)
                if settings.edgeScroll != .off || settings.bottomEdgeHorizontal {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Edge width")
                        HStack {
                            Image(systemName: "rectangle.portrait.lefthalf.inset.filled").foregroundStyle(.secondary)
                            Slider(value: $settings.edgeWidth, in: 20...80)
                            Image(systemName: "rectangle.portrait.inset.filled").foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("One-finger edge scrolling")
            } footer: {
                Text("Slide one finger along a marked edge of the trackpad to scroll, like the edge of a laptop touchpad. Taps there still click.")
            }

            Section {
                Toggle("Three- and four-finger gestures", isOn: $settings.multiFingerGestures)
                Toggle("Pinch", isOn: $settings.pinchToZoom)
            }

            if settings.multiFingerGestures {
                section("Three fingers", [.threeSwipeLeft, .threeSwipeRight, .threeSwipeUp, .threeSwipeDown, .threeTap])
                section("Four fingers", [.fourSwipeLeft, .fourSwipeRight, .fourSwipeUp, .fourSwipeDown, .fourTap])
            }
            if settings.pinchToZoom {
                section("Pinch", [.pinchOut, .pinchIn])
            }

            Section {
                Button("Reset All Gestures", systemImage: "arrow.counterclockwise", role: .destructive) {
                    settings.gestureBindings = [:]
                }
                .disabled(settings.gestureBindings.isEmpty)
            } footer: {
                Text("Defaults follow the computer type (\(settings.platform.displayName)).")
            }
        }
        .navigationTitle("Gestures")
    }

    private func section(_ title: String, _ gestures: [TrackpadGesture]) -> some View {
        Section(title) {
            ForEach(gestures) { gesture in
                NavigationLink {
                    GestureActionPicker(gesture: gesture)
                } label: {
                    LabeledContent {
                        Text(currentTitle(gesture))
                    } label: {
                        Label(gesture.title, systemImage: gesture.symbol)
                    }
                }
            }
        }
    }

    private func currentTitle(_ gesture: TrackpadGesture) -> String {
        let settings = hub.settings
        if let custom = settings.gestureBindings[gesture] {
            return custom.title(library: library, platform: settings.platform)
        }
        return GestureAction.standard(for: gesture, platform: settings.platform)
            .title(library: library, platform: settings.platform)
    }
}

private struct GestureActionPicker: View {
    @Environment(InputHub.self) private var hub
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let gesture: TrackpadGesture

    var body: some View {
        let platform = hub.settings.platform
        let current = hub.settings.gestureBindings[gesture]
        List {
            Section {
                row("Default — " + GestureAction.standard(for: gesture, platform: platform).title(library: library, platform: platform),
                    icon: "arrow.uturn.backward", selected: current == nil) { set(nil) }
                choice(.none, icon: "nosign", current: current)
                choice(.switchDevice, icon: "arrow.left.arrow.right", current: current)
            }
            Section("Actions") {
                ForEach(SystemAction.allCases.filter { $0.isAvailable(on: platform) }, id: \.self) { action in
                    choice(.system(action), icon: action.symbol, current: current)
                }
            }
            Section("Clicks") {
                ForEach(MouseButton.allCases, id: \.self) { button in
                    choice(.click(button), icon: "cursorarrow.click", current: current)
                }
            }
            Section("Media keys") {
                ForEach(MediaKey.allCases, id: \.self) { key in
                    choice(.media(key), icon: key.symbol, current: current)
                }
            }
            ForEach(library.pages) { page in
                if !page.macros.isEmpty {
                    Section("Macros · \(page.name)") {
                        ForEach(page.macros) { macro in
                            row(macro.title, icon: macro.icon, selected: current == .macro(macro.id)) { set(.macro(macro.id)) }
                        }
                    }
                }
            }
        }
        .navigationTitle(gesture.title)
    }

    private func choice(_ action: GestureAction, icon: String, current: GestureAction?) -> some View {
        row(action.title(library: library, platform: hub.settings.platform), icon: icon, selected: current == action) { set(action) }
    }

    private func row(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label {
                    Text(title).foregroundStyle(Theme.label)
                } icon: {
                    IconView(icon: icon, size: 15).foregroundStyle(Theme.accent)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
        }
    }

    private func set(_ action: GestureAction?) {
        hub.settings.gestureBindings[gesture] = action
        dismiss()
    }
}

extension GestureAction {
    func title(library: Library, platform: HostPlatform) -> String {
        switch self {
        case .none: "Nothing"
        case let .system(action): action.isAvailable(on: platform) ? action.title : "\(action.title) (not on \(platform.displayName))"
        case let .click(button): "\(button.title) click"
        case let .media(key): key.title
        case let .macro(id): library.pages.lazy.flatMap(\.macros).first { $0.id == id }?.title ?? "Deleted macro"
        case .switchDevice: "Switch device"
        }
    }
}
