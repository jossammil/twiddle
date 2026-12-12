import HIDKit
import SwiftUI

/// "#": a macropad — pages of buttons that send shortcuts, text, media keys, or sequences.
struct MacroPanel: View {
    @Environment(InputHub.self) private var hub
    @Environment(Library.self) private var library
    @State private var pageIndex = 0
    @State private var editing: Macro?
    @State private var editingPage: MacroPage?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(library.pages.enumerated()), id: \.element.id) { index, page in
                            Button(page.name) { pageIndex = index }
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(Capsule().fill(index == currentIndex ? Theme.accent : Theme.key))
                                .foregroundStyle(index == currentIndex ? .black : Theme.label)
                                .contextMenu {
                                    Button("Rename", systemImage: "pencil") { editingPage = page }
                                    Button("Delete Page", systemImage: "trash", role: .destructive) { deletePage(page) }
                                }
                        }
                        Button {
                            library.pages.append(MacroPage(name: "Page \(library.pages.count + 1)", macros: []))
                            pageIndex = library.pages.count - 1
                        } label: {
                            Image(systemName: "plus").frame(width: 30, height: 30)
                                .background(Circle().fill(Theme.key))
                        }
                        .foregroundStyle(Theme.label)
                        .accessibilityLabel("Add page")
                    }
                }
                if hub.isRunningMacro {
                    Button { hub.cancelMacro() } label: {
                        Image(systemName: "stop.fill").frame(width: 30, height: 30).background(Circle().fill(Theme.danger))
                    }
                    .foregroundStyle(.black)
                    .accessibilityLabel("Stop macro")
                }
            }

            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    if let page = currentPage {
                        ForEach(page.macros) { macro in
                            let available = macro.isAvailable(on: hub.settings.platform)
                            MacroTile(title: macro.title, icon: macro.icon, tint: macro.tint) {
                                if available {
                                    hub.run(macro.steps)
                                } else {
                                    hub.notice("\(macro.title) isn't available on \(hub.settings.platform.displayName)")
                                }
                            }
                            .opacity(available ? 1 : 0.35)
                            .contextMenu {
                                Button("Edit", systemImage: "pencil") { editing = macro }
                                Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(macro) }
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(macro) }
                            }
                        }
                    }
                    Button {
                        editing = Macro(title: "New", icon: "star", tint: 0, steps: [])
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 20))
                            Text("Add").font(.system(size: 11, weight: .medium, design: .rounded))
                        }
                        .foregroundStyle(Theme.secondaryLabel)
                        .frame(maxWidth: .infinity, minHeight: 66)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                                .strokeBorder(Theme.secondaryLabel.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        )
                    }
                    .accessibilityLabel("Add macro")
                }
            }
            .scrollIndicators(.hidden)
            Text("Long-press a button to edit it")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .onChange(of: hub.settings.platform, initial: true) { _, platform in
            // Open on the page made for this kind of device, if there is one.
            if let i = library.pageIndex(for: platform) { pageIndex = i }
        }
        .sheet(item: $editing) { macro in
            MacroEditor(macro: macro) { saved in save(saved) }
        }
        .alert("Rename Page", isPresented: Binding(get: { editingPage != nil }, set: { if !$0 { editingPage = nil } })) {
            TextField("Name", text: Binding(get: { editingPage?.name ?? "" }, set: { editingPage?.name = $0 }))
            Button("Save") {
                if let page = editingPage, let i = library.pages.firstIndex(where: { $0.id == page.id }) {
                    library.pages[i].name = page.name
                }
                editingPage = nil
            }
            Button("Cancel", role: .cancel) { editingPage = nil }
        }
    }

    private var currentIndex: Int { min(pageIndex, max(library.pages.count - 1, 0)) }
    private var currentPage: MacroPage? { library.pages.indices.contains(currentIndex) ? library.pages[currentIndex] : nil }

    private func save(_ macro: Macro) {
        if library.pages.isEmpty { library.pages = [MacroPage(name: "Macros", macros: [])] }
        let p = currentIndex
        if let i = library.pages[p].macros.firstIndex(where: { $0.id == macro.id }) {
            library.pages[p].macros[i] = macro
        } else {
            library.pages[p].macros.append(macro)
        }
    }

    private func duplicate(_ macro: Macro) {
        var copy = macro
        copy.id = UUID()
        copy.title += " copy"
        library.pages[currentIndex].macros.append(copy)
    }

    private func delete(_ macro: Macro) {
        library.pages[currentIndex].macros.removeAll { $0.id == macro.id }
    }

    private func deletePage(_ page: MacroPage) {
        library.pages.removeAll { $0.id == page.id }
        pageIndex = 0
    }
}

struct MacroTile: View {
    var title: String
    var icon: String
    var tint: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                IconView(icon: icon, size: 20)
                    .foregroundStyle(Theme.tint(tint))
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Theme.label)
            }
            .padding(.horizontal, 4)
        }
        .buttonStyle(KeyButtonStyle(height: 66))
    }
}
