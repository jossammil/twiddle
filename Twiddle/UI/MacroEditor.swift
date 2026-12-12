import HIDKit
import SwiftUI

/// Edit one macro: name, icon, color and its list of steps.
struct MacroEditor: View {
    @Environment(InputHub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @State var macro: Macro
    var onSave: (Macro) -> Void

    @State private var addingCombo = false
    @State private var addingText = false
    @State private var draftText = ""
    @State private var addingMove = false

    private let iconChoices = [
        "star", "bolt", "command", "keyboard", "doc.on.doc", "doc.on.clipboard", "scissors", "camera.viewfinder",
        "magnifyingglass", "lock", "power", "moon", "sun.max", "speaker.wave.2", "play", "terminal",
        "hammer", "paintbrush", "globe", "envelope", "message", "folder", "rectangle.3.group", "arrow.uturn.backward",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $macro.title)
                    HStack {
                        TextField("SF Symbol or emoji", text: $macro.icon)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        IconView(icon: macro.icon, size: 22).foregroundStyle(Theme.tint(macro.tint))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(iconChoices, id: \.self) { icon in
                                Button { macro.icon = icon } label: {
                                    Image(systemName: icon).font(.system(size: 19))
                                        .foregroundStyle(macro.icon == icon ? Theme.accent : Theme.label)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    HStack {
                        ForEach(Theme.tints.indices, id: \.self) { i in
                            Circle().fill(Theme.tints[i])
                                .frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(.white, lineWidth: macro.tint == i ? 2.5 : 0))
                                .onTapGesture { macro.tint = i }
                                .frame(maxWidth: .infinity)
                        }
                    }
                } header: {
                    Text("Button")
                }

                Section {
                    if macro.steps.isEmpty {
                        Text("No steps yet. Add a shortcut, text, a pause or a media key below.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(macro.steps.enumerated()), id: \.offset) { _, step in
                        Text(step.summary(platform: hub.settings.platform))
                    }
                    .onDelete { macro.steps.remove(atOffsets: $0) }
                    .onMove { macro.steps.move(fromOffsets: $0, toOffset: $1) }

                    Menu {
                        Button("Key Shortcut…", systemImage: "command") { addingCombo = true }
                        Button("Type Text…", systemImage: "textformat") { draftText = ""; addingText = true }
                        Menu("Pause", systemImage: "timer") {
                            ForEach([100, 250, 500, 1000, 2000], id: \.self) { ms in
                                Button("\(ms) ms") { macro.steps.append(.delay(milliseconds: ms)) }
                            }
                        }
                        Menu("System Action", systemImage: "macwindow") {
                            ForEach(SystemAction.allCases.filter { $0.isAvailable(on: hub.settings.platform) }, id: \.self) { action in
                                Button(action.title, systemImage: action.symbol) { macro.steps.append(.system(action)) }
                            }
                        }
                        Menu("Media Key", systemImage: "playpause") {
                            ForEach(MediaKey.allCases, id: \.self) { key in
                                Button(key.title, systemImage: key.symbol) { macro.steps.append(.consumer(key.usage)) }
                            }
                        }
                        Menu("Mouse Click", systemImage: "cursorarrow.click") {
                            ForEach(MouseButton.allCases, id: \.self) { button in
                                Button(button.title) { macro.steps.append(.click(button)) }
                            }
                        }
                        Menu("Hold & Release", systemImage: "hand.raised") {
                            Section("Mouse buttons") {
                                ForEach(MouseButton.allCases, id: \.self) { button in
                                    Button("Hold \(button.title)") { macro.steps.append(.buttonDown(button)) }
                                    Button("Release \(button.title)") { macro.steps.append(.buttonUp(button)) }
                                }
                            }
                            Section("Keys") {
                                ForEach([KeyUsage.leftShift, .leftControl, .leftAlt, .leftGUI, .space], id: \.self) { key in
                                    Button("Hold \(KeyMap.label(for: key))") { macro.steps.append(.keyDown(key)) }
                                    Button("Release \(KeyMap.label(for: key))") { macro.steps.append(.keyUp(key)) }
                                }
                            }
                        }
                        Menu("Scroll", systemImage: "arrow.up.and.down") {
                            ForEach([1, 3, 10], id: \.self) { n in
                                Button("Up \(n)") { macro.steps.append(.scroll(dx: 0, dy: n)) }
                                Button("Down \(n)") { macro.steps.append(.scroll(dx: 0, dy: -n)) }
                            }
                            Button("Left 3") { macro.steps.append(.scroll(dx: -3, dy: 0)) }
                            Button("Right 3") { macro.steps.append(.scroll(dx: 3, dy: 0)) }
                        }
                        Button("Move Pointer…", systemImage: "cursorarrow.motionlines") { addingMove = true }
                        if let last = macro.steps.last {
                            Menu("Repeat Last Step", systemImage: "repeat") {
                                ForEach([2, 3, 5, 10, 20], id: \.self) { n in
                                    Button("\(n) times") {
                                        macro.steps.removeLast()
                                        macro.steps.append(.repeatSteps(count: n, steps: [last]))
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Add Step", systemImage: "plus.circle.fill")
                    }
                } header: {
                    HStack {
                        Text("Steps")
                        Spacer()
                        EditButton().font(.caption)
                    }
                } footer: {
                    Text("“System Action” steps adapt to the computer type (⌘ on Mac, Ctrl on Windows and Android, Home and Back keys on Quest and Google TV). Held keys and buttons are let go when the macro ends.")
                }

                Section {
                    Button("Try It Now", systemImage: "play.fill") { hub.run(macro.steps) }
                        .disabled(macro.steps.isEmpty)
                }
            }
            .navigationTitle(macro.title.isEmpty ? "Macro" : macro.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(macro)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $addingMove) {
                MovePicker { dx, dy in macro.steps.append(.move(dx: dx, dy: dy)) }
                    .presentationDetents([.height(300)])
            }
            .sheet(isPresented: $addingCombo) {
                ComboPicker { combo in macro.steps.append(.combo(combo)) }
                    .presentationDetents([.large])
            }
            .alert("Type Text", isPresented: $addingText) {
                TextField("Text to type", text: $draftText)
                Button("Add") { if !draftText.isEmpty { macro.steps.append(.text(draftText)) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Typed using a US keyboard layout.")
            }
        }
    }
}

/// Pick modifiers and a key.
struct ComboPicker: View {
    var onPick: (KeyCombo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var modifiers: Modifiers = []
    @State private var key: KeyUsage?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text(KeyCombo(modifiers, key).modifiers.glyphs + (key.map(KeyMap.label(for:)) ?? ""))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .frame(height: 44)
                HStack(spacing: 8) {
                    toggle(.control, "⌃ Ctrl")
                    toggle(.option, "⌥ Opt/Alt")
                    toggle(.shift, "⇧ Shift")
                    toggle(.command, "⌘ Cmd/Win")
                }
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(KeyMap.pickerKeys, id: \.self) { k in
                            Button(KeyMap.label(for: k)) { key = k }
                                .buttonStyle(KeyButtonStyle(height: 40, font: .system(size: 14, weight: .medium, design: .rounded),
                                                            active: key == k))
                        }
                    }
                }
            }
            .padding()
            .navigationTitle("Key Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        onPick(KeyCombo(modifiers, key))
                        dismiss()
                    }
                    .disabled(key == nil && modifiers.isEmpty)
                }
            }
        }
    }

    private func toggle(_ m: Modifiers, _ title: String) -> some View {
        Button(title) {
            if modifiers.contains(m) { modifiers.remove(m) } else { modifiers.insert(m) }
        }
        .buttonStyle(KeyButtonStyle(height: 38, font: .system(size: 13, weight: .semibold, design: .rounded),
                                    active: modifiers.contains(m)))
    }
}

/// Pick how far to move the pointer.
private struct MovePicker: View {
    var onPick: (Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dx = 0
    @State private var dy = 0

    var body: some View {
        NavigationStack {
            Form {
                Stepper("Right \(dx) px", value: $dx, in: -2000...2000, step: 20)
                Stepper("Down \(dy) px", value: $dy, in: -2000...2000, step: 20)
            }
            .navigationTitle("Move Pointer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        onPick(dx, dy)
                        dismiss()
                    }
                    .disabled(dx == 0 && dy == 0)
                }
            }
        }
    }
}
