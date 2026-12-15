import Foundation
import Observation

struct Drill: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var minutes: Double
    /// Practice block this drill belongs to, e.g. "FAST" or "FLOW". Empty for none.
    var section = ""
    var notes = ""
    /// Reps before the camera coach suggests moving on (nil = the section's default).
    var goal: Int?
    /// Which of the four elements the drill trains (fire, water, earth, air). nil = not marked yet.
    var element: SD.Playstyle?

    init(name: String, minutes: Double, section: String = "", notes: String = "") {
        self.name = name
        self.minutes = minutes
        self.section = section
        self.notes = notes
    }

    // Older saved drills have no section or notes, so decode those as optional.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        minutes = try c.decode(Double.self, forKey: .minutes)
        section = try c.decodeIfPresent(String.self, forKey: .section) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        goal = try c.decodeIfPresent(Int.self, forKey: .goal)
        element = try c.decodeIfPresent(SD.Playstyle.self, forKey: .element)
    }
}

/// The single source of truth on the coach's iPhone. Every change, from the phone,
/// watch, or a Siri shortcut, goes through `send(_:)`, then is saved and broadcast
/// to the scoreboard iPad and the Apple Watch.
@Observable
final class GameStore {
    static let shared = GameStore()

    private(set) var state: GameState
    var drills: [Drill] { didSet { saveDrills() } }
    var planName: String { didSet { UserDefaults.standard.set(planName, forKey: Self.planNameKey) } }
    /// When practice is scheduled to start (only the time of day matters).
    var practiceStart: Date { didSet { UserDefaults.standard.set(practiceStart, forKey: Self.practiceStartKey) } }
    /// Break between drills, in minutes (0 for none). The practice clock runs continuously:
    /// drill, break, next drill, each starting on its own.
    var breakMinutes: Double { didSet { UserDefaults.standard.set(breakMinutes, forKey: Self.breakMinutesKey) } }
    private(set) var currentDrillID: Drill.ID?
    /// True during the break that follows `currentDrill`.
    private(set) var isOnBreak = false

    @ObservationIgnored private var history: [(command: ScoreCommand, before: GameState)] = []
    private(set) var canUndo = false
    private(set) var lastAction = ""
    /// Increments on every change; drives haptic feedback in the UI.
    private(set) var actionCount = 0

    let board: PeerLink
    let watch = PhoneWatchBridge()
    @ObservationIgnored private let horn = HornPlayer()
    @ObservationIgnored private var ticker: Task<Void, Never>?

    private static let stateKey = "savedGameState"
    private static let drillsKey = "practicePlanDrills"
    private static let planNameKey = "practicePlanName"
    private static let practiceStartKey = "practiceStart"
    private static let breakMinutesKey = "breakMinutes"

    init() {
        let defaults = UserDefaults.standard
        var restored = defaults.data(forKey: Self.stateKey).flatMap(GameState.decode) ?? GameState()
        // Never resume with a clock that kept "running" while the app was closed.
        restored.clock.stop(at: .now)
        // Earlier versions defaulted to 5 timeouts; the coach wants 2 per game and per drill.
        if restored.settings.timeoutsPerGame == 5 {
            restored.settings.timeoutsPerGame = 2
            restored.home.timeoutsLeft = min(restored.home.timeoutsLeft, 2)
            restored.guest.timeoutsLeft = min(restored.guest.timeoutsLeft, 2)
        }
        state = restored
        if let data = defaults.data(forKey: Self.drillsKey),
           let saved = try? JSONDecoder().decode([Drill].self, from: data) {
            drills = saved
        } else {
            drills = Self.defaultDrills
        }
        planName = defaults.string(forKey: Self.planNameKey) ?? "2nd Thursday Practice Plan"
        breakMinutes = (defaults.object(forKey: Self.breakMinutesKey) as? Double) ?? 1
        practiceStart = (defaults.object(forKey: Self.practiceStartKey) as? Date)
            ?? Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: .now) ?? .now

