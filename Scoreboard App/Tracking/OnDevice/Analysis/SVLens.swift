import Foundation

// SCOPED Lens: coaching analysis on top of a finished GameReport (server, on-iPad or demo).
// Mirrors the website's js/lens.js line by line, so the app and the site show the same
// named actions, action mix, defense roles, rule flags and skill grades.
//
//   SVLens.analyze(report, options:) -> SVLensResult
//     actions     named actions from event sequences (pick_and_roll, get, give_and_go, ...)
//     categories  action mix per team and player, by color category and by kind
//     defense     on_ball / deny / gap / help / out seconds per defender + a timeline of runs
//     flags       good / bad coaching flags from the rules
//     grades      six SCOPED skill grades (S C O P E D, skill side), 0-100 + letter, with parts
//     rules       the rules in effect, with how many flags each raised
//
// Feet (ReplayFrame.f) are used for the lane test when the tracker sends them; dribble moves
// (events of type "dribble" with detail["move"]) feed the Dribbling grade when present.
// Math sticks to + - * / sqrt floor so Swift and JavaScript agree to the last digit.

// MARK: - Config, courts, categories, rules

nonisolated struct SVLensConfig: Sendable {
    var matchFt = 15.0
    var onePassFt = 20.0
    var denyLaneFt = 3.5
    var gapMaxFt = 12.0
    var helpLineFt = 3.0
    var minRunS = 0.4
    var roleItemS = 1.0
    var transitionS = 6.0
    var perimeterFt = 17.0
    var contestFt = 4.0
    var contestChanceFt = 8.0
    var reboundChanceFt = 12.0
    var postMinFt = 5.0
    var postMaxFt = 14.0
}

nonisolated struct SVLensCourt: Sendable {
    let length: Double, width: Double, rim: Double, lane: Double, ftLine: Double
    static func named(_ name: String) -> SVLensCourt {
        switch name {
        case "nba": return SVLensCourt(length: 94, width: 50, rim: 5.25, lane: 16, ftLine: 19)
        case "highschool": return SVLensCourt(length: 84, width: 50, rim: 5.25, lane: 12, ftLine: 19)
        case "fiba": return SVLensCourt(length: 91.86, width: 49.21, rim: 5.18, lane: 16.08, ftLine: 18.87)
        default: return SVLensCourt(length: 94, width: 50, rim: 5.25, lane: 12, ftLine: 19)
        }
    }
}

nonisolated struct SVLensCategory: Sendable, Codable, Identifiable {
    let id: String
    let name: String
    /// "#RRGGBB"
    let color: String
    let kinds: [String]

    /// Color groups for the action mix. One place, easy to replace with the coach's own grouping.
    static let all: [SVLensCategory] = [
        SVLensCategory(id: "scoring", name: "Scoring", color: "#FF8A00", kinds: ["shot", "free_throw", "and_one"]),
        SVLensCategory(id: "ball_movement", name: "Ball movement", color: "#2EC4FF", kinds: ["pass", "handoff", "assist", "dho", "extra_pass", "post_entry", "give_and_go"]),
        SVLensCategory(id: "attack", name: "Attack", color: "#FFD23F", kinds: ["drive", "drive_and_kick", "pick_and_roll", "pick_and_pop", "get", "paint_touch", "off_rebound"]),
        SVLensCategory(id: "off_ball", name: "Off ball", color: "#3DDC84", kinds: ["cut", "ball_screen", "off_ball_screen", "pin_down", "away_screen", "stagger", "pass_and_screen_away", "back_screen", "flare_screen", "cross_screen"]),
        SVLensCategory(id: "defense", name: "Defense", color: "#9B7BFF", kinds: ["steal", "deny", "gap", "help", "contest", "def_rebound"]),
        SVLensCategory(id: "mistakes", name: "Mistakes", color: "#FF3B30", kinds: ["turnover", "mistake", "paint_too_long", "in_front_of_ball", "cut_not_through", "fill_empty_spot", "pass_and_screen_away_missed", "drift_lift_missed", "deny_missed", "help_gap_missed"]),
    ]
}

/// A rule parameter: a number or a word ("either" / "deny").
nonisolated enum SVLensParam: Sendable, Codable, Equatable {
    case number(Double), word(String)
    var number: Double { if case .number(let d) = self { return d }; return 0 }
    var word: String { if case .word(let s) = self { return s }; return "" }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { self = .number(d) } else { self = .word((try? c.decode(String.self)) ?? "") }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .number(let d): try c.encode(d); case .word(let s): try c.encode(s) }
    }
}

/// Who a rule applies to: {kind: any | team | player | position}.
nonisolated struct SVLensWho: Sendable, Codable, Equatable {
    var kind = "any"
    var team: Int? = nil
    var playerKey: Int? = nil
    var position: String? = nil
    enum CodingKeys: String, CodingKey { case kind, team, position; case playerKey = "player_key" }
    static let any = SVLensWho()
}

nonisolated struct SVLensRule: Sendable, Codable, Identifiable {
    var id: String
    var name: String
    /// "good" or "bad"
    var polarity: String
    var enabled: Bool
    var params: [String: SVLensParam]
    var who: SVLensWho
    /// What a custom rule matches: an event type, a sub-kind (back_screen, flash_cut, no_help ...),
    /// a named action (get, stagger ...) or a defense role (deny, gap, help, out).
    var what: String
    /// any | after_drive | in_transition | in_half_court
    var when: String
    var custom = false

    func p(_ k: String) -> Double { params[k]?.number ?? 0 }

    enum CodingKeys: String, CodingKey { case id, name, polarity, enabled, params, who, what, when }

    init(id: String, name: String, polarity: String, enabled: Bool = true, params: [String: SVLensParam] = [:],
         who: SVLensWho = .any, what: String, when: String = "any", custom: Bool = false) {
        self.id = id; self.name = name; self.polarity = polarity; self.enabled = enabled; self.params = params
        self.who = who; self.what = what; self.when = when; self.custom = custom
    }

    /// Built-in coaching rules. Every one can be switched off or re-tuned with an override.
    static let defaults: [SVLensRule] = [
        SVLensRule(id: "paint_too_long", name: "Sitting in the paint", polarity: "bad", params: ["seconds": .number(3)], what: "in_paint"),
        SVLensRule(id: "in_front_of_ball", name: "In front of the ball", polarity: "bad", params: ["seconds": .number(1), "laneFt": .number(4)], what: "in_path"),
        SVLensRule(id: "cut_not_through", name: "Cut not finished", polarity: "bad", params: ["finishFt": .number(8), "baselineFt": .number(4)], what: "cut"),
        SVLensRule(id: "fill_empty_spot", name: "Empty spot not filled", polarity: "bad", params: ["seconds": .number(2.5), "fillFt": .number(6)], what: "cut"),
        SVLensRule(id: "pass_and_screen_away_missed", name: "Pass and stand", polarity: "bad", params: ["seconds": .number(2), "moveFt": .number(6)], what: "pass", when: "in_half_court"),
        SVLensRule(id: "drift_lift_missed", name: "No drift or lift on a drive", polarity: "bad", params: ["seconds": .number(1.5), "moveFt": .number(3), "sideFt": .number(20)], what: "drive"),
        SVLensRule(id: "deny_missed", name: "No deny one pass away", polarity: "bad", params: ["seconds": .number(1.5), "oneAway": .word("either")], what: "out"),
        SVLensRule(id: "help_gap_missed", name: "Out of help", polarity: "bad", params: ["seconds": .number(1.5)], what: "out"),
        SVLensRule(id: "extra_pass", name: "Extra pass", polarity: "good", what: "extra_pass"),
        SVLensRule(id: "paint_touch", name: "Paint touch", polarity: "good", params: ["seconds": .number(0.4)], what: "paint_touch"),
        SVLensRule(id: "mistake_spacing", name: "Spacing mistake", polarity: "bad", what: "mistake"),
        SVLensRule(id: "mistake_cutting", name: "Cutting mistake", polarity: "bad", what: "mistake"),
        SVLensRule(id: "mistake_defense", name: "Defensive position mistake", polarity: "bad", what: "mistake"),
    ]
}

