import SwiftUI
import UIKit

@main
struct iOSApp: App {
    @UIApplicationDelegateAdaptor(AppOrientation.self) private var orientation

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

/// Locks the orientation the way SCREEN_ORIENTATION_LANDSCAPE does on Android: landscape only while
/// the fullscreen video is up, free (as Info.plist allows) everywhere else.
final class AppOrientation: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    /// FullScreenRotationImmersive (FullscreenPlayer.ios.kt): `on` turns landscape on; leaving goes back
    /// to the orientation the screen was opened in, then unlocks.
    static func apply(on: Bool, restorePortrait: Bool) {
        mask = on ? .landscape : .allButUpsideDown
        let target: UIInterfaceOrientationMask = on ? .landscape : (restorePortrait ? .portrait : .landscape)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
    }
}
