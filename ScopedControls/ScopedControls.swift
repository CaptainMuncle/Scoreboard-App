import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / Lock Screen / Action button: "Record screen" opens SCOPED straight into
/// Apple's screen sharing sheet. Pick the whole screen, then play the game in Hudl, YouTube or any app.
struct RecordScreenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.scoped.myapp.recordScreen") {
            ControlWidgetButton(action: RecordScreenIntent()) {
                Label("Record screen", systemImage: "record.circle")
            }
        }
        .displayName("SCOPED: Record screen")
        .description("Record a game playing in any app. SCOPED Cloud tracks the stats.")
    }
}

/// Same intent as the app's (ScopedIntents.swift). It runs in the app because it opens the app;
/// if it ever runs here, it leaves a note the app reads when it opens.
struct RecordScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Screen"
    static let description = IntentDescription("Records the game playing in Hudl, YouTube or any app and sends it to SCOPED Cloud for stats.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        UserDefaults(suiteName: "group.com.scoped.myapp")?.set(Date().timeIntervalSince1970, forKey: "record.requested")
        return .result()
    }
}
