import Foundation

// The only file that talks to SVLens. Everything else in the shell reads these small structs,
// so a change in the SVLens API is a one-file fix.

struct LensSkill: Hashable {
    let letter: String      // S C O P E D
    let name: String
    let score: Double?
    let grade: String?
}

struct LensPlayerGrades {
    let overall: Double?
    let grade: String?
    let skills: [LensSkill]  // always six, in S C O P E D order
    func skill(_ letter: String) -> LensSkill? { skills.first { $0.letter == letter } }
}

struct LensFlagItem: Identifiable {
    let id = UUID()
    let rule: String
    let ruleName: String
    let good: Bool
    let t: Double
    let playerKey: Int?
    let team: Int?
    let note: String
}

struct LensRuleItem: Identifiable {
    let id: String
    let name: String
    let good: Bool
    let count: Int
}

struct LensRoleShare {
    var onBall = 0.0, deny = 0.0, gap = 0.0, help = 0.0, out = 0.0
}

struct LensActionItem: Identifiable {
    let id = UUID()
    let kind: String
    let t: Double
    let team: Int?
    let players: [Int]
}

/// Lens output for one game, in the shell's own terms.
struct LensSummary {
    var grades: [Int: LensPlayerGrades] = [:]
    var flags: [LensFlagItem] = []
    var rules: [LensRuleItem] = []
    var defense: [Int: LensRoleShare] = [:]
    /// category id -> count, per team ("0"/"1") and per player key
    var teamMix: [Int: [String: Int]] = [:]
    var playerMix: [Int: [String: Int]] = [:]
    var actions: [LensActionItem] = []
}

/// Built-in rules for the Rules screen (id, name, good/bad).
struct LensRuleDef: Identifiable { let id: String; let name: String; let good: Bool }

enum LensProvider {
    static let skillOrder: [(letter: String, name: String)] = [
        ("S", "Scoring"), ("C", "Catching"), ("O", "Off ball"), ("P", "Passing"), ("E", "Effect defense"), ("D", "Dribbling"),
    ]
    static let levels = ["youth", "hs", "college", "pro"]

    /// Level for grades, set on the Team tab.
    static var level: String {
        get { UserDefaults.standard.string(forKey: "lensLevel") ?? "hs" }
        set { UserDefaults.standard.set(newValue, forKey: "lensLevel") }
    }
    /// Rules the coach switched off.
    static var rulesOff: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "lensRulesOff") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "lensRulesOff") }
    }

    static var ruleDefs: [LensRuleDef] {
        SVLensRule.defaults.map { LensRuleDef(id: $0.id, name: $0.name, good: $0.polarity == "good") }
    }

    /// Runs SVLens off the main thread.
    static func analyze(_ report: GameReport) async -> LensSummary {
        let options = SVLensOptions(level: level, rules: rulesOff.sorted().map { SVLensRuleOverride(id: $0, enabled: false) })
        let r = await Task.detached(priority: .userInitiated) { SVLens.analyze(report, options: options) }.value
        return convert(r)
    }

    private static func convert(_ r: SVLensResult) -> LensSummary {
        var out = LensSummary()
        let names = Dictionary(r.rules.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for (k, g) in r.grades.players {
            guard let key = Int(k) else { continue }
            let skills = skillOrder.map { s -> LensSkill in
                let v = g.skills[s.letter]
                return LensSkill(letter: s.letter, name: s.name, score: v?.score, grade: v?.letter)
            }
            out.grades[key] = LensPlayerGrades(overall: g.overall, grade: g.letter, skills: skills)
        }
        out.flags = r.flags.map {
            LensFlagItem(rule: $0.rule, ruleName: names[$0.rule] ?? $0.rule, good: $0.polarity == "good",
                         t: $0.t, playerKey: $0.playerKey, team: $0.team, note: $0.note)
        }.sorted { $0.t < $1.t }
        out.rules = r.rules.map { LensRuleItem(id: $0.id, name: $0.name, good: $0.polarity == "good", count: $0.count) }
        for (k, d) in r.defense.players {
            guard let key = Int(k) else { continue }
            out.defense[key] = LensRoleShare(onBall: d.share.onBall, deny: d.share.deny, gap: d.share.gap, help: d.share.help, out: d.share.out)
        }
        for (k, m) in r.categories.team { if let key = Int(k) { out.teamMix[key] = m.byCategory.mapValues { $0.count } } }
        for (k, m) in r.categories.players { if let key = Int(k) { out.playerMix[key] = m.byCategory.mapValues { $0.count } } }
        out.actions = r.actions.map { LensActionItem(kind: $0.kind, t: $0.t, team: $0.team, players: $0.players) }
        return out
    }
}
