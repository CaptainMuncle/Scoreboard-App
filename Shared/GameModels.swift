import Foundation

// MARK: - Teams

nonisolated enum TeamSide: String, Codable, CaseIterable, Sendable {
    case home, guest

    var other: TeamSide { self == .home ? .guest : .home }
}

nonisolated struct TeamState: Codable, Equatable, Sendable {
    var name: String
    var score = 0
    var fouls = 0
    var timeoutsLeft = 2
    /// Points scored in each period (index 0 is the first period, overtime follows).
    /// Optional so older saved games still load; nil means nothing recorded yet.
    var periodPoints: [Int]?
    /// How many 1, 2 and 3 point baskets were added (index 0, 1, 2). Optional for old saves.
    var madeByValue: [Int]?

    /// Points in one period (1-based), 0 when none were recorded.
    func points(inPeriod period: Int) -> Int {
        guard let periodPoints, period >= 1, period <= periodPoints.count else { return 0 }
        return periodPoints[period - 1]
    }

    /// Made baskets worth 1, 2 or 3 points.
    func made(worth value: Int) -> Int {
        guard let madeByValue, (1...3).contains(value), value <= madeByValue.count else { return 0 }
        return madeByValue[value - 1]
    }

    /// Records a score change against the period it happened in. A negative amount is a
    /// correction: it comes off this period (never below 0) and, when it is exactly -1,
    /// off the free throws too, so the box score still adds up after a mis-tap.
    mutating func record(_ amount: Int, period: Int) {
        var periods = periodPoints ?? []
        while periods.count < period { periods.append(0) }
        periods[period - 1] = max(0, periods[period - 1] + amount)
        periodPoints = periods

        var made = madeByValue ?? [0, 0, 0]
        if (1...3).contains(amount) {
            made[amount - 1] += 1
        } else if amount == -1, made[0] > 0 {
            made[0] -= 1
        }
        madeByValue = made
    }
}

/// How the game has gone so far, for the broadcast-style box score.
nonisolated struct GameFlow: Codable, Equatable, Sendable {
    var leadChanges = 0
    var ties = 0
    /// Largest lead each team has held.
    var biggestLeadHome = 0
    var biggestLeadGuest = 0
    /// The current run: points in a row by one team with no answer from the other.
    var runSide: TeamSide?
    var runPoints = 0

    func biggestLead(_ side: TeamSide) -> Int { side == .home ? biggestLeadHome : biggestLeadGuest }

    /// Updates the flow after `side` scores `amount` and the score becomes `home`–`guest`.
    mutating func scored(_ side: TeamSide, _ amount: Int, before: (home: Int, guest: Int), after: (home: Int, guest: Int)) {
        guard amount > 0 else { return }
        let beforeLeader = leader(before)
        let afterLeader = leader(after)
        if let beforeLeader, let afterLeader, beforeLeader != afterLeader { leadChanges += 1 }
        if afterLeader == nil, beforeLeader != nil { ties += 1 }
        biggestLeadHome = max(biggestLeadHome, after.home - after.guest)
        biggestLeadGuest = max(biggestLeadGuest, after.guest - after.home)
        if runSide == side { runPoints += amount } else { runSide = side; runPoints = amount }
    }

    private func leader(_ score: (home: Int, guest: Int)) -> TeamSide? {
        score.home == score.guest ? nil : (score.home > score.guest ? .home : .guest)
    }
}

// MARK: - Clock

/// A countdown clock stored as "seconds left when it last started" plus a start date.
/// Every device computes the live time locally from these two values, so the scoreboard
/// keeps ticking smoothly even if a network message is late or briefly dropped.
nonisolated struct GameClock: Codable, Equatable, Sendable {
    var remaining: TimeInterval
    var startedAt: Date?

    var isRunning: Bool { startedAt != nil }

    func remaining(at date: Date) -> TimeInterval {
        guard let startedAt else { return remaining }
        return max(0, remaining - date.timeIntervalSince(startedAt))
    }

    mutating func start(at date: Date) {
        guard startedAt == nil, remaining > 0 else { return }
        startedAt = date
    }

    mutating func stop(at date: Date) {
        remaining = remaining(at: date)
        startedAt = nil
    }

    mutating func set(_ seconds: TimeInterval, at date: Date) {
        remaining = max(0, seconds)
        if startedAt != nil { startedAt = date }
    }
}

nonisolated struct TimeoutState: Codable, Equatable, Sendable {
    var side: TeamSide
    var endsAt: Date
}

