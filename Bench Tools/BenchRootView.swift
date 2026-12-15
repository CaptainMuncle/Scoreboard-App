import SwiftUI
import UIKit

/// Bench Tools' five tabs from the design guide: Home, Practice, Score, Library, You.
/// Planning tabs are white paper; Score is black because it is live.
enum BenchTab: Hashable {
    case home, practice, score, library, you
}

struct BenchRootView: View {
    @State private var store = GameStore.shared
    @State private var tab = BenchTab.home
    /// The scoreboard screen still reports where to go with the older AppTab values.
    @State private var scoreTab = AppTab.game
    @AppStorage("keepAwake") private var keepAwake = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: .home) {
                BenchHomeView(store: store, tab: $tab)
                    .environment(\.colorScheme, .light)
            }
            Tab("Practice", systemImage: "stopwatch.fill", value: .practice) {
                PracticeView(store: store)
                    .environment(\.colorScheme, .light)
            }
            Tab("Score", systemImage: "sportscourt.fill", value: .score) {
                NavigationStack {
                    GameControlView(store: store, tab: $scoreTab)
                }
                .environment(\.colorScheme, .dark)
            }
            Tab("Library", systemImage: "books.vertical.fill", value: .library) {
                BenchLibraryView(store: store, tab: $tab)
                    .environment(\.colorScheme, .light)
            }
            Tab("You", systemImage: "person.crop.circle", value: .you) {
                SettingsView(store: store, showsAccount: false)
                    .environment(\.colorScheme, .dark)
            }
        }
        .tint(SD.ball)
        .onChange(of: scoreTab) { _, new in
            switch new {
            case .practice: tab = .practice
            case .settings, .team: tab = .you
            default: break
            }
            scoreTab = .game
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: store.actionCount)
        .task { store.start() }
        .onChange(of: scenePhase) { _, phase in
            // iOS pauses the iPad link while the phone is locked; repair it on return.
            if phase == .active { store.board.resume() }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            ScopedFonts.register()
            SD.registerFonts()
        }
        .onChange(of: keepAwake) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
    }
}

/// Home: what's next today, on paper.
struct BenchHomeView: View {
    let store: GameStore
    @Binding var tab: BenchTab

    private var drillCount: Int { store.drills.count }
    private var minutes: Int { Int(store.totalMinutes.rounded()) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SDCodeLabel("Bench tools", onInk: false)
                    Text("Today")
                        .font(SD.brush(40))
                        .foregroundStyle(SD.ink)

                    SDCard {
                        SDCodeLabel("Practice", onInk: false)
                        Text(drillCount == 0 ? "No plan yet" : "\(drillCount) drills, \(minutes) min")
                            .font(SD.grotesk(22))
                            .foregroundStyle(SD.ink)
                        if let drill = store.currentDrill {
                            Text("Now: \(drill.name)")
                                .foregroundStyle(SD.Playstyle.earth.textOnPaper)
                        } else {
                            Text("Starts \(store.practiceStart.formatted(date: .omitted, time: .shortened))")
                                .foregroundStyle(SD.mutedOnPaper)
                        }
                        Button("Open practice plan") { tab = .practice }
                            .buttonStyle(SDButtonStyle(primary: false, onInk: false))
                    }

                    SDCard(onInk: true) {
                        HStack {
                            SDCodeLabel("Game day")
                            Spacer()
                            SDLiveTag(text: "LIVE")
                        }
                        HStack(alignment: .firstTextBaseline) {
                            scoreColumn(store.state.home.name, store.state.home.score)
                            Spacer()
                            Text("–").font(SD.grotesk(28)).foregroundStyle(SD.mutedOnInk)
                            Spacer()
                            scoreColumn(store.state.guest.name, store.state.guest.score)
                        }
                        Button("Open scoreboard") { tab = .score }
                            .buttonStyle(SDButtonStyle(primary: true))
                    }

                    SDCard {
                        SDCodeLabel("Library", onInk: false)
                        Text("Plays and drills")
                            .font(SD.grotesk(22))
                            .foregroundStyle(SD.ink)
                        HStack(spacing: 8) {
                            ForEach(SD.Playstyle.allCases) { style in
                                SDPlayerDisc(style: style, size: 26)
                            }
                            SDPlayerDisc(style: nil, size: 26)
                        }
                        Button("Open library") { tab = .library }
                            .buttonStyle(SDButtonStyle(primary: false, onInk: false))
                    }
                }
                .padding(20)
            }
            .background(SD.paper)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func scoreColumn(_ name: String, _ score: Int) -> some View {
        VStack(spacing: 2) {
            Text(name.uppercased()).font(SD.mono(12)).foregroundStyle(SD.mutedOnInk)
            Text("\(score)").font(SD.grotesk(40)).foregroundStyle(.white)
        }
    }
}

/// Library: the play creator and the drills from the practice plan.
struct BenchLibraryView: View {
    let store: GameStore
    @Binding var tab: BenchTab

    private struct DrillGroup: Identifiable {
        let name: String
        let drills: [Drill]
        var id: String { name }
    }

    /// Drills grouped by practice block ("FAST", "FLOW"), in plan order.
    private var sections: [DrillGroup] {
        var order: [String] = []
        var groups: [String: [Drill]] = [:]
        for drill in store.drills {
            let key = drill.section.isEmpty ? "Other" : drill.section
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(drill)
        }
        return order.map { DrillGroup(name: $0, drills: groups[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        PlayCreatorWebView()
                            .ignoresSafeArea(edges: .bottom)
                            .navigationTitle("Play creator")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Play creator", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                } header: {
                    SDCodeLabel("Plays", onInk: false)
                } footer: {
                    Text("Same court, players and lines as the SCOPED game. Opens the web play creator until the native one is built.")
                }

                ForEach(sections) { section in
                    Section {
                        ForEach(section.drills) { drill in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(drill.name).font(.headline).foregroundStyle(SD.ink)
                                Text("\(drill.minutes.formatted()) min" + (drill.notes.isEmpty ? "" : " · \(drill.notes)"))
                                    .font(.subheadline)
                                    .foregroundStyle(SD.mutedOnPaper)
                                    .lineLimit(2)
                            }
                            .listRowBackground(SD.card)
                        }
                    } header: {
                        SDCodeLabel(section.name, onInk: false)
                    }
                }

                if store.drills.isEmpty {
                    Section {
                        Button("Add drills in the practice plan") { tab = .practice }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SD.paper)
            .navigationTitle("Library")
        }
    }
}
