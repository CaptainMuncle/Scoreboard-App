import SwiftUI
import UIKit

enum AppTab: String, Hashable {
    /// The five tabs: Film (games list), Replay, Stats, Players, Team.
    case games, replay, stats, players, team
    /// Older places, now opened from the Team tab (kept so existing links keep working).
    case game, practice, settings

    /// Debug builds can open on a chosen tab with the launch argument `-startTab replay`.
    static var initial: AppTab {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "startTab"), let tab = AppTab(rawValue: name) { return tab }
        #endif
        return .replay
    }
}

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

// MARK: - Game tab (home)

/// One screen, no scrolling: a live board you control by tapping, then Stats and Practice.
struct GameControlView: View {
    let store: GameStore
    @Binding var tab: AppTab

    @State private var showingClockEditor = false
    @State private var showingMessages = false
    @State private var showingBoards = false
    @State private var confirmingNewGame = false
    @State private var showingTracker = false

    private var state: GameState { store.state }

    var body: some View {
        VStack(spacing: 10) {
            ScoreboardView(state: state) { store.send($0) }
                .aspectRatio(1.5, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.12)))
                // The board gets its full width first; the cards below share what's left.
                .layoutPriority(1)

            quickButtons

            if let timeout = state.timeout {
                timeoutBanner(timeout)
            }

            // advanced stats from the camera tracker, right under the board (SCOPED Vision only)
            if AppFlavor.hasCamera {
                ScoreboardStatsCard()
                    .fixedSize(horizontal: false, vertical: true)
            }

            PracticeSummaryCard(store: store) { tab = .practice }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ConnectionIcons(store: store) { showingBoards = true }
            }
            ToolbarItem(placement: .principal) {
                Text("Scoreboard").font(.headline)
            }
            ToolbarItem(placement: .topBarTrailing) {
                if AppFlavor.hasCamera {
                    Button("Track Game", systemImage: "video.fill") { showingTracker = true }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Undo", systemImage: "arrow.uturn.backward") { store.undo() }
                    .disabled(!store.canUndo)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    if AppFlavor.hasCamera {
                        Button("Track Game", systemImage: "video.fill") { showingTracker = true }
                        Divider()
                    }
                    Button("Set Clock…", systemImage: "clock") { showingClockEditor = true }
                    Button("Message on Board…", systemImage: "text.bubble") { showingMessages = true }
                    Button("Sound Horn", systemImage: "megaphone") { store.send(.horn) }
                    Button("Switch Possession Arrow", systemImage: "arrow.left.arrow.right") { store.send(.togglePossession) }
                    Button("Scoreboard Connection…", systemImage: "ipad.landscape") { showingBoards = true }
                    Divider()
                    Button("New Game", systemImage: "arrow.counterclockwise", role: .destructive) { confirmingNewGame = true }
                }
            }
        }
        .confirmationDialog("Start a new game?", isPresented: $confirmingNewGame, titleVisibility: .visible) {
            Button("New Game", role: .destructive) { store.newGame() }
        } message: {
            Text("Clears scores, fouls and timeouts. Keeps team names and settings.")
        }
        .sheet(isPresented: $showingClockEditor) {
            ClockEditorView(store: store)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showingMessages) {
            NavigationStack { MessageComposer(store: store) }
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $showingTracker) {
            TrackingScreen()
        }
        .sheet(isPresented: $showingBoards) {
            BoardPickerView(link: store.board)
                .presentationDetents([.medium])
        }
    }

    /// Two rows: +2 / +3, then the side stat and a timeout, for each team.
    /// (Tapping a score on the board already gives +1.)
    private var quickButtons: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                points(2, .home)
                points(3, .home)
                points(2, .guest)
                points(3, .guest)
            }
            HStack(spacing: 6) {
                statButton(.home)
                timeoutButton(.home)
                statButton(.guest)
                timeoutButton(.guest)
            }
        }
    }

    private func statButton(_ side: TeamSide) -> some View {
        let stat = state.settings.sideStat
        return Button {
            store.send(.foul(side, 1))
        } label: {
            HStack(spacing: 4) {
                Text(stat.label).font(.subheadline.weight(.heavy))
                Text("\(state[side].fouls)").font(.subheadline.monospacedDigit()).opacity(0.7)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 40)
            .foregroundStyle(Theme.color(for: side))
        }
        .buttonStyle(.bordered)
        .tint(Theme.color(for: side))
        .contextMenu {
            Button("Subtract 1", systemImage: "minus") { store.send(.foul(side, -1)) }
        }
        .accessibilityLabel("\(state[side].name) \(stat.title), \(state[side].fouls). Add one")
    }

    private func timeoutButton(_ side: TeamSide) -> some View {
        Button {
            store.send(.timeout(side))
        } label: {
            HStack(spacing: 4) {
                Text("T.O.").font(.subheadline.weight(.heavy))
                Text("\(state[side].timeoutsLeft)").font(.subheadline.monospacedDigit()).opacity(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .foregroundStyle(Theme.color(for: side))
        }
        .buttonStyle(.bordered)
        .tint(Theme.color(for: side))
        .disabled(state[side].timeoutsLeft == 0)
        .accessibilityLabel("\(state[side].name) timeout, \(state[side].timeoutsLeft) left")
    }

    private func points(_ amount: Int, _ side: TeamSide) -> some View {
        Button {
            store.send(.points(side, amount))
        } label: {
            Text("+\(amount)")
                .font(.headline.weight(.heavy))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(side == .home ? .black : .white)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.color(for: side))
        .accessibilityLabel("\(state[side].name) plus \(amount)")
    }

    private func timeoutBanner(_ timeout: TimeoutState) -> some View {
        HStack {
            Image(systemName: "hand.raised.fill")
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let left = max(0, Int(timeout.endsAt.timeIntervalSince(context.date).rounded(.up)))
                Text("\(state[timeout.side].name) timeout · \(left)s")
                    .monospacedDigit()
            }
            Spacer()
            Button("End") { store.send(.endTimeout) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.amber)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.amber.opacity(0.18), in: .rect(cornerRadius: 14))
    }
}

