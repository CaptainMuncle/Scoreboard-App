import SwiftUI
import UIKit

struct ControllerRootView: View {
    @State private var store = GameStore.shared
    @State private var pocketMode = false
    @AppStorage("keepAwake") private var keepAwake = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Game", systemImage: "sportscourt.fill") {
                NavigationStack {
                    GameControlView(store: store, pocketMode: $pocketMode)
                }
            }
            Tab("Stats", systemImage: "list.number") {
                StatsView(store: store)
            }
            Tab("Practice", systemImage: "stopwatch.fill") {
                PracticeView(store: store)
            }
            Tab("Settings", systemImage: "gearshape.fill") {
                SettingsView(store: store)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: store.actionCount)
        .fullScreenCover(isPresented: $pocketMode) {
            PocketModeView(store: store)
        }
        .task { store.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // The iPad link pauses when the phone is locked; reconnect and resync on return.
                store.board.restart()
                store.broadcast()
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onChange(of: keepAwake) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
    }
}

// MARK: - Game tab

struct GameControlView: View {
    let store: GameStore
    @Binding var pocketMode: Bool

    @State private var showingClockEditor = false
    @State private var showingMessages = false
    @State private var showingBoards = false
    @AppStorage("showBoardPreview") private var showBoardPreview = false

    private var state: GameState { store.state }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ConnectionStrip(store: store) { showingBoards = true }

                if showBoardPreview {
                    ScoreboardView(state: state)
                }

                if let timeout = state.timeout {
                    timeoutBanner(timeout)
                }

                clockPanel

                HStack(alignment: .top, spacing: 12) {
                    TeamControlCard(store: store, side: .home)
                    TeamControlCard(store: store, side: .guest)
                }

                quickActions
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Scoped.background)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 8) {
                    ScopedBallMark().frame(height: 22)
                    Text("SCOPED").font(.segment(22)).foregroundStyle(Scoped.amber)
                }
                .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Pocket Mode", systemImage: "lock.iphone") { pocketMode = true }
                Menu("More", systemImage: "ellipsis") {
                    Toggle("Show Board Preview", systemImage: "rectangle.on.rectangle", isOn: $showBoardPreview)
                    Button("Connect Scoreboard", systemImage: "ipad.landscape") { showingBoards = true }
                    Button("Message on Board", systemImage: "text.bubble") { showingMessages = true }
                }
            }
        }
        .sheet(isPresented: $showingClockEditor) {
            ClockEditorView(store: store)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showingMessages) {
            NavigationStack { MessageComposer(store: store) }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingBoards) {
            BoardPickerView(link: store.board)
                .presentationDetents([.medium])
        }
    }

    // MARK: Clock

    private var clockPanel: some View {
        VStack(spacing: 12) {
            HStack {
                periodStepper
                Spacer()
                Button("Horn", systemImage: "megaphone.fill") { store.send(.horn) }
                    .buttonStyle(.bordered)
                    .tint(Scoped.led)
            }

            Button {
                store.send(.toggleClock)
            } label: {
                TimelineView(ClockSchedule(clock: state.clock)) { context in
                    SegmentText(text: Scoped.clockText(state.clock.remaining(at: context.date)), size: 76)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Starts or stops the game clock")
            .contextMenu {
                Button("Set Clock…", systemImage: "clock") { showingClockEditor = true }
                Button("Reset to Period Length", systemImage: "arrow.counterclockwise") {
                    store.send(.setClock(state.settings.periodSeconds))
                }
            }

            Button {
                store.send(.toggleClock)
            } label: {
                Label(state.clock.isRunning ? "STOP" : "START", systemImage: state.clock.isRunning ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.black))
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.glassProminent)
            .tint(state.clock.isRunning ? Scoped.stop : Scoped.go)

            HStack(spacing: 6) {
                adjust("−1:00", -60)
                adjust("−10", -10)
                adjust("−1", -1)
                adjust("+1", 1)
                adjust("+10", 10)
                adjust("+1:00", 60)
            }
            Button("Set Clock…", systemImage: "clock.badge") { showingClockEditor = true }
                .font(.footnote)
        }
        .padding()
        .background(Scoped.panel, in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.08)))
    }

    private var periodStepper: some View {
        HStack(spacing: 4) {
            Button("Previous Period", systemImage: "chevron.left") { store.send(.previousPeriod) }
                .labelStyle(.iconOnly)
                .disabled(state.period <= 1)
            VStack(spacing: 0) {
                Text(state.mode == .practice ? "DRILL" : (state.isOvertime ? "OT" : "PERIOD"))
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.secondary)
                if state.mode == .practice {
                    Text(state.drillName.isEmpty ? "—" : state.drillName)
                        .font(.segment(18))
                        .foregroundStyle(Scoped.amber)
                        .lineLimit(1)
                } else {
                    SegmentText(text: String(state.period), color: Scoped.led, size: 26)
                }
            }
            .frame(minWidth: 56)
            Button("Next Period", systemImage: "chevron.right") { store.send(.nextPeriod) }
                .labelStyle(.iconOnly)
                .disabled(state.mode == .practice)
        }
        .buttonStyle(.bordered)
    }

    private func adjust(_ title: String, _ seconds: TimeInterval) -> some View {
        Button(title) { store.send(.adjustClock(seconds)) }
            .font(.footnote.monospacedDigit().weight(.semibold))
            .frame(maxWidth: .infinity)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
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
        }
        .font(.headline)
        .padding()
        .background(Scoped.amber.opacity(0.18), in: .rect(cornerRadius: 16))
    }

    // MARK: Quick actions

    private var quickActions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    store.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(!store.canUndo)

                Button {
                    store.send(.togglePossession)
                } label: {
                    Label(possessionTitle, systemImage: "arrow.left.arrow.right")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }

                Button {
                    showingMessages = true
                } label: {
                    Label("Message", systemImage: "text.bubble")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.bordered)
            .labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.semibold))

            if !store.lastAction.isEmpty {
                Text(store.lastAction)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
        }
    }

    private var possessionTitle: String {
        switch state.possession {
        case .home: "◀ \(state.home.name)"
        case .guest: "\(state.guest.name) ▶"
        case nil: "Arrow"
        }
    }
}

