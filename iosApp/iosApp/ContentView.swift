import SwiftUI
import UIKit
import ComposeApp

/// Hosts the shared Compose Multiplatform UI (composeApp/src/iosMain/.../MainViewController.kt).
struct ComposeView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        MainViewControllerKt.MainViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

struct ContentView: View {
    /// The fullscreen video hides the status bar and the home indicator, as Android's immersive mode.
    @State private var immersive = false

    var body: some View {
        // Compose draws its own system-bar backgrounds and handles the keyboard itself.
        ComposeView()
            .ignoresSafeArea()
            .statusBarHidden(immersive)
            .persistentSystemOverlays(immersive ? .hidden : .automatic)
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SimpMusicFullscreenImmersive"))) { note in
                let on = note.userInfo?["on"] as? Bool ?? false
                immersive = on
                AppOrientation.apply(on: on, restorePortrait: note.userInfo?["restorePortrait"] as? Bool ?? true)
            }
    }
}