// MARK: - Home cards

/// Rounded box with a tappable title row, used for the Stats and Practice sections.
struct HomeCard<Content: View, Trailing: View>: View {
    let title: String
    let systemImage: String
    var onOpen: () -> Void
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(action: onOpen) {
                    HStack {
                        Label(title, systemImage: systemImage)
                            .font(.headline)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                trailing
            }
            content
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel, in: .rect(cornerRadius: 18))
    }
}

struct PracticeSummaryCard: View {
    let store: GameStore
    var onOpen: () -> Void

    var body: some View {
        HomeCard(title: store.planName, systemImage: "stopwatch.fill", onOpen: onOpen) {
            // Small start / next control instead of a big button.
            Button(store.currentDrill == nil ? "Start Practice" : "Next Drill",
                   systemImage: store.currentDrill == nil ? "play.fill" : "forward.fill") {
                if store.currentDrill == nil { store.startPractice() } else { store.goToNextDrill() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(Theme.go)
            .disabled(store.drills.isEmpty || (store.currentDrill != nil && store.nextDrill == nil))
        } content: {
            if store.isOnBreak {
                Text("Break · next drill starts when the clock hits 0:00")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.amber)
            }
            // Upcoming drills fill whatever room the screen has, without scrolling.
            ViewThatFits(in: .vertical) {
                ForEach(Array((1...10).reversed()), id: \.self) { count in
                    VStack(spacing: 6) {
                        ForEach(upcoming.prefix(count)) { drill in
                            drillRow(drill)
                        }
                    }
                }
            }
        }
    }

    /// The current drill (if any) followed by the ones after it.
    private var upcoming: [Drill] {
        guard let current = store.currentDrill, let index = store.drills.firstIndex(of: current) else {
            return store.drills
        }
        return Array(store.drills[index...])
    }

    private func drillRow(_ drill: Drill) -> some View {
        let isCurrent = store.currentDrill?.id == drill.id && !store.isOnBreak
        return HStack(spacing: 8) {
            Text(store.startTime(of: drill).formatted(date: .omitted, time: .shortened))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isCurrent ? Theme.clock : .secondary)
                .frame(width: 64, alignment: .leading)
            Text(drill.name)
                .fontWeight(isCurrent ? .bold : .regular)
                .lineLimit(1)
            Spacer()
            Text("\(Int(drill.minutes))").foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.subheadline)
    }
}

// MARK: - Connection icons

