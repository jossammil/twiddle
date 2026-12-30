import HIDKit
import SwiftUI
import UIKit

/// "Aa": brings up the iPhone keyboard and types everything into the computer.
struct KeyboardPanel: View {
    @Environment(InputHub.self) private var hub
    @State private var focused = true
    @State private var showComposer = false
    @State private var clipsSheet: ClipsSheet?

    private enum ClipsSheet: Int, Identifiable {
        case list, scan
        var id: Int { rawValue }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button { hub.tap(.escape) } label: { Text("esc") }
                    .buttonStyle(KeyButtonStyle(height: 40))
                Button { hub.tap(.tab) } label: { Image(systemName: "arrow.right.to.line") }
                    .buttonStyle(KeyButtonStyle(height: 40))
                ForEach([KeyUsage.leftArrow, .upArrow, .downArrow, .rightArrow], id: \.self) { key in
                    HoldKey(height: 40, onDown: { hub.keyDown(key) }, onUp: { hub.keyUp(key) }) {
                        Text(KeyMap.label(for: key))
                    }
                }
                Button { hub.tap(.deleteForward) } label: { Image(systemName: "delete.right") }
                    .buttonStyle(KeyButtonStyle(height: 40))
            }
            HStack(spacing: 6) {
                Button {
                    if let text = UIPasteboard.general.string {
                        hub.type(text)
                    } else {
                        hub.notice("The iPhone clipboard has no text")
                    }
                } label: {
                    Label("Type clipboard", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(KeyButtonStyle(height: 40, font: .system(size: 14, weight: .medium, design: .rounded)))

                Button { showComposer = true } label: {
                    Label("Compose…", systemImage: "square.and.pencil")
                }
                .buttonStyle(KeyButtonStyle(height: 40, font: .system(size: 14, weight: .medium, design: .rounded)))

                Button { focused.toggle() } label: {
                    Image(systemName: focused ? "keyboard.chevron.compact.down" : "keyboard")
                }
                .buttonStyle(KeyButtonStyle(height: 40))
                .frame(width: 56)
            }
            HStack(spacing: 6) {
                Button { openClips(.scan) } label: {
                    Label("Scan", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(KeyButtonStyle(height: 40, font: .system(size: 14, weight: .medium, design: .rounded)))
                .accessibilityHint("Reads text off the computer's screen with the camera")

                Button { openClips(.list) } label: {
                    Label(hub.clips.all.isEmpty ? "Clips" : "Clips (\(hub.clips.all.count))", systemImage: "list.clipboard")
                }
                .buttonStyle(KeyButtonStyle(height: 40, font: .system(size: 14, weight: .medium, design: .rounded)))
            }
            KeyCaptureField(isFocused: $focused,
                            onText: { hub.type($0) },
                            onBackspace: { hub.tap(.backspace) },
                            onReturn: { hub.tap(.returnKey) })
                .frame(width: 1, height: 1)
                .opacity(0.01)
        }
        .sheet(isPresented: $showComposer) {
            ComposeSheet { text, pressReturn in
                hub.type(text)
                if pressReturn { hub.tap(.returnKey) }
            }
                .presentationDetents([.medium])
        }
        .sheet(item: $clipsSheet, onDismiss: { focused = true }) { sheet in
            ClipsView(scanFirst: sheet == .scan)
        }
        .onAppear { focused = true }
    }

    /// The iPhone keyboard would cover the sheet.
    private func openClips(_ sheet: ClipsSheet) {
        focused = false
        clipsSheet = sheet
    }
}

/// An invisible text field: whatever the iPhone keyboard (or dictation) types is
/// forwarded as key presses, and the field itself stays empty.
struct KeyCaptureField: UIViewRepresentable {
    @Binding var isFocused: Bool
    var onText: (String) -> Void
    var onBackspace: () -> Void
    var onReturn: () -> Void

    func makeUIView(context: Context) -> CaptureTextField {
        let field = CaptureTextField()
        field.delegate = context.coordinator
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.inlinePredictionType = .no
        field.keyboardAppearance = .dark
        field.returnKeyType = .default
        field.tintColor = .clear
        return field
    }

    func updateUIView(_ field: CaptureTextField, context: Context) {
        context.coordinator.parent = self
        field.onBackspace = onBackspace
        DispatchQueue.main.async {
            if isFocused, !field.isFirstResponder { field.becomeFirstResponder() }
            if !isFocused, field.isFirstResponder { field.resignFirstResponder() }
        }
    }

    static func dismantleUIView(_ field: CaptureTextField, coordinator: Coordinator) {
        field.resignFirstResponder()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: KeyCaptureField

        init(parent: KeyCaptureField) { self.parent = parent }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            if range.length > 0 {
                for _ in 0..<range.length { parent.onBackspace() }
            }
            if !string.isEmpty {
                if string == "\n" { parent.onReturn() } else { parent.onText(string) }
            }
            return false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onReturn()
            return false
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.isFocused { parent.isFocused = false }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.isFocused { parent.isFocused = true }
        }
    }
}

final class CaptureTextField: UITextField {
    var onBackspace: (() -> Void)?

    /// The field is always empty, so UIKit's own delete does nothing; send it ourselves.
    override func deleteBackward() {
        onBackspace?()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { false }
}

/// Write or dictate longer text on the phone, fix it up, then send it all at once —
/// steadier than live typing on slow hosts such as a headset.
struct ComposeSheet: View {
    var send: (String, Bool) -> Void
    @State private var text = ""
    @AppStorage("composeReturn") private var pressReturn = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                TextEditor(text: $text)
                    .font(.body)
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                Toggle("Press Return after typing", isOn: $pressReturn)
                    .font(.subheadline)
            }
            .padding()
                .navigationTitle("Compose")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Type it") {
                            send(text, pressReturn)
                            dismiss()
                        }
                        .disabled(text.isEmpty)
                    }
                }
        }
    }
}
