import SwiftUI
import AppIntents

struct SettingsView: View {
    let store: GameStore
    /// SCOPED Cloud sign-in belongs to SCOPED Vision; Bench Tools hides it.
    var showsAccount = true
    /// v6: Bench Tools' You tab is paper; SCOPED Vision's old Team route stays ink.
    var onPaper = false
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("deviceRole") private var deviceRole = DeviceRole.automatic
    @State private var confirmingNewGame = false
    @State private var showingBoards = false

    var body: some View {
        NavigationStack {
            Form {
                #if !BENCH_TOOLS
                if showsAccount {
                    AccountSection(account: TrackingHub.shared.account)
                        .environmentObject(TrackingHub.shared.settings)
                }
                #endif

                Section("Teams") {
                    LabeledContent("Home (your team)") {
                        TextField("HOME", text: binding(\.home.name))
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Away") {
                        TextField("AWAY", text: binding(\.guest.name))
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section {
                    Picker("Format", selection: binding(\.settings.periodCount)) {
                        Text("4 Quarters").tag(4)
                        Text("2 Halves").tag(2)
                    }
                    Stepper("Period: \(store.state.settings.periodMinutes.formatted()) min",
                            value: binding(\.settings.periodMinutes), in: 1...20, step: 1)
                    Stepper("Overtime: \(store.state.settings.overtimeMinutes.formatted()) min",
                            value: binding(\.settings.overtimeMinutes), in: 1...5, step: 1)
                    Stepper("Timeouts per game: \(store.state.settings.timeoutsPerGame)",
                            value: binding(\.settings.timeoutsPerGame), in: 0...8)
                    Picker("Timeout length", selection: binding(\.settings.timeoutSeconds)) {
                        Text("30 sec").tag(30)
                        Text("60 sec").tag(60)
                        Text("75 sec").tag(75)
                    }
                    Stepper("Bonus at \(store.state.settings.bonusFouls) team fouls",
                            value: binding(\.settings.bonusFouls), in: 3...12)
                    Toggle("Reset fouls at halftime", isOn: binding(\.settings.resetFoulsAtHalf))
                    Toggle("Horn at end of period", isOn: binding(\.settings.autoHorn))
                } header: {
                    Text("Game rules")
                } footer: {
                    Text("Period length and timeouts take effect at the next period or new game.")
                }

                Section("Show on scoreboard") {
                    Toggle("Side stat", isOn: binding(\.settings.showFouls))
                    Picker("Side stat tracks", selection: Binding(
                        get: { store.state.settings.sideStat },
                        set: { store.send(.setSideStat($0)) }
                    )) {
                        ForEach(SideStat.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Timeouts left", isOn: binding(\.settings.showTimeouts))
                    Toggle("Possession arrow", isOn: binding(\.settings.showPossession))
                }

                Section {
                    LabeledContent("Apple Watch",
                                   value: store.watch.isWatchReachable ? "Connected" : (store.watch.isWatchAppInstalled ? "Installed" : "Not installed"))
                    Toggle("Keep screen awake", isOn: $keepAwake)
                    Picker("This device is", selection: $deviceRole) {
                        ForEach(DeviceRole.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Devices")
                } footer: {
                    Text("Keep Scoreboard open on your iPhone during games. iOS pauses the iPad link when your iPhone locks.")
                }

                Section {
                    ShortcutsLink()
                        .shortcutsLinkStyle(.automaticOutline)
                } header: {
                    Text("Siri & Action Button")
                } footer: {
                    Text("Say “Start the clock in Scoreboard” or “Add points in Scoreboard”, or assign a Scoreboard action to your iPhone’s Action Button.")
                }

                Section {
                    Button("New Game", systemImage: "arrow.counterclockwise", role: .destructive) {
                        confirmingNewGame = true
                    }
                } footer: {
                    Text("Clears scores, fouls and timeouts. Keeps team names and settings.")
                }

                #if !BENCH_TOOLS
                LegalSection()
                #endif
            }
            .scrollContentBackground(.hidden)
            .background(onPaper ? SD.paper : Theme.background)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("You", kicker: "settings · teams, rules, devices", onInk: !onPaper)
                    .background(onPaper ? SD.paper : Theme.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sdMainButton(onInk: !onPaper) {
                SDMainButton("Connect scoreboard", systemImage: "ipad.landscape", onInk: !onPaper) { showingBoards = true }
            }
            .confirmationDialog("Start a new game?", isPresented: $confirmingNewGame, titleVisibility: .visible) {
                Button("New Game", role: .destructive) { store.newGame() }
            }
            .sheet(isPresented: $showingBoards) {
                BoardPickerView(link: store.board)
                    .presentationDetents([.medium])
            }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<GameState, T>) -> Binding<T> {
        Binding(
            get: { store.state[keyPath: keyPath] },
            set: { value in store.edit { $0[keyPath: keyPath] = value } }
        )
    }
}
