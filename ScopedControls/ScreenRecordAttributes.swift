import ActivityKit
import Foundation

/// The screen-recording Live Activity (Lock Screen and Dynamic Island).
/// Keep this file identical to Scoreboard App/Tracking/ScreenRecordAttributes.swift (the app's copy).
struct ScreenRecordAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var clipsSent: Int
        var score: [Int]?          // home, away once SCOPED Cloud has stats
        var lastPlay: String?      // "3PT ✓ #12"
        var stopped: Bool = false
    }

    var startedAt: Date
    var homeName: String
    var awayName: String
}
