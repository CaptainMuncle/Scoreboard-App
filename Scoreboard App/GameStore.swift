import Foundation
import Observation

struct Drill: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var minutes: Double
}

/// The single source of truth on the coach's iPhone. Every change, from the phone,
/// watch, or a Siri shortcut, goes through `send(_:)`, then is saved and broadcast
/// to the scoreboard iPad.
@Observable
final class GameStore {
    static let shared = GameStore()

    private(set) var state: GameState
    var drills: [Drill] { didSet { saveDrills() } }
    var autoAdvanceDrills = true
    private(set) var currentDrillID: Drill.ID?

    @ObservationIgnored private var history: [(command: ScoreCommand, before: GameState)] = []
    private(set) var canUndo = false
    private(set) var lastAction = ""
    /// Increments on every change; drives haptic feedback in the UI.
    private(set) var actionCount = 0

    let board: PeerLink
    @ObservationIgnored private let horn = HornPlayer()
    @ObservationIgnored private var ticker: Task<Void, Never>?

    private static let stateKey = "savedGameState"
    private static let drillsKey = "savedDrills"

    init() {
        let defaults = UserDefaults.standard
        var restored = defaults.data(forKey: Self.stateKey).flatMap(GameState.decode) ?? GameState()
        // Never resume with a clock that kept "running" while the app was closed.
        restored.clock.stop(at: .now)
        state = restored
        if let data = defaults.data(forKey: Self.drillsKey),
           let saved = try? JSONDecoder().decode([Drill].self, from: data) {
            drills = saved
        } else {
            drills = Self.defaultDrills
        }

        board = PeerLink(role: .controller, displayName: "Coach iPhone")
        board.onPeerConnected = { [weak self] in self?.broadcast() }
    }

    func start() {
        board.start()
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

    /// Edits that don't belong in the undo history (names, settings, roster).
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
    }

    // MARK: Practice

    func load(_ drill: Drill, autoStart: Bool = false) {
        currentDrillID = drill.id
        send(.loadDrill(name: drill.name, seconds: drill.minutes * 60))
        if autoStart { send(.startClock) }
    }

    private func advanceDrillIfNeeded() {
        guard autoAdvanceDrills, state.mode == .practice,
              let id = currentDrillID,
              let index = drills.firstIndex(where: { $0.id == id }),
              index + 1 < drills.count else { return }
        load(drills[index + 1], autoStart: false)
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
    }

    func broadcast() {
        guard let data = state.encoded() else { return }
        board.send(data)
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
        case .stat(let id, let kind, let delta):
            "\(state.roster.first { $0.id == id }?.name ?? "Player") \(kind.shortLabel) \(delta > 0 ? "+" : "−")"
        case .resetGame: "New game"
        case .toggleClock, .startClock, .stopClock: state.clock.isRunning ? "Clock running" : "Clock stopped"
        case .horn: "Horn"
        default: ""
        }
    }

    static let defaultDrills: [Drill] = [
        Drill(name: "WARM UP", minutes: 5),
        Drill(name: "LAYUP LINES", minutes: 4),
        Drill(name: "BALL HANDLING", minutes: 5),
        Drill(name: "SHELL DEFENSE", minutes: 8),
        Drill(name: "FREE THROWS", minutes: 3),
        Drill(name: "SCRIMMAGE", minutes: 10),
    ]
}
