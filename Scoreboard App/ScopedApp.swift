import SwiftUI

@main struct ScopedApp: App {
    /// Only used to hold landscape while the Track Game camera is open.
    @UIApplicationDelegateAdaptor(TrackingAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(Theme.clock)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { ScreenRecorder.startIfRequested() }
                }
        }
    }
}
