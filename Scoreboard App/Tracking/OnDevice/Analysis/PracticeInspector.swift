import Foundation

/// Practice "quality inspector" (same rules as the website's inspector.js).
/// Turns what the camera saw during the current drill into reps, makes, mistakes and a
/// suggestion: "goal reached, switch?" or "too many mistakes, pause?". The coach decides.
///
/// Each practice section has a focus:
///   FAST  — pace and transition: reps = possessions
///   FIRM  — screens and screen defense: reps = screens set
///   FLOW  — motion offense: reps = passes + handoffs
///   FREE  — reads / scrimmage: reps = possessions
///   none  — shooting: reps = shot attempts
nonisolated enum PracticeInspector {
    struct Rules: Sendable {
        var key: String, reps: String, goal: Int, label: String, focus: [String], watch: [String]
    }

    static let sections: [String: Rules] = [
        "FAST": Rules(key: "FAST", reps: "possessions", goal: 10, label: "possessions", focus: ["turnover"], watch: ["spacing", "defense"]),
        "FIRM": Rules(key: "FIRM", reps: "screens", goal: 8, label: "screens", focus: ["ball_screen", "off_ball_screen"], watch: ["defense"]),
        "FLOW": Rules(key: "FLOW", reps: "passes", goal: 15, label: "passes", focus: ["cut", "handoff", "drive"], watch: ["spacing", "cutting"]),
        "FREE": Rules(key: "FREE", reps: "possessions", goal: 8, label: "possessions", focus: ["assist", "drive"], watch: ["spacing", "cutting", "defense"]),
        "": Rules(key: "", reps: "attempts", goal: 20, label: "shots", focus: ["shot"], watch: []),
    ]

    static let groups: [String: [String]] = [
        "spacing": ["bunched", "crowding_ball", "empty_side", "poor_spacing"],
        "cutting": ["standing_still", "slow_cut", "cut_into_traffic"],
        "defense": ["not_between", "no_help", "late_closeout"],
    ]

    static let mistakeText: [String: String] = [
        "bunched": "Bunched up", "crowding_ball": "Crowding the ball", "empty_side": "Empty side", "poor_spacing": "Poor spacing",
        "standing_still": "Standing still", "slow_cut": "Slow cut", "cut_into_traffic": "Cut into traffic",
        "not_between": "Not between man and rim", "no_help": "No help position", "late_closeout": "Late closeout",
    ]

    static func group(of kind: String?) -> String {
        guard let kind else { return "other" }
        return groups.first { $0.value.contains(kind) }?.key ?? "other"
    }

    static func rules(for section: String) -> Rules {
        let s = section.uppercased()
        for k in ["FAST", "FIRM", "FLOW", "FREE"] where s.contains(k) { return sections[k]! }
        return sections[""]!
    }

    struct Suggestion: Identifiable, Sendable, Equatable {
        enum Kind: String, Sendable { case `switch`, pause, info }
        var kind: Kind
        var group: String?
        var text: String
        var note: String = ""
        var id: String { kind.rawValue + (group ?? "") }
    }

    struct Summary: Sendable {
        var section: String
        var repsLabel: String
        var reps: Int
        var goal: Int
        var makes: Int
        var attempts: Int
        var mistakes: [String: Int]          // spacing / cutting / defense / other
        var quality: Int?                    // % of reps without a watched mistake
        var seconds: Double
        var suggestions: [Suggestion]
        var recentMistakes: [String]
    }

    /// events: the report's plays. t0: game time the drill started. now: latest game time seen.
    static func inspect(_ events: [ReportEvent], since t0: Double, now: Double? = nil,
                        section: String, goal: Int? = nil, mistakeLimit: Int = 3) -> Summary {
        let now = now ?? max(t0, events.map { $0.tEnd ?? $0.t }.max() ?? t0)
        let R = rules(for: section)
        let goal = goal ?? R.goal
        let ev = events.filter { $0.t >= t0 && $0.t <= now + 1e-6 }
        func count(_ type: String) -> Int { ev.filter { $0.type == type }.count }
        let shots = ev.filter { $0.type == "shot" && $0.detail["kind"]?.string != "FT" }
        let makes = shots.filter(\.made).count
        let possessions = shots.count + count("turnover")
        let screens = count("ball_screen") + count("off_ball_screen")
        let passes = count("pass") + count("handoff")
        let reps = ["possessions": possessions, "screens": screens, "passes": passes, "attempts": shots.count][R.reps] ?? 0

        let mistakes = ev.filter { $0.type == "mistake" }
        var groupCount = ["spacing": 0, "cutting": 0, "defense": 0, "other": 0]
        for m in mistakes { groupCount[group(of: m.detail["kind"]?.string), default: 0] += 1 }
        let watched = R.watch.reduce(0) { $0 + (groupCount[$1] ?? 0) }
        let quality: Int? = reps > 0 ? max(0, Int((100 * (1 - min(1, Double(watched) / Double(max(reps, 1))))).rounded())) : nil

        var out: [Suggestion] = []
        if reps >= goal { out.append(Suggestion(kind: .switch, text: "Goal reached: \(reps) \(R.label). Move to the next drill?")) }
        let recent = mistakes.filter { now - $0.t <= 120 }
        var recentBy: [String: [ReportEvent]] = [:]
        for m in recent { recentBy[group(of: m.detail["kind"]?.string), default: []].append(m) }
        for g in recentBy.keys.sorted() {
            let list = recentBy[g]!
            if list.count >= mistakeLimit, R.watch.contains(g) || R.key == "FREE" || R.watch.isEmpty {
                let last = list.last!
                let note = last.detail["note"]?.string ?? mistakeText[last.detail["kind"]?.string ?? ""] ?? ""
                out.append(Suggestion(kind: .pause, group: g, text: "\(list.count) \(g) mistakes in the last 2 min. Pause and fix it?", note: note))
            }
        }
        if reps >= 6, Double(watched) / Double(reps) > 0.6, !out.contains(where: { $0.kind == .pause }) {
            out.append(Suggestion(kind: .pause, text: "Lots of mistakes per rep. Slow it down and walk through it?"))
        }
        let lastAny = ev.map(\.t).max() ?? t0
        if now - t0 > 90, now - lastAny > 90 {
            out.append(Suggestion(kind: .info, text: "Nothing seen for 90 s. Is the camera pointed at the court?"))
        }
        let recentText = mistakes.suffix(4).reversed().map { m in
            m.detail["note"]?.string ?? mistakeText[m.detail["kind"]?.string ?? ""] ?? (m.detail["kind"]?.string ?? "")
        }
        return Summary(section: R.key, repsLabel: R.label, reps: reps, goal: goal, makes: makes, attempts: shots.count,
                       mistakes: groupCount, quality: quality, seconds: max(0, now - t0), suggestions: out, recentMistakes: recentText)
    }
}