/// Used by the scoreboard to flash a team's score when it changes.
nonisolated struct ScoreFlash: Codable, Equatable, Sendable {
    var id: Int
    var side: TeamSide
    var points: Int
}

// MARK: - Side stat

/// What the number beside each score counts. Fouls drive the bonus arrow; the others
/// are hustle stats a coach can track during drills and scrimmages.
nonisolated enum SideStat: String, Codable, CaseIterable, Sendable, Identifiable {
    case fouls, rebounds, steals, transitionLayups, paintTouches

    var id: String { rawValue }

    /// Short label for the board and buttons.
    var label: String {
        switch self {
        case .fouls: "FOUL"
        case .rebounds: "REB"
        case .steals: "STL"
        case .transitionLayups: "TRANS"
        case .paintTouches: "PAINT"
        }
    }

    var title: String {
        switch self {
        case .fouls: "Fouls"
        case .rebounds: "Rebounds"
        case .steals: "Steals"
        case .transitionLayups: "Transition Layups"
        case .paintTouches: "Paint Touches"
        }
    }
}

// MARK: - Settings

nonisolated struct GameSettings: Codable, Equatable, Sendable {
    var periodMinutes: Double = 8
    var periodCount = 4
    var overtimeMinutes: Double = 2
    /// Two per game, and refilled at the start of every practice drill.
    var timeoutsPerGame = 2
    var timeoutSeconds = 60
    var bonusFouls = 7
    var resetFoulsAtHalf = true
    var autoHorn = true
    var showFouls = true
    var showTimeouts = true
    var showPossession = true
    /// Optional so older saved games (without this setting) still load; nil means fouls.
    var sideStatChoice: SideStat?

    var sideStat: SideStat { sideStatChoice ?? .fouls }

    var periodSeconds: TimeInterval { periodMinutes * 60 }
}

nonisolated enum SessionMode: String, Codable, CaseIterable, Sendable {
    case game, practice
}

// MARK: - Commands

/// Every change to a game goes through one of these commands, whether it comes from
/// the phone UI, the Apple Watch, or a Siri / Action Button shortcut.
nonisolated enum ScoreCommand: Codable, Equatable, Sendable {
    case points(TeamSide, Int)
    /// Adds to the side stat (fouls, rebounds, steals… whichever is chosen).
    case foul(TeamSide, Int)
    /// Switches what the side stat counts and starts both teams back at zero.
    case setSideStat(SideStat)
    case timeout(TeamSide)
    case endTimeout
    case toggleClock
    case startClock
    case stopClock
    case adjustClock(TimeInterval)
    case setClock(TimeInterval)
    case nextPeriod
    case previousPeriod
    case togglePossession
    case horn
    case message(String)
    case loadDrill(name: String, seconds: TimeInterval)
    case resetGame
    /// Shows or hides the box score on the big display.
    case showBoxScore(Bool)
    case undo

    /// Commands that can be undone. Clock start/stop is excluded so an undo never
    /// unexpectedly restarts or rewinds the game clock.
    var isUndoable: Bool {
        switch self {
        case .points, .foul, .timeout, .nextPeriod, .previousPeriod, .togglePossession, .resetGame:
            true
        default:
            false
        }
    }

    /// Whether undoing this command should also restore the clock.
    var restoresClockOnUndo: Bool {
        switch self {
        case .nextPeriod, .previousPeriod, .resetGame: true
        default: false
        }
    }
}

// MARK: - Game state

