import AppIntents

// SCOPED Vision's shortcuts. The scoreboard shortcuts (clock, points, fouls, horn) live in
// Bench Tools now, in Scoreboard App/Bench/ScopedIntents.swift.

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

nonisolated struct VisionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecordScreenIntent(),
            phrases: ["Record screen with \(.applicationName)", "Track this game with \(.applicationName)"],
            shortTitle: "Record Screen",
            systemImageName: "record.circle"
        )
    }
}
