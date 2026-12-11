import UIKit

/// Holds the allowed interface orientations and asks the window scene to rotate.
final class OrientationController {
    static let shared = OrientationController()

    private(set) var mask: UIInterfaceOrientationMask = .portrait

    /// Rotates the app to `lock`, even when the phone is lying flat.
    func apply(_ lock: OrientationLock, onError: @escaping @MainActor (String) -> Void = { _ in }) {
        mask = lock.mask
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        for window in scene.windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: lock.mask)) { error in
            let message = "Couldn't rotate: \(error.localizedDescription)"
            Task { @MainActor in onError(message) }
        }
    }

    /// The current interface orientation of the app's window.
    static var current: UIInterfaceOrientation {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
            .effectiveGeometry.interfaceOrientation ?? .portrait
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationController.shared.mask
    }
}