/// Changes to a built-in rule (same id), or a new custom rule (new id + what).
nonisolated struct SVLensRuleOverride: Sendable, Codable {
    var id: String
    var enabled: Bool? = nil
    var params: [String: SVLensParam]? = nil
    var who: SVLensWho? = nil
    var when: String? = nil
    var name: String? = nil
    var polarity: String? = nil
    var what: String? = nil
}

nonisolated struct SVLensOptions: Sendable {
    /// youth | hs | college | pro
    var level = "hs"
    var rules: [SVLensRuleOverride] = []
    var config = SVLensConfig()
}

nonisolated struct SVLensLevel: Sendable {
    let lf: Double, ft: Double, astRate: Double, tovPass: Double, tovTouch: Double, reb: Double
    static func named(_ s: String) -> SVLensLevel? {
        switch s {
        case "youth": return SVLensLevel(lf: 0.8, ft: 0.55, astRate: 0.08, tovPass: 0.16, tovTouch: 0.12, reb: 0.22)
        case "hs": return SVLensLevel(lf: 0.9, ft: 0.65, astRate: 0.10, tovPass: 0.12, tovTouch: 0.08, reb: 0.25)
        case "college": return SVLensLevel(lf: 1.0, ft: 0.70, astRate: 0.12, tovPass: 0.10, tovTouch: 0.07, reb: 0.27)
        case "pro": return SVLensLevel(lf: 1.08, ft: 0.78, astRate: 0.13, tovPass: 0.09, tovTouch: 0.06, reb: 0.28)
        default: return nil
        }
    }
}

// MARK: - Results

nonisolated struct SVLensAction: Sendable, Codable {
    let kind: String
    let t: Double
    let tEnd: Double
    let players: [Int]
    let team: Int?
    let fromEventIds: [Int]
    let x: Double?
    let y: Double?
    enum CodingKeys: String, CodingKey { case kind, t, players, team, x, y; case tEnd = "t_end"; case fromEventIds = "from_event_ids" }
}

nonisolated struct SVLensCount: Sendable, Codable { var count = 0; var share = 0.0 }

nonisolated struct SVLensMix: Sendable, Codable {
    var total = 0
    var byCategory: [String: SVLensCount] = [:]
    var byKind: [String: Int] = [:]
    enum CodingKeys: String, CodingKey { case total; case byCategory = "by_category"; case byKind = "by_kind" }
    init() { for c in SVLensCategory.all { byCategory[c.id] = SVLensCount() } }
}

nonisolated struct SVLensCategories: Sendable, Codable {
    var team: [String: SVLensMix]
    var players: [String: SVLensMix]
}

nonisolated struct SVLensRoles: Sendable, Codable {
    var onBall = 0.0, deny = 0.0, gap = 0.0, help = 0.0, out = 0.0
    enum CodingKeys: String, CodingKey { case deny, gap, help, out; case onBall = "on_ball" }
    subscript(_ role: String) -> Double {
        get { switch role { case "on_ball": onBall; case "deny": deny; case "gap": gap; case "help": help; default: out } }
        set { switch role { case "on_ball": onBall = newValue; case "deny": deny = newValue; case "gap": gap = newValue; case "help": help = newValue; default: out = newValue } }
    }
}

nonisolated struct SVLensDefender: Sendable, Codable {
    let seconds: SVLensRoles
    let total: Double
    let share: SVLensRoles
}

nonisolated struct SVLensRun: Sendable, Codable {
    let playerKey: Int
    let manKey: Int
    /// on_ball | deny | gap | help | out
    let role: String
    /// 0 on the ball, 1 one pass away, 2 two or more
    let away: Int
    let t: Double
    let tEnd: Double
    enum CodingKeys: String, CodingKey { case role, away, t; case playerKey = "player_key"; case manKey = "man_key"; case tEnd = "t_end" }
}

nonisolated struct SVLensDefense: Sendable, Codable {
    var players: [String: SVLensDefender]
    var runs: [SVLensRun]
}

nonisolated struct SVLensFlag: Sendable, Codable {
    let rule: String
    /// "good" or "bad"
    let polarity: String
    let t: Double
    let tEnd: Double
    let playerKey: Int?
    let team: Int?
    let note: String
    let x: Double?
    let y: Double?
    enum CodingKeys: String, CodingKey { case rule, polarity, t, team, note, x, y; case tEnd = "t_end"; case playerKey = "player_key" }
}

nonisolated struct SVLensPart: Sendable, Codable { let value: Double; let score: Double; let weight: Double }

nonisolated struct SVLensSkill: Sendable, Codable {
    let id: String
    let name: String
    let score: Double?
    let letter: String?
    let n: Double
    let parts: [String: SVLensPart]
}

nonisolated struct SVLensGrade: Sendable, Codable {
    let key: Int
    let team: Int
    let label: String
    let overall: Double?
    let letter: String?
    /// "S" "C" "O" "P" "E" "D"
    let skills: [String: SVLensSkill]
}

nonisolated struct SVLensGrades: Sendable, Codable { var players: [String: SVLensGrade] }

nonisolated struct SVLensRuleInfo: Sendable, Codable {
    let id: String
    let name: String
    let polarity: String
    let enabled: Bool
    let count: Int
    let params: [String: SVLensParam]
    let who: SVLensWho
    let what: String
    let when: String
}

nonisolated struct SVLensResult: Sendable, Codable {
    let version: Int
    let level: String
    let actions: [SVLensAction]
    let categories: SVLensCategories
    let defense: SVLensDefense
    let flags: [SVLensFlag]
    let grades: SVLensGrades
    let rules: [SVLensRuleInfo]
}

// MARK: - Analysis

