import SwiftUI

/// Places reachable from the Team tab.
enum TeamRoute: Hashable, Identifiable {
    case rules, scoreboard, practice, settings
    var id: Self { self }
    /// Practice and Settings bring their own navigation, so they open full screen instead of being pushed.
    var opensFullScreen: Bool { self == .practice || self == .settings }
}

/// Team tab: the coach's tools around the film.
struct TeamTab: View {
    let store: GameStore
    @Binding var tab: AppTab
    @Binding var path: [TeamRoute]
    @Binding var cover: TeamRoute?
    @AppStorage("lensLevel") private var level = "hs"

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("TEAM").font(SD.title(30)).tracking(1.5).padding(.top, 8)
                    hubRow(.rules, "flag.fill", "Rules and flags", "Habits you want and don't want, marked on every game")
                    hubRow(.scoreboard, "sportscourt.fill", "Live scoreboard", "Run the clock and score by hand on game day")
                    hubRow(.practice, "stopwatch.fill", "Practice plans", "Plans, drills and the camera coach")
                    hubRow(.settings, "gearshape.fill", "Settings", "SCOPED Cloud account, scoreboard and app settings")
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Level for grades")
                        Picker("Level", selection: $level) {
                            Text("Youth").tag("youth"); Text("High school").tag("hs"); Text("College").tag("college"); Text("Pro").tag("pro")
                        }
                        .pickerStyle(.segmented)
                        Text("Grades compare each player to this level.").font(SD.body(13)).foregroundStyle(.secondary)
                    }
                    .hairPanel()
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: level) { _, _ in Task { await GameFocus.shared.refreshLens() } }
            .navigationDestination(for: TeamRoute.self) { route in
                switch route {
                case .rules: RulesView()
                case .scoreboard: GameControlView(store: store, tab: $tab)
                case .practice, .settings: EmptyView()
                }
            }
            .fullScreenCover(item: $cover) { route in
                Group {
                    if route == .practice { PracticeView(store: store) } else { SettingsView(store: store) }
                }
                .overlay(alignment: .bottomLeading) {
                    Button { cover = nil } label: {
                        Label("Team", systemImage: "chevron.left")
                            .font(SD.stat(14)).tracking(1)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Theme.accent, in: Capsule())
                            .foregroundStyle(SD.ink)
                    }
                    .padding(16)
                }
            }
        }
    }

    @ViewBuilder
    private func hubRow(_ route: TeamRoute, _ icon: String, _ title: String, _ sub: String) -> some View {
        if route.opensFullScreen {
            Button { cover = route } label: { hubLabel(icon, title, sub) }.buttonStyle(.plain)
        } else {
            NavigationLink(value: route) { hubLabel(icon, title, sub) }.buttonStyle(.plain)
        }
    }

    private func hubLabel(_ icon: String, _ title: String, _ sub: String) -> some View {
            HStack(spacing: 12) {
                Image(systemName: icon).font(SD.title(20)).foregroundStyle(Theme.accent).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased()).font(SD.stat(16)).tracking(1.2).foregroundStyle(SD.paper)
                    Text(sub).font(SD.body(13)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .hairPanel(padding: 14)
    }
}

/// Switch coaching rules on and off; Lens re-reads the focused game.
struct RulesView: View {
    @State private var off = LensProvider.rulesOff

    var body: some View {
        List {
            Section {
                Text("Green flags mark what you want to see more of; red flags mark what you don't. Every flag opens its moment in the replay and counts toward the player's grades.")
                    .font(SD.body(13)).foregroundStyle(.secondary)
            }
            Section("Want to see") { ForEach(LensProvider.ruleDefs.filter(\.good)) { row($0) } }
            Section("Don't want to see") { ForEach(LensProvider.ruleDefs.filter { !$0.good }) { row($0) } }
        }
        .navigationTitle("Rules and flags")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { Task { await GameFocus.shared.refreshLens() } }
    }

    private func row(_ r: LensRuleDef) -> some View {
        Toggle(isOn: Binding(
            get: { !off.contains(r.id) },
            set: { on in
                if on { off.remove(r.id) } else { off.insert(r.id) }
                LensProvider.rulesOff = off
            })) {
            HStack(spacing: 8) {
                Circle().fill(r.good ? Theme.go : Theme.stop).frame(width: 8, height: 8)
                Text(r.name)
            }
        }
        .tint(Theme.go)
    }
}
