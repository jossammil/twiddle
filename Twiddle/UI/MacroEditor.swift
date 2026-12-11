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
                            ForEach(SystemAction.allCases, id: \.self) { action in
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
                    Text("“System Action” steps adapt to the computer type chosen in Settings (⌘ on Mac, Ctrl/⊞ on Windows).")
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