        board = PeerLink(role: .controller, displayName: "Coach iPhone")
        board.onPeerConnected = { [weak self] in self?.broadcast() }
        watch.onCommand = { [weak self] command in self?.send(command) }
        watch.currentState = { [weak self] in self?.state.encoded() }
    }

    func start() {
        board.start()
        watch.activate()
        startTicker()
        broadcast()
    }

    // MARK: Commands

    func send(_ command: ScoreCommand) {
        if command == .undo {
            undo()
            return
        }
        let before = state
        state.apply(command)
        guard state != before else { return }

        if command.isUndoable {
            history.append((command, before))
            if history.count > 100 { history.removeFirst() }
            canUndo = true
        }
        if command == .horn { soundHorn() }
        lastAction = describe(command)
        actionCount += 1
        commit()
    }

    func undo() {
        guard let last = history.popLast() else { return }
        var restored = last.before
        if !last.command.restoresClockOnUndo {
            // Keep the live clock as-is; undo only fixes the score/fouls/stats.
            restored.clock = state.clock
            restored.timeout = state.timeout
        }
        restored.hornCount = state.hornCount
        state = restored
        canUndo = !history.isEmpty
        lastAction = "Undid \(describe(last.command))"
        actionCount += 1
        commit()
    }

    /// Edits that don't belong in the undo history (names, settings).
    func edit(_ change: (inout GameState) -> Void) {
        var copy = state
        change(&copy)
        guard copy != state else { return }
        state = copy
        commit()
    }

    func newGame() {
        send(.resetGame)
        history.removeAll()
        canUndo = false
        currentDrillID = nil
        isOnBreak = false
    }

    // MARK: Practice

    /// When the current drill started (the camera coach counts from here).
    private(set) var drillStartedAt: Date?

    func load(_ drill: Drill, autoStart: Bool = false) {
        currentDrillID = drill.id
        drillStartedAt = Date()
        isOnBreak = false
        send(.loadDrill(name: drill.name, seconds: drill.minutes * 60))
        if autoStart { send(.startClock) }
    }

    var currentDrill: Drill? {
        guard state.mode == .practice else { return nil }
        return drills.first { $0.id == currentDrillID }
    }

    var nextDrill: Drill? {
        guard let id = currentDrillID, let index = drills.firstIndex(where: { $0.id == id }) else {
            return drills.first
        }
        return index + 1 < drills.count ? drills[index + 1] : nil
    }

    /// Drill minutes for each element, for the element bar. Breaks are left out.
    var minutesByElement: (marked: [SD.Playstyle: Double], unmarked: Double) {
        var marked: [SD.Playstyle: Double] = [:]
        var unmarked = 0.0
        for drill in drills {
            if let element = drill.element { marked[element, default: 0] += drill.minutes } else { unmarked += drill.minutes }
        }
        return (marked, unmarked)
    }

    /// Whole practice length, including the breaks between drills.
    var totalMinutes: Double {
        drills.reduce(0) { $0 + $1.minutes } + breakMinutes * Double(max(0, drills.count - 1))
    }

    /// Minutes from the start of practice until this drill begins (breaks included).
    func offsetMinutes(of drill: Drill) -> Double {
        var minutes = 0.0
        for item in drills {
            if item.id == drill.id { break }
            minutes += item.minutes + breakMinutes
        }
        return minutes
    }

    /// Scheduled clock time for a drill, counting from the practice start time.
    func startTime(of drill: Drill) -> Date {
        todaysStart.addingTimeInterval(offsetMinutes(of: drill) * 60)
    }

    /// Practice start time moved to today's date.
    var todaysStart: Date {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: practiceStart)
        return Calendar.current.date(bySettingHour: parts.hour ?? 16, minute: parts.minute ?? 0, second: 0, of: .now) ?? practiceStart
    }

    func startPractice() {
        guard let first = drills.first else { return }
        load(first, autoStart: true)
    }

    func endPractice() {
        currentDrillID = nil
        isOnBreak = false
        edit {
            $0.mode = .game
            $0.drillName = ""
            $0.clock = GameClock(remaining: $0.settings.periodSeconds)
            $0.timeout = nil
        }
    }

    func goToNextDrill() {
        guard let next = nextDrill else { return }
        load(next, autoStart: true)
    }

    /// At the horn: drill → break → next drill, each starting automatically.
    private func advanceDrillIfNeeded() {
        guard state.mode == .practice, let next = nextDrill, currentDrillID != nil else { return }
        if isOnBreak || breakMinutes <= 0 {
            load(next, autoStart: true)
        } else {
            isOnBreak = true
            send(.loadDrill(name: "BREAK · NEXT: \(next.name)", seconds: breakMinutes * 60))
            send(.startClock)
        }
    }

    // MARK: Clock ticker

    /// Watches for the clock or a timeout reaching zero and sounds the horn.
    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = Date.now
        if state.clock.isRunning, state.clock.remaining(at: now) <= 0 {
            state.apply(.stopClock, at: now)
            state.clock.remaining = 0
            if state.settings.autoHorn {
                state.apply(.horn, at: now)
                soundHorn()
            }
            lastAction = "End of \(state.mode == .practice ? "drill" : "period")"
            commit()
            advanceDrillIfNeeded()
        }
        if let timeout = state.timeout, timeout.endsAt <= now {
            state.apply(.endTimeout, at: now)
            if state.settings.autoHorn {
                state.apply(.horn, at: now)
                soundHorn()
            }
            commit()
        }
    }

    /// The scoreboard iPad sounds the horn; the phone only does when no board is connected.
    private func soundHorn() {
        if !board.isConnected { horn.play() }
    }

    // MARK: Sync & persistence

    private func commit() {
        guard let data = state.encoded() else { return }
        UserDefaults.standard.set(data, forKey: Self.stateKey)
        board.send(data)
        watch.push(data)
    }

    func broadcast() {
        guard let data = state.encoded() else { return }
        board.send(data)
        watch.push(data)
    }

    private func saveDrills() {
        if let data = try? JSONEncoder().encode(drills) {
            UserDefaults.standard.set(data, forKey: Self.drillsKey)
        }
    }

    private func describe(_ command: ScoreCommand) -> String {
        switch command {
        case .points(let side, let n): "\(state[side].name) \(n > 0 ? "+" : "")\(n)"
        case .foul(let side, let n): "\(state[side].name) foul \(n > 0 ? "+" : "")\(n)"
        case .timeout(let side): "\(state[side].name) timeout"
        case .nextPeriod, .previousPeriod: "Period \(state.period)"
        case .togglePossession: "Possession arrow"
        case .resetGame: "New game"
        case .toggleClock, .startClock, .stopClock: state.clock.isRunning ? "Clock running" : "Clock stopped"
        case .horn: "Horn"
        default: ""
        }
    }

    /// The coach's 2nd Thursday plan, used until they make their own.
    static let defaultDrills: [Drill] = [
        Drill(name: "Dynamic + Huddle", minutes: 10, section: "WARM UP"),
        Drill(name: "Pre-Game - Closeout Shooting", minutes: 5, section: "WARM UP"),
        Drill(name: "Q1 Prep: SCRAMBLE - HOT Decisions", minutes: 10, section: "FAST",
              notes: "HOT: if the offense doesn't make a 0.5 second decision to pass, shoot or drive, it's defense ball. SCRAMBLE: when a player is beat, call HELP or SWITCH to the next closest player and everyone rotates (a peel switch)."),
        Drill(name: "Q1: INFINITE - Fast & Full", minutes: 10, section: "FAST",
              notes: "7 second key clock. If any player is caught behind half after a shot or 7 seconds, +1 down and back for the team."),
        Drill(name: "Q2 Prep: FIRE - Full Court 1v1", minutes: 5, section: "FAST",
              notes: "FIRE = Pressure, Shade and Turn. Score: D +1 if O's eyes are down, D +1 for a steal or tip, O +1 for a score, O +1 for fouls. Call your own fouls with honesty and honor."),
        Drill(name: "Q2: BLAZER - Continuous Press", minutes: 10, section: "FAST"),
        Drill(name: "Q3 Prep: GHOST - Screen 2v2", minutes: 10, section: "FIRM",
              notes: "Watch video on Ghost Screen and Ball Screen Defense from Film Room and the Coach Mike YouTube channel."),
        Drill(name: "Q3: RED + DEAD - Screen Defense", minutes: 10, section: "FIRM",
              notes: "Same as Tuesday, but now have GHOST against RED."),
        Drill(name: "Intro: DRIFT & LIFT - DHO 2v1", minutes: 10, section: "FLOW",
              notes: "When the ball dribbles toward you, drift/push. When the ball goes dead, lift/pull."),
        Drill(name: "Intro: CYCLE - Dribble Motion 4v4", minutes: 10, section: "FLOW",
              notes: "RP goes over CYCLE motion: flowing or push & pull on dribbles and drives until the ball goes dead. Andrew goes over Contain / Air shell-like defense so we don't always play Pressure or Fire."),
        Drill(name: "Q4: FREE or Maybe Scrimmage 7th", minutes: 10, section: "FREE",
              notes: "If we're efficient in our practice process and level up our communication, we scrimmage 7th. Listen to teammates and coaches for defensive and offensive play-call terminology."),
    ]
}
