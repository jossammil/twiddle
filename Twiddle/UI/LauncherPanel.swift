import HIDKit
import SwiftUI

/// App switcher (⌘Tab held while you step through apps) and app launcher tiles.
struct LauncherPanel: View {
    @Environment(InputHub.self) private var hub
    @Environment(Library.self) private var library
    @State private var editing: LauncherApp?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        VStack(spacing: 8) {
            AppSwitcherStrip()
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(library.apps) { app in
                        MacroTile(title: app.name, icon: app.icon, tint: app.tint) {
                            hub.run(app.steps(wait: Int(hub.settings.launcherWait)))
                        }
                        .contextMenu {
                            Button("Edit", systemImage: "pencil") { editing = app }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                library.apps.removeAll { $0.id == app.id }
                            }
                        }
                    }
                    Button {
                        editing = LauncherApp(name: "", icon: "app", tint: 0)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 20))
                            Text("Add App").font(.system(size: 11, weight: .medium, design: .rounded))
                        }
                        .foregroundStyle(Theme.secondaryLabel)
                        .frame(maxWidth: .infinity, minHeight: 66)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                                .strokeBorder(Theme.secondaryLabel.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        )
                    }
                    .accessibilityLabel("Add app")
                }
            }
            .scrollIndicators(.hidden)
            Text("Tiles open apps by searching for their name")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .sheet(item: $editing) { app in
            LauncherAppEditor(app: app) { saved in
                if let i = library.apps.firstIndex(where: { $0.id == saved.id }) {
                    library.apps[i] = saved
                } else {
                    library.apps.append(saved)
                }
            }
            .presentationDetents([.medium])
        }
    }
}

/// ◀ ▶ step through open apps with ⌘ held (Alt on Windows/Linux); lets go after a pause.
struct AppSwitcherStrip: View {
    @Environment(InputHub.self) private var hub
    @State private var holding = false
    @State private var releaseTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            Button { step(back: true) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(KeyButtonStyle(height: 40))
                .accessibilityLabel("Previous app")
            Button { if holding { release() } else { step(back: false) } } label: {
                Label(holding ? "Choose" : "Switch Apps", systemImage: "square.on.square")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            .buttonStyle(KeyButtonStyle(height: 40, active: holding))
            Button { step(back: false) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(KeyButtonStyle(height: 40))
                .accessibilityLabel("Next app")
        }
        .onDisappear { release() }
    }

    private var holdKey: KeyUsage {
        let combo = SystemAction.appSwitcher.combo(for: hub.settings.platform)
        return combo?.modifiers.usages.first ?? .leftGUI
    }

    private func step(back: Bool) {
        hub.haptic()
        var events: [InputEvent] = []
        if !holding {
            holding = true
            events.append(.key(holdKey, down: true))
        }
        if back { events.append(.key(.leftShift, down: true)) }
        events += [.key(.tab, down: true), .key(.tab, down: false)]
        if back { events.append(.key(.leftShift, down: false)) }
        hub.send(events)
        releaseTask?.cancel()
        releaseTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { release() }
        }
    }

    private func release() {
        releaseTask?.cancel()
        guard holding else { return }
        holding = false
        hub.send([.key(holdKey, down: false)])
    }
}

struct LauncherAppEditor: View {
    @State var app: LauncherApp
    var onSave: (LauncherApp) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("App name, as you'd search for it", text: $app.name)
                        .autocorrectionDisabled()
                    HStack {
                        TextField("SF Symbol or emoji", text: $app.icon)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        IconView(icon: app.icon, size: 22).foregroundStyle(Theme.tint(app.tint))
                    }
                    HStack {
                        ForEach(Theme.tints.indices, id: \.self) { i in
                            Circle().fill(Theme.tints[i])
                                .frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(.white, lineWidth: app.tint == i ? 2.5 : 0))
                                .onTapGesture { app.tint = i }
                                .frame(maxWidth: .infinity)
                        }
                    }
                } footer: {
                    Text("Opens the computer's search (Spotlight on Mac, Start on Windows), types the name and presses Return.")
                }
            }
            .navigationTitle(app.name.isEmpty ? "New App" : app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(app)
                        dismiss()
                    }
                    .disabled(app.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
