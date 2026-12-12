import SwiftUI

/// A floating card over the real screen: changes apply as you make them, so you can
/// try positions with the phone where you'll use it.
struct LayoutEditor: View {
    @Environment(InputHub.self) private var hub
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Binding var alignment: Alignment
    @State private var renaming = false
    @State private var newName = ""

    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        @Bindable var settings = hub.settings
        VStack(spacing: 8) {
            header(settings)
            ScrollView {
                VStack(spacing: 10) {
                    if isLandscape {
                        landscapeControls(settings)
                    } else {
                        portraitControls(settings)
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(12)
        .frame(maxWidth: 460, maxHeight: isLandscape ? 220 : 330)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.surfaceEdge, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .alert("Layout name", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { hub.settings.layout.name = name }
            }
        }
    }

    private func header(_ settings: AppSettings) -> some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Layout", selection: Binding(get: { settings.activeLayoutID }, set: { settings.activeLayoutID = $0 })) {
                    ForEach(settings.layouts) { Text($0.name).tag($0.id) }
                }
                Divider()
                Button("Save as New Layout", systemImage: "plus.square.on.square") {
                    var copy = settings.layout
                    copy.id = UUID()
                    copy.name = settings.layout.name + " copy"
                    settings.layout = copy
                    newName = copy.name
                    renaming = true
                }
                Button("Rename…", systemImage: "pencil") {
                    newName = settings.layout.name
                    renaming = true
                }
                Button("Reset This Layout", systemImage: "arrow.counterclockwise") {
                    settings.layout = settings.layout.reset()
                }
                if settings.layouts.count > 1 {
                    Button("Delete This Layout", systemImage: "trash", role: .destructive) {
                        let id = settings.activeLayoutID
                        settings.layouts.removeAll { $0.id == id }
                        settings.activeLayoutID = settings.layouts[0].id
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(settings.layout.name).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.label)
            }
            Text(isLandscape ? "Landscape" : "Portrait")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
            Spacer(minLength: 0)
            Button {
                alignment = alignment == .top ? .bottom : .top
            } label: {
                Image(systemName: alignment == .top ? "arrow.down.to.line" : "arrow.up.to.line")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel(alignment == .top ? "Move editor down" : "Move editor up")
            Button("Done") { hub.editingLayout = false }
                .font(.headline)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(.black)
        }
    }

    @ViewBuilder
    private func landscapeControls(_ settings: AppSettings) -> some View {
        @Bindable var settings = settings
        row("Trackpad") {
            Picker("Trackpad", selection: Binding(
                get: { settings.layout.landscape.showPad ? settings.layout.landscape.padSide.rawValue : "off" },
                set: { value in
                    if value == "off" {
                        settings.layout.landscape.showPad = false
                    } else {
                        settings.layout.landscape.showPad = true
                        settings.layout.landscape.padSide = PadSide(rawValue: value) ?? .left
                    }
                })) {
                Text("Left").tag("left")
                Text("Right").tag("right")
                Text("Off").tag("off")
            }
            .pickerStyle(.segmented)
        }
        if settings.layout.landscape.showPad {
            row("Keys width") {
                Slider(value: $settings.layout.landscape.keysWidth, in: 220...520, step: 10)
            }
            row("Keys hidden") {
                Picker("When the keys are hidden", selection: $settings.layout.landscape.slimColumnWhenHidden) {
                    Text("Slim column").tag(true)
                    Text("Full trackpad").tag(false)
                }
                .pickerStyle(.segmented)
            }
            clickControls(placement: $settings.layout.landscape.clickBar,
                          size: $settings.layout.landscape.clickBarSize,
                          scroll: $settings.layout.landscape.scrollStrip)
            Toggle("Top bar in the keys column", isOn: $settings.layout.landscape.compactTopBar)
                .font(.subheadline)
        }
    }

    @ViewBuilder
    private func portraitControls(_ settings: AppSettings) -> some View {
        @Bindable var settings = settings
        row("Trackpad") {
            Picker("Trackpad", selection: Binding(
                get: { settings.layout.portrait.showPad ? (settings.layout.portrait.keysOnTop ? "bottom" : "top") : "off" },
                set: { value in
                    settings.layout.portrait.showPad = value != "off"
                    if value != "off" { settings.layout.portrait.keysOnTop = value == "bottom" }
                })) {
                Text("Top").tag("top")
                Text("Bottom").tag("bottom")
                Text("Off").tag("off")
            }
            .pickerStyle(.segmented)
        }
        if settings.layout.portrait.showPad {
            row("Keys height") {
                Slider(value: $settings.layout.portrait.drawerHeight, in: 150...420, step: 10)
            }
            clickControls(placement: $settings.layout.portrait.clickBar,
                          size: $settings.layout.portrait.clickBarSize,
                          scroll: $settings.layout.portrait.scrollStrip)
        }
    }

    @ViewBuilder
    private func clickControls(placement: Binding<ClickBarPlacement>, size: Binding<Double>, scroll: Binding<Bool>) -> some View {
        row("Click buttons") {
            Picker("Click buttons", selection: placement) {
                ForEach(ClickBarPlacement.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        if placement.wrappedValue != .hidden {
            row("Button size") {
                Slider(value: size, in: 40...110, step: 2)
            }
            Toggle("Scroll strip between the buttons", isOn: scroll)
                .font(.subheadline)
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: 96, alignment: .leading)
            content()
        }
    }
}
