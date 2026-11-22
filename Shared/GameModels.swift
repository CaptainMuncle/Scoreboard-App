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
    var timeoutsLeft = 5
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

// MARK: - Settings

nonisolated struct GameSettings: Codable, Equatable, Sendable {
    var periodMinutes: Double = 8
    var periodCount = 4
    var overtimeMinutes: Double = 2
    var timeoutsPerGame = 5
    var timeoutSeconds = 60
    var bonusFouls = 7
    var resetFoulsAtHalf = true
    var autoHorn = true
    var showFouls = true
    var showTimeouts = true
    var showPossession = true
    var showTopScorer = false

    var periodSeconds: TimeInterval { periodMinutes * 60 }
}

nonisolated enum SessionMode: String, Codable, CaseIterable, Sendable {
    case game, practice
}

// MARK: - Player stats

nonisolated enum StatKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case freeThrow, twoPointer, threePointer, rebound, assist, steal, block, turnover, foul

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .freeThrow: "FT"
        case .twoPointer: "2PT"
        case .threePointer: "3PT"
        case .rebound: "REB"
        case .assist: "AST"
        case .steal: "STL"
        case .block: "BLK"
        case .turnover: "TO"
        case .foul: "FOUL"
        }
    }

    /// Points added to the team score when this stat is recorded.
    var points: Int {
        switch self {
        case .freeThrow: 1
        case .twoPointer: 2
        case .threePointer: 3
        default: 0
        }
    }
}

nonisolated struct Player: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var number: String
    var name: String
    var stats: [String: Int] = [:]

    subscript(kind: StatKind) -> Int {
        get { stats[kind.rawValue, default: 0] }
        set { stats[kind.rawValue] = max(0, newValue) }
    }

    var points: Int {
        StatKind.allCases.reduce(0) { $0 + self[$1] * $1.points }
    }
}

// MARK: - Commands

/// Every change to a game goes through one of these commands, whether it comes from
/// the phone UI, the Apple Watch, or a Siri / Action Button shortcut.
nonisolated enum ScoreCommand: Codable, Equatable, Sendable {
    case points(TeamSide, Int)
    case foul(TeamSide, Int)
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
    case stat(playerID: UUID, kind: StatKind, delta: Int)
    case message(String)
    case loadDrill(name: String, seconds: TimeInterval)
    case resetGame
    case undo

    /// Commands that can be undone. Clock start/stop is excluded so an undo never
    /// unexpectedly restarts or rewinds the game clock.
    var isUndoable: Bool {
        switch self {
        case .points, .foul, .timeout, .nextPeriod, .previousPeriod, .togglePossession, .stat, .resetGame:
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
    var guest = TeamState(name: "GUEST")
    var period = 1
    var clock = GameClock(remaining: 8 * 60)
    var possession: TeamSide?
    var timeout: TimeoutState?
    var message = ""
    var drillName = ""
    var mode = SessionMode.game
    var hornCount = 0
    var scoreFlash: ScoreFlash?
    var roster: [Player] = []
    var settings = GameSettings()

    subscript(side: TeamSide) -> TeamState {
        get { side == .home ? home : guest }
        set { if side == .home { home = newValue } else { guest = newValue } }
    }

    /// A team is "in the bonus" once the opponent reaches the foul limit.
    func inBonus(_ side: TeamSide) -> Bool {
        self[side.other].fouls >= settings.bonusFouls
    }

    var isOvertime: Bool { period > settings.periodCount }

    var topScorer: Player? {
        roster.filter { $0.points > 0 }.max { $0.points < $1.points }
    }

    mutating func apply(_ command: ScoreCommand, at now: Date = .now) {
        switch command {
        case .points(let side, let amount):
            self[side].score = max(0, self[side].score + amount)
            if amount > 0 { flash(side, amount) }

        case .foul(let side, let amount):
            self[side].fouls = max(0, self[side].fouls + amount)

        case .timeout(let side):
            clock.stop(at: now)
            if self[side].timeoutsLeft > 0 { self[side].timeoutsLeft -= 1 }
            timeout = TimeoutState(side: side, endsAt: now.addingTimeInterval(TimeInterval(settings.timeoutSeconds)))

        case .endTimeout:
            timeout = nil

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
            let isHalftime = settings.resetFoulsAtHalf && period == settings.periodCount / 2 + 1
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

        case .stat(let id, let kind, let delta):
            guard let index = roster.firstIndex(where: { $0.id == id }) else { return }
            let before = roster[index][kind]
            roster[index][kind] = before + delta
            let applied = roster[index][kind] - before
            guard applied != 0 else { return }
            if kind.points > 0 {
                apply(.points(.home, kind.points * applied), at: now)
            } else if kind == .foul {
                apply(.foul(.home, applied), at: now)
            }

        case .message(let text):
            message = text

        case .loadDrill(let name, let seconds):
            mode = .practice
            drillName = name
            clock = GameClock(remaining: seconds)

        case .resetGame:
            let keptSettings = settings
            let keptNames = (home.name, guest.name)
            let keptRoster = roster.map { Player(id: $0.id, number: $0.number, name: $0.name) }
            self = GameState()
            settings = keptSettings
            home.name = keptNames.0
            guest.name = keptNames.1
            home.timeoutsLeft = keptSettings.timeoutsPerGame
            guest.timeoutsLeft = keptSettings.timeoutsPerGame
            roster = keptRoster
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