nonisolated struct GameState: Codable, Equatable, Sendable {
    var home = TeamState(name: "HOME")
    var guest = TeamState(name: "AWAY")
    var period = 1
    var clock = GameClock(remaining: 8 * 60)
    var possession: TeamSide?
    var timeout: TimeoutState?
    var message = ""
    var drillName = ""
    var mode = SessionMode.game
    var hornCount = 0
    var scoreFlash: ScoreFlash?
    var settings = GameSettings()
    /// Lead changes, biggest leads and the current run. Optional for older saves.
    var flow: GameFlow?
    /// Whether the coach put the box score up on the big display.
    var boxScoreOnDisplay: Bool?

    subscript(side: TeamSide) -> TeamState {
        get { side == .home ? home : guest }
        set { if side == .home { home = newValue } else { guest = newValue } }
    }

    /// A team is "in the bonus" once the opponent reaches the foul limit.
    func inBonus(_ side: TeamSide) -> Bool {
        settings.sideStat == .fouls && self[side.other].fouls >= settings.bonusFouls
    }

    /// "Q1"–"Q4" for quarters, "H1"/"H2" for halves, "OT" after regulation.
    var periodLabel: String {
        if isOvertime { return "OT" }
        return "\(settings.periodCount == 2 ? "H" : "Q")\(period)"
    }

    var isOvertime: Bool { period > settings.periodCount }

    mutating func apply(_ command: ScoreCommand, at now: Date = .now) {
        switch command {
        case .points(let side, let amount):
            let before = (home: home.score, guest: guest.score)
            self[side].score = max(0, self[side].score + amount)
            let change = self[side].score - (side == .home ? before.home : before.guest)
            if mode == .game, change != 0 {
                self[side].record(change, period: period)
                var newFlow = flow ?? GameFlow()
                newFlow.scored(side, change, before: before, after: (home.score, guest.score))
                flow = newFlow
            }
            if amount > 0 { flash(side, amount) }

        case .showBoxScore(let show):
            boxScoreOnDisplay = show

        case .foul(let side, let amount):
            self[side].fouls = max(0, self[side].fouls + amount)

        case .timeout(let side):
            // The practice clock keeps running through timeouts; game clocks stop.
            if mode == .game { clock.stop(at: now) }
            if self[side].timeoutsLeft > 0 { self[side].timeoutsLeft -= 1 }
            timeout = TimeoutState(side: side, endsAt: now.addingTimeInterval(TimeInterval(settings.timeoutSeconds)))

        case .endTimeout:
            timeout = nil

        case .setSideStat(let stat):
            settings.sideStatChoice = stat
            home.fouls = 0
            guest.fouls = 0

        case .toggleClock:
            if clock.isRunning { clock.stop(at: now) } else { startClock(at: now) }

        case .startClock:
            startClock(at: now)

        case .stopClock:
            clock.stop(at: now)

        case .adjustClock(let delta):
            clock.set(clock.remaining(at: now) + delta, at: now)

        case .setClock(let seconds):
            clock.set(seconds, at: now)

        case .nextPeriod:
            period += 1
            let isHalftime = settings.resetFoulsAtHalf && settings.sideStat == .fouls && period == settings.periodCount / 2 + 1
            if isHalftime || period == settings.periodCount + 1 {
                home.fouls = 0
                guest.fouls = 0
            }
            resetClockForPeriod()

        case .previousPeriod:
            guard period > 1 else { return }
            period -= 1
            resetClockForPeriod()

        case .togglePossession:
            possession = possession == .home ? .guest : .home

        case .horn:
            hornCount += 1

        case .message(let text):
            message = text

        case .loadDrill(let name, let seconds):
            mode = .practice
            drillName = name
            clock = GameClock(remaining: seconds)
            timeout = nil
            // Every drill starts with a fresh set of timeouts.
            home.timeoutsLeft = settings.timeoutsPerGame
            guest.timeoutsLeft = settings.timeoutsPerGame

        case .resetGame:
            let keptSettings = settings
            let keptNames = (home.name, guest.name)
            self = GameState()
            settings = keptSettings
            home.name = keptNames.0
            guest.name = keptNames.1
            home.timeoutsLeft = keptSettings.timeoutsPerGame
            guest.timeoutsLeft = keptSettings.timeoutsPerGame
            clock = GameClock(remaining: keptSettings.periodSeconds)

        case .undo:
            break // Handled by the controller's history, not the state itself.
        }
    }

    private mutating func startClock(at now: Date) {
        timeout = nil
        clock.start(at: now)
    }

    private mutating func resetClockForPeriod() {
        let minutes = isOvertime ? settings.overtimeMinutes : settings.periodMinutes
        clock = GameClock(remaining: minutes * 60)
        timeout = nil
    }

    private mutating func flash(_ side: TeamSide, _ points: Int) {
        scoreFlash = ScoreFlash(id: (scoreFlash?.id ?? 0) + 1, side: side, points: points)
    }
}

// MARK: - Wire format

nonisolated enum WireKey {
    static let state = "state"
    static let command = "command"
}

extension GameState {
    nonisolated func encoded() -> Data? { try? JSONEncoder().encode(self) }
    nonisolated static func decode(_ data: Data) -> GameState? { try? JSONDecoder().decode(GameState.self, from: data) }
}

extension ScoreCommand {
    nonisolated func encoded() -> Data? { try? JSONEncoder().encode(self) }
    nonisolated static func decode(_ data: Data) -> ScoreCommand? { try? JSONDecoder().decode(ScoreCommand.self, from: data) }
}
