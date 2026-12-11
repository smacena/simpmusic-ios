import SwiftUI

@main
struct SimpMusicApp: App {
    @UIApplicationDelegateAdaptor(AppOrientation.self) private var orientation
    @StateObject private var player = PlayerEngine.shared
    @StateObject private var effects = AudioEffects.shared
    @Environment(\.scenePhase) private var phase

    init() {
        AppLog.installCrashHandler()
        Releases.registerBackgroundTask()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(player)
                .environmentObject(effects)
                // TrackMenuItems (long press on any song) reads these two: without them the menu crashed.
                .environmentObject(Library.shared)
                .environmentObject(Downloads.shared)
                .preferredColorScheme(.dark)
                .font(Theme.bodyMedium)
                .onChange(of: phase) { _, value in if value == .active { Backup.autoBackupIfDue(); SmartDownloads.runIfDue(); Task { await Releases.shared.runIfDue() } }
                    if value == .background { Releases.scheduleBackgroundTask() } }
        }
    }
}
