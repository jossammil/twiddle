import HIDKit
import SwiftUI
import UIKit

/// Texts that came to the phone, to paste elsewhere or type into the computer.
struct ClipsView: View {
    /// Open with the camera on.
    var scanFirst = false
    @Environment(InputHub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @AppStorage("copyScans") private var copyScans = true
    @State private var scanning = false
    @State private var opened = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { scanning = true } label: {
                        Label("Scan Text from a Screen", systemImage: "qrcode.viewfinder")
                    }
                    HStack {
                        Text("Add the iPhone's clipboard")
                        Spacer()
                        PasteButton(payloadType: String.self) { texts in
                            let text = texts.joined(separator: "\n")
                            Task { @MainActor in hub.clips.add(text, from: .pasted) }
                        }
                        .labelStyle(.titleOnly)
                    }
                    Toggle("Copy scanned text to the iPhone", isOn: $copyScans)
                } footer: {
                    if let notice { Text(notice).foregroundStyle(Theme.accent) }
                }

                if !hub.clips.all.isEmpty {
                    Section {
                        ForEach(hub.clips.all) { clip in
                            ClipRow(clip: clip) { dismiss() }
                                .swipeActions {
                                    Button("Delete", role: .destructive) { hub.clips.remove(clip) }
                                }
                        }
                    } footer: {
                        Text("The last \(Clips.limit) texts, until Twiddle quits. They are never saved.")
                    }
                }
            }
            .navigationTitle("Clips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !hub.clips.all.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Clear", role: .destructive) { hub.clips.clear() }
                    }
                }
            }
            .navigationDestination(isPresented: $scanning) {
                ScannerView { text in
                    hub.clips.add(text, from: .scanned)
                    if copyScans { UIPasteboard.general.string = text }
                    let size = "\(text.count.formatted()) character\(text.count == 1 ? "" : "s")"
                    notice = copyScans ? "Read \(size) and copied them. Paste them anywhere on the iPhone." : "Read \(size)."
                    scanning = false
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if scanFirst, !opened { scanning = true }
            opened = true
        }
    }
}

private struct ClipRow: View {
    var clip: Clips.Clip
    /// The text is on its way to the computer: get out of the way.
    var onTyped: () -> Void
    @Environment(InputHub.self) private var hub
    @State private var copied = false

    private var hasLines: Bool { clip.text.contains(where: \.isNewline) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(clip.text.prefix(2000))
                .lineLimit(4)
                .font(.callout)
            HStack(spacing: 8) {
                Text("\(clip.text.count.formatted()) · \(clip.date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityLabel("\(clip.text.count) characters, \(clip.date.formatted(date: .omitted, time: .shortened))")
                Spacer()
                if hasLines {
                    // Return can send a message or run a command.
                    Menu {
                        Button("Type It") { type(clip.text) }
                        Button("Type as One Line") {
                            type(clip.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                        }
                    } label: { Image(systemName: "keyboard") }
                        .accessibilityLabel("Type into the computer")
                } else {
                    Button { type(clip.text) } label: { Image(systemName: "keyboard") }
                        .accessibilityLabel("Type into the computer")
                }
                Button {
                    UIPasteboard.general.string = clip.text
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                    .accessibilityLabel(copied ? "Copied" : "Copy")
                ShareLink(item: clip.text) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share")
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private func type(_ text: String) {
        guard hub.status.isConnected else {
            hub.notice("No computer is connected")
            onTyped()
            return
        }
        hub.type(text)
        onTyped()
    }
}
