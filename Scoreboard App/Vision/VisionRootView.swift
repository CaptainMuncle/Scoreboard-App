import SwiftUI

/// SCOPED Vision's five tabs from the design guide: Home, Games, Record, Teams, You.
/// Black everywhere, orange ball for live and shots.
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
        .tint(Theme.accent)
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
        .onAppear {
            ScopedFonts.register()
            SD.registerFonts()
        }
    }
}

/// Record tab: one big orange button that opens the live camera.
/// It shows right away (no black loading screen); the camera warms up after the tap.
struct RecordLaunchView: View {
    @State private var recording = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SDCodeLabel("Record")
                Spacer()
                SDLiveTag(text: "LIVE")
            }
            Text("Record live")
                .font(SD.condensed(38))
                .foregroundStyle(.white)
            Text("Point the phone at the court. SCOPED tracks the hoop, makes and misses while you film, and the game shows up under Games when you stop.")
                .font(SD.body(16))
                .foregroundStyle(SD.mutedOnInk)
            Spacer()
            Button {
                recording = true
            } label: {
                Label("Record the court", systemImage: "record.circle.fill")
            }
            .buttonStyle(SDButtonStyle(primary: true))
            Button {
                ScreenRecorder.shared.start()
            } label: {
                Label("Record a game in another app", systemImage: "rectangle.on.rectangle")
            }
            .buttonStyle(SDButtonStyle(primary: false))
            Text("Plays the game in Hudl, YouTube or any app and sends it to SCOPED Cloud for stats.")
                .font(SD.body(13))
                .foregroundStyle(SD.mutedOnInk)
            Text("Moving-camera tracking is in beta and lives in its own project for now.")
                .font(SD.mono(11))
                .foregroundStyle(SD.mutedOnInk)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.ink)
        .fullScreenCover(isPresented: $recording) {
            TrackingScreen()
                .overlay(alignment: .topLeading) {
                    Button("Close", systemImage: "xmark") { recording = false }
                        .labelStyle(.iconOnly)
                        .font(.title3.bold())
                        .frame(width: SD.minTouch, height: SD.minTouch)
                        .background(SD.inkRaised.opacity(0.8), in: Circle())
                        .foregroundStyle(.white)
                        .padding()
                }
        }
    }
}

/// You tab: the SCOPED Cloud account, grade level, rules and flags, and the legal pages.
struct VisionYouView: View {
    @AppStorage("lensLevel") private var level = "hs"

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

                LegalSection()
            }
            .scrollContentBackground(.hidden)
            .background(SD.ink)
            .navigationTitle("You")
            .onChange(of: level) { _, _ in Task { await GameFocus.shared.refreshLens() } }
        }
    }
}
