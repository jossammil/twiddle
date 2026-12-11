import Foundation
import HIDKit
import Observation

/// An app tile in the launcher: opens the app by name through the host's search.
struct LauncherApp: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    /// SF Symbol name or a single emoji.
    var icon: String
    var tint: Int

    /// Search → type the name → Return.
    var steps: [MacroStep] {
        [.system(.search), .delay(milliseconds: 350), .text(name), .delay(milliseconds: 450), .combo(KeyCombo([], .returnKey))]
    }
}

/// Everything the user can customize: macro pages and launcher apps.
struct LibraryData: Codable {
    var pages: [MacroPage]
    var apps: [LauncherApp]
}

@Observable
final class Library {
    var pages: [MacroPage] { didSet { save() } }
    var apps: [LauncherApp] { didSet { save() } }

    private let url: URL

    init(url: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.url = url ?? dir.appendingPathComponent("library.json")
        if let data = try? Data(contentsOf: self.url),
           let decoded = try? JSONDecoder().decode(LibraryData.self, from: data) {
            pages = decoded.pages
            apps = decoded.apps
        } else {
            pages = Library.defaultPages
            apps = Library.defaultApps
        }
    }

    func resetToDefaults() {
        pages = Library.defaultPages
        apps = Library.defaultApps
    }

    func exportData() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(LibraryData(pages: pages, apps: apps))) ?? Data()
    }

    func importData(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(LibraryData.self, from: data)
        pages = decoded.pages
        apps = decoded.apps
    }

    private func save() {
        try? exportData().write(to: url, options: .atomic)
    }

    // MARK: Defaults

    static var defaultPages: [MacroPage] {
        func action(_ a: SystemAction, tint: Int) -> Macro {
            Macro(title: a.title, icon: a.symbol, tint: tint, steps: [.system(a)])
        }
        return [
            MacroPage(name: "Edit", macros: [
                action(.copy, tint: 0), action(.paste, tint: 0), action(.cut, tint: 0), action(.selectAll, tint: 0),
                action(.undo, tint: 1), action(.redo, tint: 1), action(.find, tint: 1), action(.save, tint: 1),
                action(.newTab, tint: 2), action(.closeWindow, tint: 2), action(.quitApp, tint: 3), action(.screenshot, tint: 2),
            ]),
            MacroPage(name: "Windows", macros: [
                action(.missionControl, tint: 4), action(.appWindows, tint: 4), action(.showDesktop, tint: 4), action(.appSwitcher, tint: 4),
                action(.previousSpace, tint: 5), action(.nextSpace, tint: 5), action(.zoomOut, tint: 5), action(.zoomIn, tint: 5),
                action(.search, tint: 6), action(.lockScreen, tint: 3),
                Macro(title: "Sign-off", icon: "signature", tint: 6, steps: [.text("Thanks,\n")]),
            ]),
        ]
    }

    static var defaultApps: [LauncherApp] {
        [
            LauncherApp(name: "Finder", icon: "folder", tint: 0),
            LauncherApp(name: "Safari", icon: "safari", tint: 0),
            LauncherApp(name: "Mail", icon: "envelope", tint: 0),
            LauncherApp(name: "Messages", icon: "message", tint: 2),
            LauncherApp(name: "Calendar", icon: "calendar", tint: 3),
            LauncherApp(name: "Notes", icon: "note.text", tint: 6),
            LauncherApp(name: "Music", icon: "music.note", tint: 3),
            LauncherApp(name: "Photos", icon: "photo.on.rectangle", tint: 6),
            LauncherApp(name: "Terminal", icon: "terminal", tint: 1),
            LauncherApp(name: "Xcode", icon: "hammer", tint: 0),
            LauncherApp(name: "Calculator", icon: "plusminus", tint: 1),
            LauncherApp(name: "System Settings", icon: "gearshape", tint: 1),
        ]
    }
}
