import SwiftUI

@main
struct TwiddleApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings: AppSettings
    @State private var hub: InputHub
    @State private var library = Library()
    @State private var updater = Updater()

    init() {
        let settings = AppSettings()
        OrientationController.shared.apply(settings.orientation)
        _settings = State(initialValue: settings)
        _hub = State(initialValue: InputHub(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(hub)
                .environment(library)
                .environment(updater)
                .onAppear {
                    hub.start()
                    if settings.autoCheckUpdates { updater.check(channel: settings.updateChannel) }
                }
        }
    }
}