/// Watch and scoreboard status at the top left: green when connected.
struct ConnectionIcons: View {
    let store: GameStore
    var onTapBoard: () -> Void

    private var link: PeerLink { store.board }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "applewatch")
                .foregroundStyle(store.watch.isWatchReachable ? Theme.go : .gray)
                .accessibilityLabel(store.watch.isWatchReachable ? "Watch connected" : "Watch not connected")
            Button(action: onTapBoard) {
                Image(systemName: "ipad.landscape")
                    .foregroundStyle(boardColor)
            }
            .accessibilityLabel(boardLabel)
            .accessibilityHint("Shows scoreboard connection")
        }
        .font(.body.weight(.semibold))
    }

    private var boardColor: Color {
        if link.isConnected { return Theme.go }
        if link.problem != nil { return Theme.stop }
        if link.isConnecting { return Theme.amber }
        return .gray
    }

    private var boardLabel: String {
        if link.isConnected { return "Scoreboard connected" }
        if link.problem != nil { return "Scoreboard connection problem" }
        if link.isConnecting { return "Scoreboard connecting" }
        return "Scoreboard not connected"
    }
}

// MARK: - Sheets

struct BoardPickerView: View {
    let link: PeerLink
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if let problem = link.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.amber)
                        Button("Open Settings", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }

                Section {
                    if link.nearbyBoards.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Looking for the scoreboard… Open Scoreboard on your iPad.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(link.nearbyBoards, id: \.self) { name in
                        HStack {
                            Label(name, systemImage: "ipad.landscape")
                            Spacer()
                            statusView(link.boardStatuses[name] ?? .available)
                                .font(.footnote)
                        }
                    }
                } header: {
                    Text("Scoreboards nearby")
                } footer: {
                    Text("Your iPhone connects to the scoreboard on its own. No internet needed. Keep Wi-Fi and Bluetooth on, and turn off any VPN.")
                }

                Section {
                    Button("Search Again", systemImage: "arrow.clockwise") { link.searchAgain() }
                }
            }
            .navigationTitle("Scoreboard")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func statusView(_ status: PeerLink.BoardStatus) -> some View {
        switch status {
        case .connected:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.go)
        case .connecting:
            HStack(spacing: 6) {
                ProgressView()
                Text("Connecting…")
            }
            .foregroundStyle(.secondary)
        case .available:
            Text("Waiting…")
                .foregroundStyle(.secondary)
        }
    }
}

struct ClockEditorView: View {
    let store: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 8
    @State private var seconds = 0

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                Picker("Minutes", selection: $minutes) {
                    ForEach(0...60, id: \.self) { Text("\($0) min").tag($0) }
                }
                Picker("Seconds", selection: $seconds) {
                    ForEach(0...59, id: \.self) { Text("\($0) sec").tag($0) }
                }
            }
            .pickerStyle(.wheel)
            .navigationTitle("Set Clock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        store.send(.setClock(TimeInterval(minutes * 60 + seconds)))
                        dismiss()
                    }
                }
            }
            .onAppear {
                let current = Int(store.state.clock.remaining(at: .now))
                minutes = current / 60
                seconds = current % 60
            }
        }
    }
}

/// Quick messages that appear on the bottom line of the scoreboard.
struct MessageComposer: View {
    let store: GameStore
    @State private var custom = ""
    @Environment(\.dismiss) private var dismiss

    static let quickMessages = ["WATER BREAK", "HUSTLE", "GREAT JOB", "BOX OUT", "SPRINTS", "LINE UP", "GOOD GAME"]

    var body: some View {
        List {
            Section("Quick messages") {
                FlowButtons(items: Self.quickMessages) { message in
                    store.send(.message(message))
                    dismiss()
                }
            }
            Section("Custom") {
                TextField("Type a message", text: $custom)
                    .textInputAutocapitalization(.characters)
                    .submitLabel(.send)
                    .onSubmit {
                        store.send(.message(custom))
                        dismiss()
                    }
            }
            if !store.state.message.isEmpty {
                Section {
                    Button("Clear Message", role: .destructive) { store.send(.message("")) }
                }
            }
        }
        .navigationTitle("Board Message")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FlowButtons: View {
    let items: [String]
    var action: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button(item) { action(item) }
                    .font(.footnote.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 4)
    }
}
