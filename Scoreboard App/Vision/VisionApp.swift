import SwiftUI

/// SCOPED Vision: record live, track the hoop, review film and stats.
/// The scoreboard, practice plans and play library moved to the Bench Tools app.
@main struct ScopedApp: App {
    /// Only used to hold landscape while the Record camera is open.
    @UIApplicationDelegateAdaptor(TrackingAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            VisionRootView()
                .tint(Theme.accent)
                // SCOPED Vision is all black for now (design guide).
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { ScreenRecorder.startIfRequested() }
                }
        }
    }
}
