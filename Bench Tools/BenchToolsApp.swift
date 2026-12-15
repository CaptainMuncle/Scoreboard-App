import SwiftUI

/// Bench Tools: the coach's hand tools for practice and game day.
/// Scoreboard (with the iPad big board and the Apple Watch), practice planner, drills and plays.
/// Recording, tracking and film live in the SCOPED Vision app.
@main struct BenchToolsApp: App {
    @AppStorage("deviceRole") private var deviceRole = DeviceRole.automatic

    var body: some Scene {
        WindowGroup {
            switch deviceRole.resolved {
            case .display:
                // An iPad on the wall is the big board the players see.
                DisplayRootView()
                    .preferredColorScheme(.dark)
            default:
                BenchRootView()
                    .tint(SD.accent)
            }
        }
    }
}
