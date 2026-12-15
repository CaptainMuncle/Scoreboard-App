import SwiftUI

/// SCOPED Vision's five tabs from the design guide: Home, Games, Record, Teams, You.
/// Design guide v6: black (ink) everywhere, ball orange as the app accent and for live and shots.
/// Each tab: SCOPED header, content, one main button above the tabs.
enum VisionTab: Hashable {
    case home, games, record, teams, you
}

struct VisionRootView: View {
    @State private var tab = VisionTab.home
    /// The film screens still switch between Replay and Stats with the older AppTab values.
    @State private var filmTab = AppTab.replay

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: .home) {
                GamesHomeView()
            }
            Tab("Games", systemImage: "film.stack", value: .games) {
                Group {
                    if filmTab == .stats { StatsTab(tab: $filmTab) } else { ReplayTab(tab: $filmTab) }
                }
            }
            Tab("Record", systemImage: "record.circle", value: .record) {
                RecordLaunchView()
            }
            Tab("Teams", systemImage: "person.2.fill", value: .teams) {
                PlayersTab()
            }
            Tab("You", systemImage: "person.crop.circle", value: .you) {
                VisionYouView()
            }
        }
        .tint(SD.accent)
        .font(SD.body())
        .onChange(of: filmTab) { _, new in
            // Old links into tabs that no longer exist here land on the closest new tab.
            switch new {
            case .games: tab = .home; filmTab = .replay
            case .players: tab = .teams; filmTab = .replay
            case .team, .settings: tab = .you; filmTab = .replay
            case .game, .practice: filmTab = .replay   // those live in Bench Tools now
            case .replay, .stats: break
            }
        }
        .onAppear { SD.registerFonts() }
    }
}

/// Record tab: one live (ball orange) main button that opens the camera.
/// It shows right away (no black loading screen); the camera warms up after the tap.
/// Recording another app (screen recording) is the tile under the explainer.
struct RecordLaunchView: View {
    @State private var recording = false
    @State private var sharingWatch = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SDHeader("Record", kicker: "vision.record · live", onInk: true) {
                // Same second step as the web app's Record screen: let parents follow along.
                SDIconButton("Share watch link", systemImage: "eye", onInk: true) { sharingWatch = true }
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Point the phone at the court. SCOPED tracks the hoop, makes and misses while you film, and the game shows up under Games here and at app.scopedsports.com when you stop.")
                    .font(SD.body(15))
                    .foregroundStyle(SD.mutedOnInk)
                // Record Hudl, YouTube or any app; shows the timer and a Stop button while it runs.
                ScreenRecordTile()
                Text("moving-camera tracking is in beta (own project)")
                    .font(SD.mono(11))
                    .foregroundStyle(SD.mutedOnInk)
            }
            .padding(.horizontal, SD.margin)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.ink)
        .sdMainButton(onInk: true) {
            SDMainButton("Record the court", systemImage: "record.circle.fill", onInk: true, live: true) {
                recording = true
            }
        }
        .sheet(isPresented: $sharingWatch) { WatchLinkSheet() }
        .fullScreenCover(isPresented: $recording) {
            TrackingScreen()
                .overlay(alignment: .topLeading) {
                    Button("Close", systemImage: "xmark") { recording = false }
                        .labelStyle(.iconOnly)
                        .font(SD.body(17, weight: .semibold))
                        .frame(width: SD.minTouch, height: SD.minTouch)
                        .background(SD.inkRaised.opacity(0.8), in: Circle())
                        .foregroundStyle(SD.paper)
                        .padding()
                }
        }
    }
}

/// You tab: the SCOPED Cloud account, grade level, rules and flags, and the legal pages.
/// Main button: Rules and flags (the setting coaches change most after the account).
struct VisionYouView: View {
    @AppStorage("lensLevel") private var level = "hs"
    @State private var showingRules = false

    var body: some View {
        NavigationStack {
            Form {
                AccountSection(account: TrackingHub.shared.account)
                    .environmentObject(TrackingHub.shared.settings)

                Section {
                    Picker("Level", selection: $level) {
                        Text("Youth").tag("youth"); Text("High school").tag("hs"); Text("College").tag("college"); Text("Pro").tag("pro")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Level for grades")
                } footer: {
                    Text("Grades compare each player to this level.")
                }

                Section {
                    NavigationLink("Rules and flags") { RulesView() }
                } footer: {
                    Text("Habits you want and don't want, marked on every game.")
                }

                Section {
                    Link(destination: ScopedLinks.coachWebApp) {
                        Label("Coach app on the web", systemImage: "safari")
                    }
                    Link(destination: ScopedLinks.watchPage) {
                        Label("Watch page for parents", systemImage: "eye")
                    }
                } header: {
                    Text("On the web")
                } footer: {
                    Text("app.scopedsports.com has the same games, stats and teams as this app.")
                }

                LegalSection()
            }
            .scrollContentBackground(.hidden)
            .background(SD.ink)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("You", kicker: "vision.account · level \(level)", onInk: true)
                    .background(SD.ink)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("You")
            .navigationDestination(isPresented: $showingRules) { RulesView() }
            .sdMainButton(onInk: true) {
                SDMainButton("Edit rules and flags", systemImage: "flag", onInk: true) { showingRules = true }
            }
            .onChange(of: level) { _, _ in Task { await GameFocus.shared.refreshLens() } }
        }
    }
}
