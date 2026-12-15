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

// MARK: - Score tab

/// The scoreboard you control by tapping (design guide v6 layout): the header with Undo and a
/// More menu, the board with the pull-down box score, score pads, then the practice card.
/// The one main button above the tabs starts and stops the clock.
struct GameControlView: View {
    let store: GameStore
    @Binding var tab: AppTab

    @State private var showingClockEditor = false
    @State private var showingMessages = false
    @State private var showingBoards = false
    @State private var confirmingNewGame = false
    @State private var showingTracker = false

    private var state: GameState { store.state }

    /// The header's mono label doubles as the connection status for the big board and the watch.
    private var kicker: String {
        let link = store.board
        var parts = ["scoreboard"]
        if link.isConnected {
            parts.append("board connected")
        } else if link.problem != nil {
            parts.append("board problem")
        } else if link.isConnecting {
            parts.append("board connecting")
        }
        if store.watch.isWatchReachable { parts.append("watch on") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            SDHeader(state.mode == .practice ? "Practice clock" : "Scoreboard", kicker: kicker, onInk: true) {
                SDIconButton("Undo", systemImage: "arrow.uturn.backward", onInk: true) { store.undo() }
                    .disabled(!store.canUndo)
                    .opacity(store.canUndo ? 1 : 0.4)
                moreMenu
            }

            VStack(spacing: 10) {
                // Pull the ring above the board down (or tap it) for the box score.
                ScoreboardWithBoxScore(state: state, onCommand: { store.send($0) },
                                       cornerRadius: SD.corner, boardAspect: 1.5, outlined: true)
                    // The board gets its full width first; the cards below share what's left.
                    .layoutPriority(1)

                quickButtons

                if let timeout = state.timeout {
                    timeoutBanner(timeout)
                }

                #if !BENCH_TOOLS
                // advanced stats from the camera tracker, right under the board (SCOPED Vision only)
                ScoreboardStatsCard()
                    .fixedSize(horizontal: false, vertical: true)
                #endif

                PracticeSummaryCard(store: store) { tab = .practice }
            }
            .padding(.horizontal, SD.margin)
        }
        .padding(.bottom, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .sdMainButton(onInk: true) {
            SDMainButton(state.clock.isRunning ? "Stop clock" : "Start clock",
                         systemImage: state.clock.isRunning ? "pause.fill" : "play.fill", onInk: true) {
                store.send(.toggleClock)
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
        #if !BENCH_TOOLS
        .fullScreenCover(isPresented: $showingTracker) {
            TrackingScreen()
        }
        #endif
        .sheet(isPresented: $showingBoards) {
            BoardPickerView(link: store.board)
                .presentationDetents([.medium])
        }
    }

    /// Everything used less often than a score or the clock.
    private var moreMenu: some View {
        Menu {
            #if !BENCH_TOOLS
            Button("Track Game", systemImage: "video.fill") { showingTracker = true }
            Divider()
            #endif
            Button("Next Period", systemImage: "chevron.right") { store.send(.nextPeriod) }
            Button("Set Clock…", systemImage: "clock") { showingClockEditor = true }
            Button("Message on Board…", systemImage: "text.bubble") { showingMessages = true }
            Button("Sound Horn", systemImage: "megaphone") { store.send(.horn) }
            Button("Switch Possession Arrow", systemImage: "arrow.left.arrow.right") { store.send(.togglePossession) }
            Button("Scoreboard Connection…", systemImage: "ipad.landscape") { showingBoards = true }
            Divider()
            Button("New Game", systemImage: "arrow.counterclockwise", role: .destructive) { confirmingNewGame = true }
        } label: {
            SDIconLabel("ellipsis", onInk: true)
        }
        .accessibilityLabel("More")
    }

    /// Two rows: +2 / +3 score pads, then the side stat and a timeout, for each team.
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
                Text(stat.label).font(SD.stat(13))
                Text("\(state[side].fouls)").font(SD.stat(13).monospacedDigit()).opacity(0.7)
            }
        }
        .buttonStyle(ScorePadStyle(height: SD.controlHeight, tint: Theme.color(for: side), filled: false))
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
                Text("T.O.").font(SD.stat(13))
                Text("\(state[side].timeoutsLeft)").font(SD.stat(13).monospacedDigit()).opacity(0.7)
            }
        }
        .buttonStyle(ScorePadStyle(height: SD.controlHeight, tint: Theme.color(for: side), filled: false))
        .disabled(state[side].timeoutsLeft == 0)
        .accessibilityLabel("\(state[side].name) timeout, \(state[side].timeoutsLeft) left")
    }

    private func points(_ amount: Int, _ side: TeamSide) -> some View {
        Button {
            store.send(.points(side, amount))
        } label: {
            Text("+\(amount)").font(SD.score(24))
        }
        .buttonStyle(ScorePadStyle(height: SD.scorePad, tint: Theme.color(for: side), filled: true))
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
                .buttonStyle(SDButtonStyle(.second, onInk: true))
                .frame(width: 90)
        }
        .font(SD.body(15, weight: .semibold))
        .foregroundStyle(Theme.amber)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.panel, in: .rect(cornerRadius: SD.corner))
    }
}

/// Score pads on the scoreboard (they keep their bigger 56 pt height): a raised ink pad with the
/// team's color as text, or an outline for the smaller stat and timeout pads.
struct ScorePadStyle: ButtonStyle {
    var height: CGFloat = SD.scorePad
    var tint: Color
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        ScorePadBody(configuration: configuration, height: height, tint: tint, filled: filled)
    }
}

private struct ScorePadBody: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let tint: Color
    let filled: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(tint)
            .background(filled ? Theme.surface : Color.clear, in: .rect(cornerRadius: SD.corner))
            .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(filled ? Color.clear : Theme.line, lineWidth: 1.5))
            .contentShape(.rect(cornerRadius: SD.corner))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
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
                            .font(SD.body(15, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(SD.body(13).weight(.semibold))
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
        .background(Theme.panel, in: .rect(cornerRadius: 14))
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
                    .font(SD.body(13, weight: .semibold))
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
                .font(SD.mono(11))
                .foregroundStyle(isCurrent ? Theme.clock : .secondary)
                .frame(width: 64, alignment: .leading)
            Text(drill.name)
                .fontWeight(isCurrent ? .bold : .regular)
                .lineLimit(1)
            Spacer()
            Text("\(Int(drill.minutes))").foregroundStyle(.secondary).monospacedDigit()
        }
        .font(SD.body(13))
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
        .font(SD.body(15).weight(.semibold))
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
                                .font(SD.body(13))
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
                    .buttonStyle(SDButtonStyle(.second, onInk: true))
            }
        }
        .padding(.vertical, 4)
    }
}