nonisolated enum SVLens {
    static let version = 1
    static let skills: [(letter: String, id: String, name: String)] = [
        ("S", "scoring", "Scoring"), ("C", "catching", "Catching"), ("O", "off_ball", "Off ball"),
        ("P", "passing", "Passing"), ("E", "defense", "Effect defense"), ("D", "dribbling", "Dribbling"),
    ]

    /// Color groups for the action mix (same list as the website's CATEGORIES).
    static var categories: [SVLensCategory] { SVLensCategory.all }
    /// Built-in coaching rules (same list as the website's DEFAULT_RULES).
    static var defaultRules: [SVLensRule] { SVLensRule.defaults }

    /// App entry point: decode a report (server, on-iPad or demo JSON) and analyze it.
    /// Returns nil only when the data isn't a report.
    static func analyze(reportData: Data, level: String = "hs", ruleOverrides: [String: SVLensRuleOverride] = [:]) -> SVLensResult? {
        analyze(reportData: reportData, level: level, rules: ruleOverrides.keys.sorted().map { k in var r = ruleOverrides[k]!; r.id = k; return r })
    }

    /// Same, with the overrides in order (custom rules are listed in this order, as on the website).
    static func analyze(reportData: Data, level: String = "hs", rules: [SVLensRuleOverride]) -> SVLensResult? {
        guard let report = try? JSONDecoder().decode(GameReport.self, from: reportData) else { return nil }
        var o = SVLensOptions()
        o.level = level
        o.rules = rules
        return analyze(report, options: o)
    }

    /// One plain sentence describing a rule, for the rules screen (same text as the website).
    static func describeRule(_ rule: SVLensRule) -> String {
        var p = SVLensRule.defaults.first { $0.id == rule.id }?.params ?? [:]
        for (k, v) in rule.params { p[k] = v }
        func n(_ k: String) -> String { fmt1(p[k]?.number ?? 0) }
        let base: String
        switch rule.id {
        case "paint_too_long": base = "An attacker stays in the lane longer than \(n("seconds")) s"
        case "in_front_of_ball": base = "A teammate stands in the driver's or cutter's path to the rim for \(n("seconds")) s or more"
        case "cut_not_through": base = "A basket or backdoor cut stops more than \(n("finishFt")) ft from the rim without the ball"
        case "fill_empty_spot": base = "Nobody fills a cutter's perimeter spot within \(n("seconds")) s"
        case "pass_and_screen_away_missed": base = "A passer moves less than \(n("moveFt")) ft and doesn't screen, cut or get it back within \(n("seconds")) s"
        case "drift_lift_missed": base = "A perimeter player on the drive side moves less than \(n("moveFt")) ft within \(n("seconds")) s of a drive"
        case "deny_missed": base = "A defender one pass away is out of the passing lane\(p["oneAway"]?.word == "deny" ? "" : " and the gap") for \(n("seconds")) s"
        case "help_gap_missed": base = "A defender two passes away is out of help for \(n("seconds")) s"
        case "extra_pass": base = "A quick catch-and-pass to a more open teammate"
        case "paint_touch": base = "The ball gets into the lane"
        case "mistake_spacing": base = "Spacing flags from the tracker: bunched, crowding the ball, empty side"
        case "mistake_cutting": base = "Cutting flags from the tracker: standing still, slow cut, cut into traffic"
        case "mistake_defense": base = "Defense flags from the tracker: not between, no help, late closeout"
        default: base = "Flag every \((rule.what.isEmpty ? "play" : rule.what).replacingOccurrences(of: "_", with: " "))"
        }
        let when = ["after_drive": " after a drive", "in_transition": " in transition", "in_half_court": " in the half court"][rule.when] ?? ""
        var who = ""
        switch rule.who.kind {
        case "team": who = " (team \(rule.who.team.map(String.init) ?? "?"))"
        case "player": who = " (player \(rule.who.playerKey.map(String.init) ?? "?"))"
        case "position": who = " (\(rule.who.position ?? ""))"
        default: break
        }
        return base + when + who + "."
    }

    static func gradeLetter(_ score: Double?) -> String? {
        guard let score else { return nil }
        let table: [(Double, String)] = [(85, "A+"), (78, "A"), (72, "A-"), (67, "B+"), (62, "B"), (57, "B-"),
                                         (53, "C+"), (47, "C"), (43, "C-"), (38, "D+"), (33, "D"), (28, "D-")]
        for (v, l) in table where score >= v { return l }
        return "F"
    }

    static func r1(_ x: Double) -> Double { (x * 10 + 0.5).rounded(.down) / 10 }
    static func r2(_ x: Double) -> Double { (x * 100 + 0.5).rounded(.down) / 100 }
    static func r3(_ x: Double) -> Double { (x * 1000 + 0.5).rounded(.down) / 1000 }
    static func fmt1(_ x: Double) -> String {
        let v = Int((x * 10 + 0.5).rounded(.down)), a = v < 0 ? -v : v
        return "\(v < 0 ? "-" : "")\(a / 10).\(a % 10)"
    }
    typealias P2 = (Double, Double)
    static func dist(_ a: P2, _ b: P2) -> Double { let dx = a.0 - b.0, dy = a.1 - b.1; return (dx * dx + dy * dy).squareRoot() }
    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v < lo ? lo : (v > hi ? hi : v) }
    static func seg(_ p: P2, _ a: P2, _ b: P2) -> (u: Double, d: Double) {
        let vx = b.0 - a.0, vy = b.1 - a.1, l2 = vx * vx + vy * vy
        let u = l2 > 0 ? ((p.0 - a.0) * vx + (p.1 - a.1) * vy) / l2 : 0
        let uc = clamp(u, 0, 1)
        return (u, dist(p, (a.0 + uc * vx, a.1 + uc * vy)))
    }
    static func sc(_ value: Double, _ base: Double, _ spread: Double, _ higher: Bool) -> Double {
        clamp(50 + 50 * (higher ? value - base : base - value) / spread, 0, 100)
    }

    private struct Frame {
        let t: Double
        var pos: [Int: P2] = [:]
        var order: [Int] = []
        let ball: P2?
        let h: Int?
        let o: Int
        let feet: [String: [Double]]?
    }

    private struct Item {
        let kind: String
        var alt: String? = nil
        let t: Double
        let tEnd: Double
        let keys: [Int]
        let team: Int?
        let xy: P2?
    }

    private struct ActionBuild {
        let kind: String; let t: Double; let tEnd: Double; let players: [Int?]; let team: Int?; let ids: [Int]; let x: Double?; let y: Double?
    }

    static func analyze(_ report: GameReport, options: SVLensOptions = SVLensOptions()) -> SVLensResult {
        let cfg = options.config
        let level = SVLensLevel.named(options.level) != nil ? options.level : "hs"
        let LV = SVLensLevel.named(level)!
        let C = SVLensCourt.named(report.meta.court)
        let L = C.length, W = C.width, mid = W / 2
        let rims: [P2] = [(C.rim, mid), (L - C.rim, mid)]
        func rimNear(_ x: Double) -> Int { x < L / 2 ? 0 : 1 }
        func baseX(_ ri: Int) -> Double { ri == 0 ? 0 : L }

        var pmap: [Int: ReportPlayer] = [:]
        for p in report.players where pmap[p.key] == nil { pmap[p.key] = p }
        func teamOf(_ k: Int?) -> Int {
            guard let k, let p = pmap[k], p.team == 0 || p.team == 1 else { return 2 }
            return p.team
        }
        func label(_ k: Int?) -> String {
            guard let k else { return "" }
            guard let p = pmap[k] else { return "P\(k)" }
            if !p.number.isEmpty && !p.name.isEmpty { return "#\(p.number) \(p.name)" }
            if !p.name.isEmpty { return p.name }
            if !p.number.isEmpty { return "#\(p.number)" }
            return p.label.isEmpty ? "P\(p.key)" : p.label
        }
        let events = report.events

        // ---- frames
        let rawFrames = report.replay?.frames ?? []
        let hz = (report.replay?.hz ?? 0) > 0 ? report.replay!.hz : 5
        let dt = 1 / hz
        var FR: [Frame] = []
        FR.reserveCapacity(rawFrames.count)
        for f in rawFrames {
            var fr = Frame(t: f.t, ball: (f.b?.count ?? 0) >= 2 ? (f.b![0], f.b![1]) : nil, h: f.h, o: f.o ?? -1, feet: f.f)
            for q in f.p where q.count >= 3 {
                let k = Int(q[0])
                fr.pos[k] = (q[1], q[2]); fr.order.append(k)
            }
            FR.append(fr)
        }
        let N = FR.count
        let T = FR.map(\.t)
        func nearest(_ t: Double) -> Int {
            if N == 0 { return -1 }
            if t <= T[0] { return 0 }
            if t >= T[N - 1] { return N - 1 }
            var lo = 0, hi = N - 1
            while lo < hi { let m = (lo + hi) / 2; if T[m] < t { lo = m + 1 } else { hi = m } }
            return (t - T[lo - 1]) <= (T[lo] - t) ? lo - 1 : lo
        }
        func pos(_ i: Int, _ k: Int?) -> P2? { guard i >= 0, let k else { return nil }; return FR[i].pos[k] }
        func posAt(_ t: Double, _ k: Int?) -> P2? { pos(nearest(t), k) }
        func ballPoint(_ i: Int) -> P2? { pos(i, FR[i].h) ?? FR[i].ball }
        var RI: [Int] = []
        RI.reserveCapacity(N)
        for i in 0..<N {
            let f = FR[i]
            if f.o != 0 && f.o != 1 { RI.append(-1); continue }
            if let b = f.ball { RI.append(rimNear(b.0)); continue }
            var s = 0.0, n = 0
            for k in f.order where teamOf(k) == f.o { s += f.pos[k]!.0; n += 1 }
            RI.append(n > 0 ? rimNear(s / Double(n)) : -1)
        }
        var segStart: [Double] = []
        do { var prev = -2, st = 0.0; for i in 0..<N { if FR[i].o != prev { prev = FR[i].o; st = T[i] }; segStart.append(st) } }
        func inLanePt(_ p: P2, _ ri: Int) -> Bool {
            let fromBase = ri == 0 ? p.0 : L - p.0
            return fromBase >= 0 && fromBase <= C.ftLine && p.1 >= mid - C.lane / 2 && p.1 <= mid + C.lane / 2
        }
        func inLane(_ i: Int, _ k: Int, _ ri: Int) -> Bool {
            if let ft = FR[i].feet?[String(k)], ft.count >= 4 { return inLanePt((ft[0], ft[1]), ri) || inLanePt((ft[2], ft[3]), ri) }
            guard let p = pos(i, k) else { return false }
            return inLanePt(p, ri)
        }
        func openness(_ i: Int, _ k: Int?) -> Double {
            let tm = teamOf(k)
            guard let p = pos(i, k), tm != 2 else { return 99 }
            var best = 99.0
            for q in FR[i].order where teamOf(q) == 1 - tm { let d = dist(p, FR[i].pos[q]!); if d < best { best = d } }
            return best
        }
        func evPoint(_ e: ReportEvent) -> P2? {
            if let x = e.x, let y = e.y { return (x, y) }
            return posAt(e.t, e.playerKey)
        }
        func toPoint(_ e: ReportEvent) -> P2? {
            if let x = e.detail["to_x"]?.number, let y = e.detail["to_y"]?.number { return (x, y) }
            return nil
        }
        func catchPoint(_ e: ReportEvent) -> P2? { toPoint(e) ?? posAt(e.tEnd ?? e.t, e.otherKey) }
        func roundV(_ e: ReportEvent) -> Int { Int(((e.detail["value"]?.number ?? 2) + 0.5).rounded(.down)) }
        func isFG(_ e: ReportEvent) -> Bool { e.type == "shot" && e.detail["kind"]?.string != "FT" && roundV(e) != 1 }
        func isFT(_ e: ReportEvent) -> Bool { e.type == "shot" && !isFG(e) }
        func made(_ e: ReportEvent) -> Bool { e.detail["made"]?.bool ?? false }

        // ---- A. named actions
        var built: [ActionBuild] = []
        func act(_ kind: String, _ t: Double, _ tEnd: Double, _ pl: [Int?], _ team: Int?, _ ids: [Int], _ xy: P2?) {
            built.append(ActionBuild(kind: kind, t: r2(t), tEnd: r2(tEnd), players: pl, team: team, ids: ids,
                                     x: xy.map { r1($0.0) }, y: xy.map { r1($0.1) }))
        }
        func idx(_ type: String) -> [(ReportEvent, Int)] { events.enumerated().filter { $0.element.type == type }.map { ($0.element, $0.offset) } }
        let passes = idx("pass"), handoffs = idx("handoff"), bscreens = idx("ball_screen"), oscreens = idx("off_ball_screen")
        let cuts = idx("cut"), drives = idx("drive")
        let screensAll = events.enumerated().filter { $0.element.type == "ball_screen" || $0.element.type == "off_ball_screen" }.map { ($0.element, $0.offset) }
        let receptions = events.enumerated().filter { ($0.element.type == "pass" || $0.element.type == "handoff") && $0.element.otherKey != nil }.map { ($0.element, $0.offset) }

        for (e, i) in bscreens {
            let sa = e.detail["screener_action"]?.string
            act(sa == "pop" ? "pick_and_pop" : "pick_and_roll", e.t, e.t + 2, [e.otherKey, e.playerKey], e.team, [i], evPoint(e))
        }
        for (e, i) in handoffs { act("dho", e.t, e.tEnd ?? e.t, [e.playerKey, e.otherKey], e.team, [i], evPoint(e)) }
        for (h, hi) in handoffs {
            for (s, si) in bscreens {
                let d = s.t - h.t
                if d > 0 && d <= 2 && s.playerKey == h.playerKey && s.otherKey == h.otherKey {
                    act("get", h.t, s.t + 2, [h.otherKey, h.playerKey], h.team, [hi, si], evPoint(h)); break
                }
            }
            for (p, pi) in passes {
                let d = h.t - p.t
                if d > 0 && d <= 3 && h.playerKey == p.otherKey && h.otherKey == p.playerKey {
                    act("get", p.t, h.tEnd ?? h.t, [p.playerKey, p.otherKey], h.team, [pi, hi], evPoint(h)); break
                }
            }
        }
        for (p, pi) in passes {
            let t0 = p.tEnd ?? p.t, to = catchPoint(p), from = evPoint(p)
            for (s, si) in oscreens {
                let d = s.t - t0
                if s.playerKey == p.playerKey && d >= 0 && d <= 3, let to, let from, let sx = s.x, let sy = s.y, dist((sx, sy), to) >= dist(from, to) {
                    act("pass_and_screen_away", p.t, s.t, [p.playerKey, s.otherKey], p.team, [pi, si], (sx, sy)); break
                }
            }
        }
        for (s, si) in oscreens {
            let i = nearest(s.t), bp = i >= 0 ? ballPoint(i) : nil, sp = evPoint(s)
            if let bp, let sp {
                let opp = (sp.1 - mid) * (bp.1 - mid) < 0 && abs(bp.1 - mid) >= 3
                if opp || dist(sp, bp) >= 25 { act("away_screen", s.t, s.t + 1.5, [s.playerKey, s.otherKey], s.team, [si], sp) }
            }
            let k = s.detail["kind"]?.string
            if k == "down_screen" { act("pin_down", s.t, s.t + 1.5, [s.playerKey, s.otherKey], s.team, [si], sp) }
            else if let k, k == "back_screen" || k == "flare_screen" || k == "cross_screen" { act(k, s.t, s.t + 1.5, [s.playerKey, s.otherKey], s.team, [si], sp) }
        }
        for a in 0..<screensAll.count {
            let (s1, i1) = screensAll[a]
            var b = a + 1
            while b < screensAll.count {
                let (s2, i2) = screensAll[b], d = s2.t - s1.t
                if d > 2.5 { break }
                if d >= 0, let u = s1.otherKey, s2.otherKey == u, s2.playerKey != s1.playerKey {
                    act("stagger", s1.t, s2.t, [u, s1.playerKey, s2.playerKey], s1.team, [i1, i2], evPoint(s1)); break
                }
                b += 1
            }
        }
        for (p, pi) in passes {
            let pe = p.tEnd ?? p.t
            var done = false
            for (c, ci) in cuts {
                if done { break }
                let d = c.t - pe
                if c.playerKey != p.playerKey || d < -0.5 || d > 3 { continue }
                for (r, ri) in receptions where r.playerKey == p.otherKey && r.otherKey == p.playerKey && r.t >= c.t && r.t <= (c.tEnd ?? c.t) + 1.5 {
                    act("give_and_go", p.t, r.tEnd ?? r.t, [p.playerKey, p.otherKey], p.team, [pi, ci, ri], evPoint(c)); done = true; break
                }
            }
        }
        for (d, di) in drives {
            let rim = rims[rimNear(d.x ?? L / 2)]
            for (p, pi) in passes {
                if p.playerKey == d.playerKey && p.t >= d.t && p.t <= (d.tEnd ?? d.t) + 2, let to = catchPoint(p), dist(to, rim) >= cfg.perimeterFt {
                    act("drive_and_kick", d.t, p.tEnd ?? p.t, [d.playerKey, p.otherKey], d.team, [di, pi], evPoint(d)); break
                }
            }
        }
        for (p, pi) in passes {
            var caught: ReportEvent? = nil
            for (r, _) in receptions {
                let c = r.tEnd ?? r.t
                if r.otherKey == p.playerKey && c <= p.t && p.t - c <= 1 { caught = r }
            }
            guard let caught, p.otherKey != nil else { continue }
            let oMe = openness(nearest(caught.tEnd ?? caught.t), p.playerKey), oHim = openness(nearest(p.tEnd ?? p.t), p.otherKey)
            if oMe < 99 && oHim < 99 && oHim > oMe + 1 { act("extra_pass", p.t, p.tEnd ?? p.t, [p.playerKey, p.otherKey], p.team, [pi], evPoint(p)) }
        }
        for (p, pi) in passes {
            guard let to = catchPoint(p) else { continue }
            let ri = rimNear(to.0), rd = dist(to, rims[ri]), off = abs(to.1 - mid), fromBase = abs(to.0 - baseX(ri))
            if rd >= cfg.postMinFt && rd <= cfg.postMaxFt && off >= C.lane / 2 - 2 && off <= C.lane / 2 + 6 && fromBase <= C.ftLine {
                act("post_entry", p.t, p.tEnd ?? p.t, [p.playerKey, p.otherKey], p.team, [pi], to)
            }
        }
        built = built.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.t != y.t { return x.t < y.t }
            if x.kind != y.kind { return x.kind < y.kind }
            let px = x.players.first.flatMap { $0 } ?? -1, py = y.players.first.flatMap { $0 } ?? -1
            if px != py { return px < py }
            return a.offset < b.offset
        }.map(\.element)

        // ---- C. defense roles
        var roleSec: [Int: SVLensRoles] = [:]
        var roleAt: [[Int: (role: String, man: Int, away: Int)]] = Array(repeating: [:], count: N)
        for i in 0..<N {
            let f = FR[i]
            if (f.o != 0 && f.o != 1) || f.h == nil || teamOf(f.h) != f.o { continue }
            guard let bp = ballPoint(i), RI[i] >= 0 else { continue }
            let rim = rims[RI[i]]
            let off = f.order.filter { teamOf($0) == f.o }, dfn = f.order.filter { teamOf($0) == 1 - f.o }
            var pairs: [(Double, Int, Int)] = []
            for o in off { for d in dfn { let dd = dist(f.pos[o]!, f.pos[d]!); if dd < cfg.matchFt { pairs.append((dd, o, d)) } } }
            pairs.sort { a, b in a.0 != b.0 ? a.0 < b.0 : (a.1 != b.1 ? a.1 < b.1 : a.2 < b.2) }
            var usedO = Set<Int>(), usedD = Set<Int>()
            for (_, o, d) in pairs {
                if usedO.contains(o) || usedD.contains(d) { continue }
                usedO.insert(o); usedD.insert(d)
                let mp = f.pos[o]!, dp = f.pos[d]!
                var role: String, away: Int
                if o == f.h { role = "on_ball"; away = 0 }
                else if dist(mp, bp) <= cfg.onePassFt {
                    away = 1
                    let s = seg(dp, bp, mp)
                    if s.d <= cfg.denyLaneFt && s.u >= 0.5 && s.u <= 1.1 { role = "deny" }
                    else if dist(dp, mp) <= cfg.gapMaxFt && dist(dp, bp) < dist(mp, bp) - 2 { role = "gap" }
                    else { role = "out" }
                } else {
                    away = 2
                    role = abs(dp.1 - mid) <= C.lane / 2 + cfg.helpLineFt && dist(dp, rim) < dist(mp, rim) ? "help" : "out"
                }
                roleAt[i][d] = (role, o, away)
                var s = roleSec[d] ?? SVLensRoles()
                s[role] += dt
                roleSec[d] = s
            }
        }
        var runs: [SVLensRun] = []
        let defKeys = roleSec.keys.sorted()
        for d in defKeys {
            var cur: (role: String, away: Int, man: Int, t: Double, tEnd: Double, last: Int)? = nil
            func close() {
                if let c = cur, c.tEnd - c.t >= cfg.minRunS - 1e-9 {
                    runs.append(SVLensRun(playerKey: d, manKey: c.man, role: c.role, away: c.away, t: r2(c.t), tEnd: r2(c.tEnd)))
                }
                cur = nil
            }
            for i in 0..<N {
                guard let x = roleAt[i][d] else { close(); continue }
                if var c = cur, c.role == x.role, c.away == x.away, c.last == i - 1 { c.last = i; c.tEnd = T[i] + dt; cur = c }
                else { close(); cur = (x.role, x.away, x.man, T[i], T[i] + dt, i) }
            }
            close()
        }
        runs = runs.enumerated().sorted { a, b in
            a.element.t != b.element.t ? a.element.t < b.element.t
                : (a.element.playerKey != b.element.playerKey ? a.element.playerKey < b.element.playerKey : a.offset < b.offset)
        }.map(\.element)
        var defPlayers: [String: SVLensDefender] = [:]
        for d in defKeys {
            let s = roleSec[d]!, tot = s.onBall + s.deny + s.gap + s.help + s.out
            defPlayers[String(d)] = SVLensDefender(
                seconds: SVLensRoles(onBall: r2(s.onBall), deny: r2(s.deny), gap: r2(s.gap), help: r2(s.help), out: r2(s.out)), total: r2(tot),
                share: SVLensRoles(onBall: r3(s.onBall / tot), deny: r3(s.deny / tot), gap: r3(s.gap / tot), help: r3(s.help / tot), out: r3(s.out / tot)))
        }

        // ---- D. rules -> flags
        var rules = SVLensRule.defaults
        for o in options.rules {
            if let i = rules.firstIndex(where: { $0.id == o.id }) {
                if let en = o.enabled { rules[i].enabled = en }
                for (k, v) in o.params ?? [:] { rules[i].params[k] = v }
                if let w = o.who { rules[i].who = w }
                if let w = o.when { rules[i].when = w }
            } else if let what = o.what, !o.id.isEmpty {
                rules.append(SVLensRule(id: o.id, name: o.name ?? o.id, polarity: o.polarity == "good" ? "good" : "bad", enabled: o.enabled != false,
                                        params: o.params ?? [:], who: o.who ?? .any, what: what, when: o.when ?? "any", custom: true))
            }
        }
        func R(_ id: String) -> SVLensRule? { rules.first { $0.id == id } }
        var flags: [SVLensFlag] = []
        func flag(_ rule: SVLensRule, _ t: Double, _ tEnd: Double, _ k: Int?, _ team: Int?, _ note: String, _ xy: P2?) {
            flags.append(SVLensFlag(rule: rule.id, polarity: rule.polarity, t: r2(t), tEnd: r2(tEnd), playerKey: k, team: team, note: note,
                                    x: xy.map { r1($0.0) }, y: xy.map { r1($0.1) }))
        }
        let lastT = N > 0 ? T[N - 1] : 0
        func frameRuns(_ pred: (Int, Int) -> Bool, _ emit: (Int, Int, Int) -> Void) {
            var openK: [Int] = [], openR: [Int: (first: Int, last: Int)] = [:]
            for i in 0..<N {
                var seen = Set<Int>()
                for k in FR[i].order {
                    if !pred(i, k) { continue }
                    seen.insert(k)
                    if let r = openR[k], r.last == i - 1 { openR[k] = (r.first, i) }
                    else {
                        if let r = openR[k] { emit(k, r.first, r.last) } else { openK.append(k) }
                        openR[k] = (i, i)
                    }
                }
                for k in openK { if let r = openR[k], !seen.contains(k), r.last < i { emit(k, r.first, r.last); openR[k] = nil } }
                openK.removeAll { openR[$0] == nil }
            }
            for k in openK { if let r = openR[k] { emit(k, r.first, r.last) } }
        }
        func runDur(_ a: Int, _ b: Int) -> Double { T[b] - T[a] + dt }

        if let r = R("paint_too_long") {
            frameRuns({ i, k in (FR[i].o == 0 || FR[i].o == 1) && RI[i] >= 0 && teamOf(k) == FR[i].o && inLane(i, k, RI[i]) }) { k, a, b in
                let d = runDur(a, b)
                if d >= r.p("seconds") - 1e-9 { flag(r, T[a], T[b] + dt, k, teamOf(k), "\(label(k)) stayed in the lane \(fmt1(d)) s", pos(a, k)) }
            }
        }
        if let r = R("in_front_of_ball") {
            var q: [Int: [Int: Int]] = [:]   // frame -> player -> actor
            for e in events where e.type == "drive" || e.type == "cut" {
                guard let actor = e.playerKey else { continue }
                let i0 = nearest(e.t), i1 = nearest(e.tEnd ?? e.t)
                if i0 < 0 { continue }
                var i = i0
                while i <= i1 {
                    if let ap = pos(i, actor) {
                        let rim = rims[RI[i] >= 0 ? RI[i] : rimNear(ap.0)]
                        for k in FR[i].order where k != actor && teamOf(k) == (e.team ?? -99) {
                            let s = seg(FR[i].pos[k]!, ap, rim)
                            if s.u > 0.15 && s.u < 0.95 && s.d <= r.p("laneFt") && q[i]?[k] == nil { q[i, default: [:]][k] = actor }
                        }
                    }
                    i += 1
                }
            }
            frameRuns({ i, k in q[i]?[k] != nil }) { k, a, b in
                let d = runDur(a, b)
                if d >= r.p("seconds") - 1e-9 { flag(r, T[a], T[b] + dt, k, teamOf(k), "\(label(k)) stood in \(label(q[a]?[k]))'s path to the rim for \(fmt1(d)) s", pos(a, k)) }
            }
        }
        if let r = R("cut_not_through"), let rf = R("fill_empty_spot") {
            for (c, _) in cuts {
                let kind = c.detail["kind"]?.string, start = evPoint(c)
                let end = toPoint(c) ?? posAt(c.tEnd ?? c.t, c.playerKey)
                let ri = rimNear(start?.0 ?? end?.0 ?? L / 2), rim = rims[ri]
                if kind == "basket_cut" || kind == "backdoor_cut", !(c.detail["received_pass"]?.bool ?? false), let end {
                    let rd = dist(end, rim)
                    if !(rd <= r.p("finishFt") || abs(end.0 - baseX(ri)) <= r.p("baselineFt")) {
                        flag(r, c.t, c.tEnd ?? c.t, c.playerKey, c.team, "\(label(c.playerKey))'s cut stopped \(fmt1(rd)) ft from the rim", end)
                    }
                }
                if let start, dist(start, rim) >= cfg.perimeterFt {
                    let te = c.tEnd ?? c.t, w1 = te + rf.p("seconds")
                    if w1 <= lastT {
                        var filled = false, aborted = false
                        var i = nearest(te)
                        while i < N && T[i] <= w1 + 1e-9 {
                            if FR[i].o != (c.team ?? -99) { aborted = true; break }
                            for k in FR[i].order where k != c.playerKey && teamOf(k) == (c.team ?? -99) && dist(FR[i].pos[k]!, start) <= rf.p("fillFt") { filled = true }
                            if filled { break }
                            i += 1
                        }
                        if !filled && !aborted { flag(rf, te, w1, nil, c.team, "Nobody filled \(label(c.playerKey))'s spot after the cut", start) }
                    }
                }
            }
        }
        if let r = R("pass_and_screen_away_missed") {
            for (p, pi) in passes {
                guard let P = p.playerKey else { continue }
                let t0 = p.tEnd ?? p.t, w1 = t0 + r.p("seconds")
                if w1 > lastT { continue }
                var skip = false
                for (j, e) in events.enumerated() {
                    if skip { break }
                    if j == pi || e.type == "mistake" || e.type == "assist" { continue }
                    if e.t > p.t && e.t <= w1 && (e.playerKey == P || e.otherKey == P) { skip = true }
                    if (e.type == "shot" || e.type == "turnover") && e.t >= p.t && e.t <= w1 { skip = true }
                }
                var i = nearest(t0)
                while !skip && i < N && T[i] <= w1 + 1e-9 { if FR[i].o != (p.team ?? -99) { skip = true }; i += 1 }
                if skip { continue }
                if let a = posAt(t0, P), let b = posAt(w1, P), dist(a, b) < r.p("moveFt") {
                    flag(r, t0, w1, P, p.team, "\(label(P)) passed and stood instead of screening away", a)
                }
            }
        }
        if let r = R("drift_lift_missed") {
            for (d, _) in drives {
                let rim = rims[rimNear(d.x ?? L / 2)], i0 = nearest(d.t), w1 = d.t + r.p("seconds")
                guard let end = posAt(d.tEnd ?? d.t, d.playerKey), i0 >= 0, w1 <= lastT else { continue }
                for k in FR[i0].order {
                    if k == d.playerKey || teamOf(k) != (d.team ?? -99) { continue }
                    let p0 = FR[i0].pos[k]!
                    if dist(p0, rim) < cfg.perimeterFt { continue }
                    if !((p0.1 - mid) * (end.1 - mid) > 0 || dist(p0, end) <= r.p("sideFt")) { continue }
                    if let p1 = posAt(w1, k), dist(p0, p1) < r.p("moveFt") {
                        flag(r, d.t, w1, k, d.team, "\(label(k)) didn't drift or lift on \(label(d.playerKey))'s drive", p0)
                    }
                }
            }
        }
        if let rd = R("deny_missed"), let rh = R("help_gap_missed") {
            let denyOnly = rd.params["oneAway"]?.word == "deny"
            for run in runs {
                let d = run.tEnd - run.t
                let missOne = run.away == 1 && (run.role == "out" || (denyOnly && run.role == "gap"))
                if missOne && d >= rd.p("seconds") - 1e-9 {
                    flag(rd, run.t, run.tEnd, run.playerKey, teamOf(run.playerKey), "\(label(run.playerKey)) wasn't denying \(label(run.manKey)) for \(fmt1(d)) s", posAt(run.t, run.playerKey))
                }
                if run.away == 2 && run.role == "out" && d >= rh.p("seconds") - 1e-9 {
                    flag(rh, run.t, run.tEnd, run.playerKey, teamOf(run.playerKey), "\(label(run.playerKey)) was out of help for \(fmt1(d)) s", posAt(run.t, run.playerKey))
                }
            }
        }
        if let r = R("extra_pass") {
            for a in built where a.kind == "extra_pass" {
                let p0 = a.players.first.flatMap { $0 }, p1 = a.players.count > 1 ? a.players[1] : nil
                flag(r, a.t, a.tEnd, p0, a.team, "\(label(p0)) made the extra pass to \(label(p1))", a.x != nil ? (a.x!, a.y!) : nil)
            }
        }
        if let r = R("paint_touch") {
            frameRuns({ i, k in k == FR[i].h && (FR[i].o == 0 || FR[i].o == 1) && teamOf(k) == FR[i].o && RI[i] >= 0 && inLane(i, k, RI[i]) }) { k, a, b in
                if runDur(a, b) >= r.p("seconds") - 1e-9 { flag(r, T[a], T[b] + dt, k, teamOf(k), "\(label(k)) got the ball into the paint", pos(a, k)) }
            }
        }
        for e in events where e.type == "mistake" {
            let cat = e.detail["category"]?.string
            let id = cat == "spacing" ? "mistake_spacing" : cat == "cutting" ? "mistake_cutting" : cat == "defense" ? "mistake_defense" : ""
            if let r = R(id) {
                let note = e.detail["note"]?.string ?? (e.detail["kind"]?.string ?? "mistake").replacingOccurrences(of: "_", with: " ")
                flag(r, e.t, e.tEnd ?? e.t, e.playerKey, e.team, note, evPoint(e))
            }
        }

        // ---- items
        var items: [Item] = []
        let fgs = events.filter(isFG)
        for e in events {
            let k = e.playerKey.map { [$0] } ?? [], xy = evPoint(e)
            var it: Item? = nil
            switch e.type {
            case "shot": it = Item(kind: isFG(e) ? "shot" : "free_throw", t: e.t, tEnd: e.tEnd ?? e.t, keys: k, team: e.team, xy: xy)
            case "rebound": it = Item(kind: (e.detail["offensive"]?.bool ?? false) ? "off_rebound" : "def_rebound", t: e.t, tEnd: e.t, keys: k, team: e.team, xy: xy)
            case "pass", "handoff", "assist", "drive", "steal", "turnover", "mistake", "ball_screen", "off_ball_screen", "cut":
                it = Item(kind: e.type, t: e.t, tEnd: e.tEnd ?? e.t, keys: k, team: e.team, xy: xy)
            default: break
            }
            if var it2 = it {
                if e.type == "cut" || e.type == "off_ball_screen" || e.type == "mistake", let dk = e.detail["kind"]?.string, !dk.isEmpty, dk != e.type { it2.alt = dk }
                items.append(it2)
            }
        }
        for s in fgs {
            if made(s), let ft = events.first(where: { isFT($0) && $0.playerKey == s.playerKey && $0.t > s.t && $0.t - s.t <= 5 }) {
                items.append(Item(kind: "and_one", t: s.t, tEnd: ft.t, keys: s.playerKey.map { [$0] } ?? [], team: s.team, xy: evPoint(s)))
            }
            let i = nearest(s.t)
            guard let sp = pos(i, s.playerKey) else { continue }
            var best: Int? = nil, bd = 1e9
            for q in FR[i].order where teamOf(q) == 1 - (s.team ?? -99) { let d = dist(sp, FR[i].pos[q]!); if d < bd { bd = d; best = q } }
            if let best, bd <= cfg.contestFt { items.append(Item(kind: "contest", t: s.t, tEnd: s.t, keys: [best], team: 1 - (s.team ?? -99), xy: sp)) }
        }
        for a in built { items.append(Item(kind: a.kind, t: a.t, tEnd: a.tEnd, keys: a.players.compactMap { $0 }, team: a.team, xy: a.x != nil ? (a.x!, a.y!) : nil)) }
        for run in runs where (run.role == "deny" || run.role == "gap" || run.role == "help") && run.tEnd - run.t >= cfg.roleItemS - 1e-9 {
            items.append(Item(kind: run.role, t: run.t, tEnd: run.tEnd, keys: [run.playerKey], team: teamOf(run.playerKey), xy: nil))
        }
        for run in runs where run.role == "out" {
            items.append(Item(kind: "out", t: run.t, tEnd: run.tEnd, keys: [run.playerKey], team: teamOf(run.playerKey), xy: nil))
        }

        // custom rules
        func transitionAt(_ t: Double) -> Bool { let i = nearest(t); return i >= 0 && t - segStart[i] < cfg.transitionS }
        func afterDrive(_ t: Double, _ team: Int?) -> Bool { drives.contains { d, _ in d.team == team && t >= d.t && t <= (d.tEnd ?? d.t) + 3 } }
        for r in rules where r.custom {
            for it in items where it.kind == r.what || it.alt == r.what {
                for k in it.keys { flag(r, it.t, it.tEnd, k, it.team, "\(r.name): \(label(k))", it.xy ?? posAt(it.t, k)) }
            }
        }
        func whoOK(_ r: SVLensRule, _ f: SVLensFlag) -> Bool {
            switch r.who.kind {
            case "team": return f.team == r.who.team
            case "player": return f.playerKey == r.who.playerKey
            case "position": return false   // reports carry no player position yet
            default: return true
            }
        }
        func whenOK(_ r: SVLensRule, _ f: SVLensFlag) -> Bool {
            switch r.when {
            case "in_transition": return transitionAt(f.t)
            case "in_half_court": return !transitionAt(f.t)
            case "after_drive": return afterDrive(f.t, f.team)
            default: return true
            }
        }
        var kept = flags.filter { f in guard let r = R(f.rule) else { return false }; return r.enabled && whoOK(r, f) && whenOK(r, f) }
        kept = kept.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.t != y.t { return x.t < y.t }
            if x.rule != y.rule { return x.rule < y.rule }
            if (x.playerKey ?? -1) != (y.playerKey ?? -1) { return (x.playerKey ?? -1) < (y.playerKey ?? -1) }
            return a.offset < b.offset
        }.map(\.element)

        // ---- B. categories
        var catOf: [String: String] = [:]
        for c in SVLensCategory.all { for k in c.kinds { catOf[k] = c.id } }
        var teamMix: [String: SVLensMix] = ["0": SVLensMix(), "1": SVLensMix()]
        var playerMix: [String: SVLensMix] = [:]
        func add(_ m: inout SVLensMix, _ kind: String, _ cat: String) {
            m.total += 1; m.byCategory[cat, default: SVLensCount()].count += 1; m.byKind[kind, default: 0] += 1
        }
        var mixItems: [(kind: String, keys: [Int], team: Int?)] = items.filter { $0.kind != "out" && $0.kind != "mistake" }.map { ($0.kind, $0.keys, $0.team) }
        for f in kept where f.polarity == "bad" || f.rule == "paint_touch" {
            mixItems.append((f.rule.hasPrefix("mistake_") ? "mistake" : f.rule, f.playerKey.map { [$0] } ?? [], f.team))
        }
        for it in mixItems {
            guard let cat = catOf[it.kind] else { continue }
            if let tm = it.team, tm == 0 || tm == 1 { add(&teamMix[String(tm)]!, it.kind, cat) }
            for k in it.keys where teamOf(k) != 2 {
                var m = playerMix[String(k)] ?? SVLensMix()
                add(&m, it.kind, cat)
                playerMix[String(k)] = m
            }
        }
        func shares(_ m: inout SVLensMix) {
            for c in SVLensCategory.all { m.byCategory[c.id]!.share = m.total > 0 ? r3(Double(m.byCategory[c.id]!.count) / Double(m.total)) : 0 }
        }
        for k in teamMix.keys { shares(&teamMix[k]!) }
        for k in playerMix.keys { shares(&playerMix[k]!) }

        // ---- E. grades
        var offSec: [Int: Double] = [:], defSec: [Int: Double] = [:]
        for i in 0..<N {
            let o = FR[i].o
            if o != 0 && o != 1 { continue }
            for k in FR[i].order {
                let tm = teamOf(k)
                if tm == 2 { continue }
                if tm == o { offSec[k, default: 0] += dt } else { defSec[k, default: 0] += dt }
            }
        }
        let OFLAGS: Set<String> = ["paint_too_long", "in_front_of_ball", "cut_not_through", "pass_and_screen_away_missed", "drift_lift_missed", "mistake_spacing", "mistake_cutting"]
        let DFLAGS: Set<String> = ["deny_missed", "help_gap_missed", "mistake_defense"]
        let misses = fgs.filter { !made($0) }
        var gradePlayers: [String: SVLensGrade] = [:]
        var seenKeys = Set<Int>()
        let gradeKeys = report.players.filter { p in
            (p.team == 0 || p.team == 1) && ((offSec[p.key] ?? 0) + (defSec[p.key] ?? 0)) > 0 && seenKeys.insert(p.key).inserted
        }.map(\.key).sorted()
        typealias PartIn = (String, Double, Double, Double)
        func skill(_ letter: String, _ parts: [PartIn], _ n: Double, _ k: Double) -> SVLensSkill {
            let meta = skills.first { $0.letter == letter }!
            var sw = 0.0, sv = 0.0, out: [String: SVLensPart] = [:]
            for (name, value, s, w) in parts {
                out[name] = SVLensPart(value: r3(value), score: r1(s), weight: r2(w))
                if w > 0 { sw += w; sv += w * s }
            }
            if sw <= 0 { return SVLensSkill(id: meta.id, name: meta.name, score: nil, letter: nil, n: r2(n), parts: out) }
            let raw = sv / sw, score = r1(50 + (raw - 50) * n / (n + k))
            return SVLensSkill(id: meta.id, name: meta.name, score: score, letter: gradeLetter(score), n: r2(n), parts: out)
        }
        func rimOfShot(_ s: ReportEvent) -> Int {
            if let b = s.detail["basket"]?.number, b == 0 || b == 1 { return Int(b) }
            return rimNear(s.x ?? L / 2)
        }
        for k in gradeKeys {
            let tm = teamOf(k), st = pmap[k]!.stats
            let offMin = (offSec[k] ?? 0) / 60, defMin = (defSec[k] ?? 0) / 60
            func by(_ type: String) -> [ReportEvent] { events.filter { $0.type == type && $0.playerKey == k } }
            // S
            let myFG = fgs.filter { $0.playerKey == k }, myFT = events.filter { isFT($0) && $0.playerKey == k }
            var exp = 0.0, act2 = 0.0
            for s in myFG {
                let ri = rimOfShot(s), p = evPoint(s), d = p.map { dist($0, rims[ri]) } ?? 10, v = roundV(s)
                exp += (v == 3 ? 1.05 : (d <= 6 ? 1.2 : 0.8)) * LV.lf
                act2 += made(s) ? (s.detail["points"]?.number ?? Double(v)) : 0
            }
            let fga = Double(myFG.count), fta = Double(myFT.count), ftm = Double(myFT.filter(made).count)
            let S_ = skill("S", [
                ("shot_making", fga > 0 ? (act2 - exp) / fga : 0, fga > 0 ? sc((act2 - exp) / fga, 0, 0.5, true) : 50, fga),
                ("shot_selection", fga > 0 ? exp / fga : 0, fga > 0 ? sc(exp / fga, 0.95 * LV.lf, 0.25, true) : 50, fga * 0.5),
                ("free_throws", fta > 0 ? ftm / fta : 0, fta > 0 ? sc(ftm / fta, LV.ft, 0.25, true) : 50, fta * 0.44),
            ], fga + 0.44 * fta, 6)
            // C
            var chances = 0.0
            for s in misses {
                let i = nearest(s.tEnd ?? s.t)
                guard let p = pos(i, k) else { continue }
                if dist(p, rims[rimOfShot(s)]) <= cfg.reboundChanceFt { chances += 1 }
            }
            let rebs = Double(by("rebound").count), recs = receptions.filter { $0.0.otherKey == k }.map(\.0)
            var fumbles = 0.0
            for r in recs {
                let c = r.tEnd ?? r.t
                if events.contains(where: { $0.type == "turnover" && $0.playerKey == k && $0.t >= c && $0.t <= c + 1 }) { fumbles += 1 }
            }
            let nr = Double(recs.count)
            let C_ = skill("C", [
                ("rebound_rate", chances > 0 ? rebs / chances : 0, chances > 0 ? sc(rebs / chances, LV.reb, 0.25, true) : 50, chances),
                ("catch_security", nr > 0 ? 1 - fumbles / nr : 0, nr > 0 ? sc(1 - fumbles / nr, 0.97, 0.05, true) : 50, nr * 0.3),
            ], chances + 0.3 * nr, 5)
            // O
            let myCuts = by("cut")
            var finished = 0.0
            for c in myCuts {
                if c.detail["received_pass"]?.bool ?? false { finished += 1; continue }
                let end = toPoint(c) ?? posAt(c.tEnd ?? c.t, k)
                let st0 = evPoint(c), ri = rimNear(st0?.0 ?? end?.0 ?? L / 2)
                if let end, dist(end, rims[ri]) <= 8 || abs(end.0 - baseX(ri)) <= 4 { finished += 1 }
            }
            let scr = Double(events.filter { ($0.type == "ball_screen" || $0.type == "off_ball_screen") && ($0.playerKey == k || $0.otherKey == k) }.count)
            let oflags = Double(kept.filter { $0.playerKey == k && OFLAGS.contains($0.rule) }.count)
            var os = 0.0, on = 0.0
            for r in recs { let o = openness(nearest(r.tEnd ?? r.t), k); if o < 99 { os += o; on += 1 } }
            let nc = Double(myCuts.count)
            let O_ = skill("O", [
                ("cuts_finished", nc > 0 ? finished / nc : 0, nc > 0 ? sc(finished / nc, 0.6, 0.4, true) : 50, nc),
                ("screens_per_min", offMin > 0 ? scr / offMin : 0, offMin > 0 ? sc(scr / offMin, 0.5, 0.5, true) : 50, offMin > 0 ? scr + offMin : 0),
                ("flags_per_min", offMin > 0 ? oflags / offMin : 0, offMin > 0 ? sc(oflags / offMin, 1.0, 1.0, false) : 50, offMin * 2),
                ("open_on_catch_ft", on > 0 ? os / on : 0, on > 0 ? sc(os / on, 6, 4, true) : 50, on * 0.5),
            ], nc + scr + 0.5 * on + offMin, 8)
            // P
            let myPasses = events.filter { ($0.type == "pass" || $0.type == "handoff") && $0.playerKey == k }
            let ast = Double(by("assist").count), tov = Double(by("turnover").count)
            var lead = 0.0
            for p in myPasses {
                let c = p.tEnd ?? p.t
                if fgs.contains(where: { $0.playerKey == p.otherKey && $0.t >= c && $0.t - c <= 2 }) { lead += 1 }
            }
            let xp = Double(built.filter { $0.kind == "extra_pass" && $0.players.first.flatMap { $0 } == k }.count), np = Double(myPasses.count)
            let P_ = skill("P", [
                ("assist_rate", np > 0 ? ast / np : 0, np > 0 ? sc(ast / np, LV.astRate, 0.15, true) : 50, np),
                ("shot_creating", np > 0 ? lead / np : 0, np > 0 ? sc(lead / np, 0.2, 0.25, true) : 50, np * 0.5),
                ("turnover_rate", np + tov > 0 ? tov / (np + tov) : 0, np + tov > 0 ? sc(tov / (np + tov), LV.tovPass, 0.15, false) : 50, np + tov),
                ("extra_passes", np > 0 ? xp / np : 0, np > 0 ? sc(xp / np, 0.1, 0.15, true) : 50, np * 0.3),
            ], np + tov, 8)
            // E
            let stl = Double(by("steal").count)
            var cch = 0.0, con = 0.0
            for s in fgs where (s.team ?? -99) == 1 - tm {
                let i = nearest(s.t)
                guard let sp = pos(i, s.playerKey), pos(i, k) != nil else { continue }
                var best: Int? = nil, bd = 1e9
                for q in FR[i].order where teamOf(q) == tm { let d = dist(sp, FR[i].pos[q]!); if d < bd { bd = d; best = q } }
                if best == k && bd <= cfg.contestChanceFt { cch += 1; if bd <= cfg.contestFt { con += 1 } }
            }
            let ds = defPlayers[String(k)], dtot = ds?.total ?? 0
            let dflags = Double(kept.filter { $0.playerKey == k && DFLAGS.contains($0.rule) }.count)
            let inPos = dtot > 0 ? 1 - ds!.seconds.out / dtot : 0
            let E_ = skill("E", [
                ("steals_per_min", defMin > 0 ? stl / defMin : 0, defMin > 0 ? sc(stl / defMin, 0.05, 0.1, true) : 50, defMin * 2),
                ("contest_rate", cch > 0 ? con / cch : 0, cch > 0 ? sc(con / cch, 0.5, 0.4, true) : 50, cch),
                ("in_position", inPos, dtot > 0 ? sc(inPos, 0.6, 0.3, true) : 50, (dtot / 60) * 3),
                ("flags_per_min", defMin > 0 ? dflags / defMin : 0, defMin > 0 ? sc(dflags / defMin, 0.8, 0.8, false) : 50, defMin * 2),
            ], defMin * 3 + cch, 6)
            // D
            let myDr = by("drive"), touches = st["touches"]
            let good = Double(myDr.filter { ($0.detail["end_rim_ft"]?.number ?? 99) <= 12 || $0.detail["beat_defender"]?.bool == true }.count)
            let moves = Double(by("dribble").filter { e in if let m = e.detail["move"] { if case .null = m { return false }; return true }; return false }.count)
            let nd = Double(myDr.count)
            var dparts: [PartIn] = [
                ("drives_paint", nd > 0 ? good / nd : 0, nd > 0 ? sc(good / nd, 0.5, 0.4, true) : 50, nd),
                ("turnovers_per_touch", touches != 0 ? tov / touches : 0, touches != 0 ? sc(tov / touches, LV.tovTouch, 0.1, false) : 50, touches * 0.5),
            ]
            if moves > 0 { dparts.append(("moves_per_touch", touches != 0 ? moves / touches : 0, touches != 0 ? sc(moves / touches, 0.3, 0.3, true) : 50, touches * 0.3)) }
            let D_ = skill("D", dparts, nd + 0.5 * touches, 6)
            let all = [S_, C_, O_, P_, E_, D_]
            let scored = all.compactMap(\.score)
            let overall = scored.isEmpty ? nil : r1(scored.reduce(0, +) / Double(scored.count))
            gradePlayers[String(k)] = SVLensGrade(key: k, team: tm, label: label(k), overall: overall, letter: gradeLetter(overall),
                                                  skills: ["S": S_, "C": C_, "O": O_, "P": P_, "E": E_, "D": D_])
        }

        let actions = built.map { SVLensAction(kind: $0.kind, t: $0.t, tEnd: $0.tEnd, players: $0.players.compactMap { $0 }, team: $0.team,
                                               fromEventIds: $0.ids, x: $0.x, y: $0.y) }
        let ruleInfo = rules.map { r in
            SVLensRuleInfo(id: r.id, name: r.name, polarity: r.polarity, enabled: r.enabled, count: kept.filter { $0.rule == r.id }.count,
                           params: r.params, who: r.who, what: r.what, when: r.when)
        }
        return SVLensResult(version: version, level: level, actions: actions,
                            categories: SVLensCategories(team: teamMix, players: playerMix),
                            defense: SVLensDefense(players: defPlayers, runs: runs), flags: kept,
                            grades: SVLensGrades(players: gradePlayers), rules: ruleInfo)
    }
}