// MARK: - Team card

struct TeamControlCard: View {
    let store: GameStore
    let side: TeamSide

    private var team: TeamState { store.state[side] }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Text(team.name.uppercased())
                    .font(.headline.weight(.black))
                    .fontWidth(.condensed)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if store.state.inBonus(side) {
                    Text("BONUS")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Scoped.led, in: .capsule)
                        .foregroundStyle(.black)
                }
            }

            SegmentText(text: Scoped.digits(team.score), color: Scoped.led, size: 58)

            HStack(spacing: 6) {
                pointsButton(1)
                pointsButton(2)
                pointsButton(3)
            }

            Button("−1 point") { store.send(.points(side, -1)) }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(team.score == 0)

            Divider().overlay(Color.white.opacity(0.1))

            HStack {
                Text("FOULS").font(.caption2.weight(.heavy)).foregroundStyle(.secondary)
                Spacer()
                SegmentText(text: Scoped.digits(team.fouls, width: 1), color: Scoped.foulGreen, size: 26)
            }
            HStack(spacing: 6) {
                Button("Remove Foul", systemImage: "minus") { store.send(.foul(side, -1)) }
                    .disabled(team.fouls == 0)
                Button("Add Foul", systemImage: "plus") { store.send(.foul(side, 1)) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

            Button {
                store.send(.timeout(side))
            } label: {
                VStack(spacing: 2) {
                    Text("TIMEOUT").font(.caption.weight(.heavy))
                    Text("\(team.timeoutsLeft) left").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(Scoped.amber)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Scoped.panel, in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.08)))
    }

    private func pointsButton(_ points: Int) -> some View {
        Button {
            store.send(.points(side, points))
        } label: {
            Text("+\(points)")
                .font(.title3.weight(.black))
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(Scoped.led)
        .accessibilityLabel("\(team.name) plus \(points)")
    }
}

// MARK: - Connection strip

struct ConnectionStrip: View {
    let store: GameStore
    var onTapBoard: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onTapBoard) {
                chip(
                    store.board.isConnected ? store.board.connectedNames.joined(separator: ", ") : "Connect Scoreboard",
                    systemImage: "ipad.landscape",
                    on: store.board.isConnected
                )
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    private func chip(_ title: String, systemImage: String, on: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(on ? Scoped.go : Color.gray).frame(width: 7, height: 7)
            Label(title, systemImage: systemImage)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect()
    }
}

// MARK: - Sheets

struct BoardPickerView: View {
    let link: PeerLink
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if link.nearbyBoards.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Looking for scoreboards… Open SCOPED on your iPad.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(link.nearbyBoards, id: \.self) { name in
                        Button {
                            link.connect(toBoard: name)
                        } label: {
                            HStack {
                                Label(name, systemImage: "ipad.landscape")
                                Spacer()
                                if link.connectedNames.contains(name) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Scoped.go)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Your iPhone remembers the board and reconnects automatically. Works without Wi-Fi.")
                }
                if link.rememberedBoard != nil {
                    Section {
                        Button("Forget Scoreboard", role: .destructive) { link.forgetBoard() }
                    }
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

// MARK: - Pocket mode

/// A black, touch-proof screen so the phone can stay unlocked in a pocket
/// (keeping the iPad link alive) while the coach runs the game from the watch.
struct PocketModeView: View {
    let store: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var holding = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                TimelineView(ClockSchedule(clock: store.state.clock)) { context in
                    SegmentText(text: Scoped.clockText(store.state.clock.remaining(at: context.date)), size: 54, glow: false)
                }
                HStack(spacing: 30) {
                    SegmentText(text: Scoped.digits(store.state.home.score), color: Scoped.led, size: 40, glow: false)
                    SegmentText(text: Scoped.digits(store.state.guest.score), color: Scoped.led, size: 40, glow: false)
                }
                Spacer().frame(height: 40)
                Label("Press and hold to unlock", systemImage: "lock.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(holding ? 0.9 : 0.35))
            }
            .opacity(0.55)
        }
        .contentShape(.rect)
        .onLongPressGesture(minimumDuration: 1.0) {
            dismiss()
        } onPressingChanged: { pressing in
            holding = pressing
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }
}
