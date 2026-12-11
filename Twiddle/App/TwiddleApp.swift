import SwiftUI

@main
struct TwiddleApp: App {
    @State private var settings: AppSettings
    @State private var hub: InputHub
    @State private var library = Library()

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _hub = State(initialValue: InputHub(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(hub)
                .environment(library)
                .onAppear { hub.start() }
        }
    }
}
