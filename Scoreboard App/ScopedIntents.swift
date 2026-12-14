import AppIntents

// Shortcuts for Siri, the Action Button, Control Center and the Shortcuts app.
// They run in the background and go through the same command path as the UI.

nonisolated enum TeamChoice: String, AppEnum {
    case home, guest

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Team"
    static let caseDisplayRepresentations: [TeamChoice: DisplayRepresentation] = [
        .home: "Home",
        .guest: "Away",
    ]

    var side: TeamSide { self == .home ? .home : .guest }
}

nonisolated struct ToggleClockIntent: AppIntent {
    static let title: LocalizedStringResource = "Start or Stop Clock"
    static let description = IntentDescription("Starts the game clock if it's stopped, or stops it if it's running.")
    static let supportedModes: IntentModes = .background

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let running = await MainActor.run {
            GameStore.shared.send(.toggleClock)
            return GameStore.shared.state.clock.isRunning
        }
        return .result(dialog: running ? "Clock running." : "Clock stopped.")
    }
}

struct AddPointsIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Points"
    static let description = IntentDescription("Adds points to a team's score.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Team")
    var team: TeamChoice

    @Parameter(title: "Points", default: 2, inclusiveRange: (1, 3))
    var points: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$points) points for \(\.$team)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let side = team.side
        let amount = points
        let summary = await MainActor.run {
            GameStore.shared.send(.points(side, amount))
            let state = GameStore.shared.state
            return "\(state.home.name) \(state.home.score), \(state.guest.name) \(state.guest.score)."
        }
        return .result(dialog: "\(summary)")
    }
}

struct AddFoulIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Team Foul"
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Team")
    var team: TeamChoice

    func perform() async throws -> some IntentResult {
        let side = team.side
        await MainActor.run { GameStore.shared.send(.foul(side, 1)) }
        return .result()
    }
}

nonisolated struct UndoLastIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Last Score Change"
    static let supportedModes: IntentModes = .background

    func perform() async throws -> some IntentResult {
        await MainActor.run { GameStore.shared.undo() }
        return .result()
    }
}

nonisolated struct SoundHornIntent: AppIntent {
    static let title: LocalizedStringResource = "Sound Horn"
    static let supportedModes: IntentModes = .background

    func perform() async throws -> some IntentResult {
        await MainActor.run { GameStore.shared.send(.horn) }
        return .result()
    }
}

/// Opens SCOPED and Apple's screen sharing sheet; pick the whole screen, then play the game in any app.
struct RecordScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Screen"
    static let description = IntentDescription("Records the game playing in Hudl, YouTube or any app and sends it to SCOPED Cloud for stats.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        await MainActor.run { ScreenRecorder.shared.start() }
        return .result()
    }
}

nonisolated struct ScopedShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleClockIntent(),
            phrases: [
                "Start the clock in \(.applicationName)",
                "Stop the clock in \(.applicationName)",
                "Toggle the \(.applicationName) clock",
            ],
            shortTitle: "Start/Stop Clock",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: AddPointsIntent(),
            phrases: [
                "Add points in \(.applicationName)",
                "Add points for \(\.$team) in \(.applicationName)",
            ],
            shortTitle: "Add Points",
            systemImageName: "plus.circle.fill"
        )
        AppShortcut(
            intent: AddFoulIntent(),
            phrases: ["Add a foul in \(.applicationName)"],
            shortTitle: "Add Foul",
            systemImageName: "hand.raised.fill"
        )
        AppShortcut(
            intent: UndoLastIntent(),
            phrases: ["Undo in \(.applicationName)"],
            shortTitle: "Undo",
            systemImageName: "arrow.uturn.backward"
        )
        AppShortcut(
            intent: SoundHornIntent(),
            phrases: ["Sound the horn in \(.applicationName)"],
            shortTitle: "Horn",
            systemImageName: "megaphone.fill"
        )
        AppShortcut(
            intent: RecordScreenIntent(),
            phrases: ["Record screen with \(.applicationName)", "Track this game with \(.applicationName)"],
            shortTitle: "Record Screen",
            systemImageName: "record.circle"
        )
    }
}
