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

    /// Search → wait for the search box → type the name → wait for results → Return.
    /// If the waits are too short, the name gets typed into whatever app is in front.
    func steps(wait milliseconds: Int) -> [MacroStep] {
        [.system(.search), .delay(milliseconds: milliseconds), .text(name),
         .delay(milliseconds: milliseconds * 4 / 5), .combo(KeyCombo([], .returnKey))]
    }
}

/// Everything the user can customize: macro pages and launcher apps.
struct LibraryData: Codable {
    var pages: [MacroPage]
    var apps: [LauncherApp]
    /// Built-in pages already offered, so new ones are added once and deleted ones stay deleted.
    var offeredPages: [String]?
}

@Observable
final class Library {
    var pages: [MacroPage] { didSet { save() } }
    var apps: [LauncherApp] { didSet { save() } }
    private var offeredPages: [String]

    private let url: URL

    init(url: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.url = url ?? dir.appendingPathComponent("library.json")
        if let data = try? Data(contentsOf: self.url),
           let decoded = try? JSONDecoder().decode(LibraryData.self, from: data) {
            pages = decoded.pages
            apps = decoded.apps
            // Libraries saved before pages were tracked had the first two built-in pages.
            offeredPages = decoded.offeredPages ?? ["edit", "windows"]
        } else {
            pages = []
            apps = Library.defaultApps
            offeredPages = []
        }
        addNewDefaultPages()
    }

    /// Adds built-in pages this library hasn't been offered yet, keeping the user's own.
    private func addNewDefaultPages() {
        let new = Library.defaultPages.filter { !offeredPages.contains($0.key) }
        guard !new.isEmpty else { return }
        offeredPages += new.map(\.key)
        pages += new.map(\.page)
    }

    func resetToDefaults() {
        offeredPages = Library.defaultPages.map(\.key)
        pages = Library.defaultPages.map(\.page)
        apps = Library.defaultApps
    }

    func exportData() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(LibraryData(pages: pages, apps: apps, offeredPages: offeredPages))) ?? Data()
    }

    func importData(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(LibraryData.self, from: data)
        pages = decoded.pages
        apps = decoded.apps
        offeredPages = decoded.offeredPages ?? offeredPages
    }

    /// The page made for `platform`, if there is one.
    func pageIndex(for platform: HostPlatform) -> Int? {
        pages.firstIndex { $0.platform == platform }
    }

    private func save() {
        try? exportData().write(to: url, options: .atomic)
    }

    // MARK: Defaults

    static var defaultPages: [(key: String, page: MacroPage)] {
        func action(_ a: SystemAction, tint: Int) -> Macro {
            Macro(title: a.title, icon: a.symbol, tint: tint, steps: [.system(a)])
        }
        func media(_ k: MediaKey, tint: Int) -> Macro {
            Macro(title: k.title, icon: k.symbol, tint: tint, steps: [.consumer(k.usage)])
        }
        func key(_ title: String, _ icon: String, _ k: KeyUsage, tint: Int) -> Macro {
            Macro(title: title, icon: icon, tint: tint, steps: [.combo(KeyCombo([], k))])
        }
        /// Grab a Quest panel by its handle (point at it first) and wheel it nearer or farther.
        func panelDepth(closer: Bool) -> Macro {
            Macro(title: closer ? "Panel Closer" : "Panel Farther",
                  icon: closer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", tint: 4,
                  steps: [.buttonDown(.left), .delay(milliseconds: 120),
                          .repeatSteps(count: 4, steps: [.scroll(dx: 0, dy: closer ? -1 : 1), .delay(milliseconds: 40)]),
                          .buttonUp(.left)])
        }
        return [
            ("edit", MacroPage(name: "Edit", macros: [
                action(.copy, tint: 0), action(.paste, tint: 0), action(.cut, tint: 0), action(.selectAll, tint: 0),
                action(.undo, tint: 1), action(.redo, tint: 1), action(.find, tint: 1), action(.save, tint: 1),
                action(.newTab, tint: 2), action(.closeWindow, tint: 2), action(.quitApp, tint: 3), action(.screenshot, tint: 2),
            ])),
            ("windows", MacroPage(name: "Windows", macros: [
                action(.missionControl, tint: 4), action(.appWindows, tint: 4), action(.showDesktop, tint: 4), action(.appSwitcher, tint: 4),
                action(.previousSpace, tint: 5), action(.nextSpace, tint: 5), action(.zoomOut, tint: 5), action(.zoomIn, tint: 5),
                action(.search, tint: 6), action(.lockScreen, tint: 3),
                Macro(title: "Sign-off", icon: "signature", tint: 6, steps: [.text("Thanks,\n")]),
            ])),
            ("browser", MacroPage(name: "Browser", macros: [
                action(.back, tint: 0), action(.forward, tint: 0), action(.reload, tint: 0), action(.addressBar, tint: 0),
                action(.previousTab, tint: 5), action(.nextTab, tint: 5), action(.newTab, tint: 2), action(.closeTab, tint: 3),
                action(.find, tint: 1), action(.zoomOut, tint: 1), action(.zoomIn, tint: 1),
                Macro(title: "Top", icon: "arrow.up.to.line", tint: 1, steps: [.combo(KeyCombo([], .home))]),
            ])),
            ("quest", MacroPage(name: "Quest", macros: [
                action(.back, tint: 0), action(.home, tint: 0), action(.recents, tint: 0),
                Macro(title: "Meta Key", icon: "circle.circle", tint: 4, steps: [.combo(KeyCombo(.command, nil))]),
                action(.addressBar, tint: 5), action(.reload, tint: 5), action(.newTab, tint: 5), action(.closeTab, tint: 5),
                panelDepth(closer: true), panelDepth(closer: false), action(.screenshot, tint: 2),
                media(.playPause, tint: 2), media(.volumeDown, tint: 6), media(.volumeUp, tint: 6), media(.mute, tint: 6),
            ], platform: .quest)),
            ("tv", MacroPage(name: "TV", macros: [
                action(.home, tint: 0), action(.back, tint: 0), action(.menu, tint: 0), action(.assistant, tint: 4),
                key("Up", "arrowtriangle.up.fill", .upArrow, tint: 1), key("OK", "circle.fill", .returnKey, tint: 2),
                key("Down", "arrowtriangle.down.fill", .downArrow, tint: 1), media(.power, tint: 3),
                key("Left", "arrowtriangle.left.fill", .leftArrow, tint: 1), media(.playPause, tint: 2),
                key("Right", "arrowtriangle.right.fill", .rightArrow, tint: 1), media(.mute, tint: 6),
                media(.rewind, tint: 5), media(.fastForward, tint: 5), media(.channelDown, tint: 5), media(.channelUp, tint: 5),
            ], platform: .androidTV)),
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
