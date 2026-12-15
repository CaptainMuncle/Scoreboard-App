import SwiftUI
import UIKit

// The old combined app's root screens, kept (not deleted) for reference while the split settles.
// SCOPED Vision now opens VisionRootView and Bench Tools opens BenchRootView; nothing shows these.

struct ControllerRootView: View {
    @State private var store = GameStore.shared
    @State private var tab = AppTab.initial
    @State private var teamPath: [TeamRoute] = []
    @State private var teamCover: TeamRoute?
    @AppStorage("keepAwake") private var keepAwake = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $tab) {
            Tab("Film", systemImage: "viewfinder", value: .games) {
                GamesHomeView()
            }
            Tab("Replay", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: .replay) {
                ReplayTab(tab: $tab)
            }
            Tab("Stats", systemImage: "rectangle.split.3x1", value: .stats) {
                StatsTab(tab: $tab)
            }
            Tab("Players", systemImage: "person.crop.rectangle.stack", value: .players) {
                PlayersTab()
            }
            Tab("Team", systemImage: "person.2.fill", value: .team) {
                TeamTab(store: store, tab: $tab, path: $teamPath, cover: $teamCover)
            }
        }
        .tint(Theme.accent)
        .onChange(of: tab) { _, new in
            // old destinations now live under Team
            switch new {
            case .game: tab = .team; teamPath = [.scoreboard]
            case .practice: tab = .team; teamCover = .practice
            case .settings: tab = .team; teamCover = .settings
            default: break
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: store.actionCount)
        .task { store.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // iOS pauses the iPad link while the phone is locked; repair it on return.
                store.board.resume()
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            ScopedFonts.register()
            if [.game, .practice, .settings].contains(tab) {
                let start = tab
                tab = .team
                if start == .game { teamPath = [.scoreboard] } else { teamCover = start == .practice ? .practice : .settings }
            }
        }
        .onChange(of: keepAwake) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
    }
}

struct ContentView: View {
    @AppStorage("deviceRole") private var deviceRole = DeviceRole.automatic

    var body: some View {
        switch deviceRole.resolved {
        case .display:
            DisplayRootView()
        default:
            ControllerRootView()
        }
    }
}

#Preview {
    ContentView()
}
