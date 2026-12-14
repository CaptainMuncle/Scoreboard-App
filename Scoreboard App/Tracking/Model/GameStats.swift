import Foundation
import CoreGraphics

// MARK: - Court

/// Court dimensions in feet. Matches `COURTS` in the server's court.py.
nonisolated struct CourtGeometry: Sendable, Equatable {
    var length: Double = 94
    var width: Double = 50
    var rimFromBaseline: Double = 5.25
    var laneWidth: Double = 12
    var ftLineFromBaseline: Double = 19
    var threeRadius: Double = 22.146
    var threeCorner: Double = 21.65
    var cornerThreeLength: Double = 9.86

    static let ncaa = CourtGeometry()
    static let nba = CourtGeometry(laneWidth: 16, threeRadius: 23.75, threeCorner: 22, cornerThreeLength: 14)
    static let highSchool = CourtGeometry(length: 84, threeRadius: 19.75, threeCorner: 19.75, cornerThreeLength: 5.25)
    static let fiba = CourtGeometry(length: 91.86, width: 49.21, rimFromBaseline: 5.18, laneWidth: 16.08,
                                    ftLineFromBaseline: 18.87, threeRadius: 22.15, threeCorner: 21.65,
                                    cornerThreeLength: 9.84)

    static func named(_ name: String) -> CourtGeometry {
        switch name {
        case "nba": .nba
        case "highschool": .highSchool
        case "fiba": .fiba
        default: .ncaa
        }
    }

    /// Folds a full-court point onto one half court, as seen from half court looking at the
    /// basket: `across` 0…width (left to right), `depth` feet out from the baseline.
    /// `basket` 0 is at x = 0, basket 1 at x = length (rotated 180° so both ends line up).
    func halfCourt(x: Double, y: Double, basket: Int? = nil) -> (across: Double, depth: Double) {
        let b = basket ?? (x < length / 2 ? 0 : 1)
        return b == 0 ? (y, x) : (width - y, length - x)
    }
}

// MARK: - Shot zones

nonisolated enum ShotZone: String, CaseIterable, Sendable, Identifiable {
    case rim, paint, midRange, corner3, aboveBreak3, freeThrow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rim: "At the rim"
        case .paint: "Paint"
        case .midRange: "Mid-range"
        case .corner3: "Corner 3"
        case .aboveBreak3: "Above-the-break 3"
        case .freeThrow: "Free throws"
        }
    }

    static func of(_ shot: ReportEvent, court: CourtGeometry) -> ShotZone {
        if shot.isFreeThrow { return .freeThrow }
        guard let x = shot.x, let y = shot.y else { return shot.value == 3 ? .aboveBreak3 : .midRange }
        let p = court.halfCourt(x: x, y: y, basket: shot.basket)
        if shot.value == 3 {
            return p.depth <= court.cornerThreeLength ? .corner3 : .aboveBreak3
        }
        let rimDistance = hypot(p.across - court.width / 2, p.depth - court.rimFromBaseline)
        if rimDistance <= 4 { return .rim }
        let inLane = abs(p.across - court.width / 2) <= court.laneWidth / 2 && p.depth <= court.ftLineFromBaseline
        return inLane ? .paint : .midRange
    }
}

// MARK: - Shooting splits

nonisolated struct ShootingSplit: Sendable, Equatable {
    var made = 0
    var attempts = 0
    var points = 0

    var pct: Double? { attempts > 0 ? Double(made) / Double(attempts) : nil }
    var pointsPerShot: Double? { attempts > 0 ? Double(points) / Double(attempts) : nil }

    mutating func add(_ shot: ReportEvent) {
        attempts += 1
        if shot.made {
            made += 1
            points += shot.value
        }
    }
}

// MARK: - Advanced numbers

/// Box-score formulas. All take a `StatLine` so they work for a player or a team.
nonisolated enum Advanced {
    static func pct(_ made: Double, _ att: Double) -> Double? { att > 0 ? made / att : nil }

    static func fgPct(_ s: StatLine) -> Double? { pct(s["fgm"], s["fga"]) }
    static func threePct(_ s: StatLine) -> Double? { pct(s["tpm"], s["tpa"]) }
    static func ftPct(_ s: StatLine) -> Double? { pct(s["ftm"], s["fta"]) }

    /// Effective FG%: a three counts 1.5 makes.
    static func eFG(_ s: StatLine) -> Double? {
        s["fga"] > 0 ? (s["fgm"] + 0.5 * s["tpm"]) / s["fga"] : nil
    }

    /// True shooting %: points per shooting chance, free throws included.
    static func trueShooting(_ s: StatLine) -> Double? {
        let chances = 2 * (s["fga"] + 0.44 * s["fta"])
        return chances > 0 ? s["pts"] / chances : nil
    }

    static func assistToTurnover(_ s: StatLine) -> Double? {
        s["tov"] > 0 ? s["ast"] / s["tov"] : (s["ast"] > 0 ? s["ast"] : nil)
    }

    /// Standard possession estimate: FGA − OREB + TOV + 0.44 × FTA.
    static func possessions(_ s: StatLine) -> Double {
        max(0, s["fga"] - s["oreb"] + s["tov"] + 0.44 * s["fta"])
    }

    static func pointsPerPossession(_ s: StatLine) -> Double? {
        let p = possessions(s)
        return p > 0 ? s["pts"] / p : nil
    }

    /// Share of the team's possessions this player finished (shot, FTs or turnover).
    static func usage(_ player: StatLine, team: StatLine) -> Double? {
        let mine = player["fga"] + 0.44 * player["fta"] + player["tov"]
        let all = team["fga"] + 0.44 * team["fta"] + team["tov"]
        return all > 0 ? mine / all : nil
    }

    static func offensiveReboundPct(_ team: StatLine, opponent: StatLine) -> Double? {
        pct(team["oreb"], team["oreb"] + opponent["dreb"])
    }

    static func turnoverPct(_ s: StatLine) -> Double? {
        let p = possessions(s)
        return p > 0 ? s["tov"] / p : nil
    }

    static func freeThrowRate(_ s: StatLine) -> Double? { pct(s["fta"], s["fga"]) }
}

// MARK: - Play breakdowns (from the event list)

/// Counts for the plays the camera sees: drives, screens, cuts, passing.
nonisolated struct PlayBreakdown: Sendable {
    var drives = 0
    var drivesBeatDefender = 0
    var driveResults: [String: Int] = [:]
    var ballScreens = 0
    var screenRolls = 0
    var screenPops = 0
    var offBallScreens: [String: Int] = [:]
    var cuts: [String: Int] = [:]
    var passes = 0
    var passFeet = 0.0
    var handoffs = 0
    var assistedMakes = 0
    var unassistedMakes = 0
    var catchAndShoot = 0
    var transitionShots = 0

    var averagePassFt: Double? { passes > 0 ? passFeet / Double(passes) : nil }
    var assistedPct: Double? {
        let all = assistedMakes + unassistedMakes
        return all > 0 ? Double(assistedMakes) / Double(all) : nil
    }

    /// `team` nil = both teams. `player` limits to plays that player started.
    init(report: GameReport, team: Int? = nil, player: Int? = nil) {
        func mine(_ e: ReportEvent) -> Bool {
            (team == nil || e.team == team) && (player == nil || e.playerKey == player)
        }
        let assists = report.events.filter { $0.type == "assist" }
        for e in report.events where mine(e) {
            switch e.type {
            case "drive":
                drives += 1
                if e.detail["beat_defender"]?.bool == true { drivesBeatDefender += 1 }
                let result = e.detail["result"]?.string ?? "other"
                driveResults[result, default: 0] += 1
            case "ball_screen":
                ballScreens += 1
                switch e.detail["screener_action"]?.string {
                case "roll": screenRolls += 1
                case "pop": screenPops += 1
                default: break
                }
            case "off_ball_screen":
                offBallScreens[e.detail["kind"]?.string ?? "screen", default: 0] += 1
            case "cut":
                cuts[e.detail["kind"]?.string ?? "cut", default: 0] += 1
            case "pass":
                passes += 1
                passFeet += e.detail["distance_ft"]?.number ?? 0
            case "handoff":
                handoffs += 1
            default:
                break
            }
        }
        // Assisted vs unassisted makes: an assist shares the shot's time and the shooter is `other`.
        for shot in report.shots where shot.made && !shot.isFreeThrow
            && (team == nil || shot.team == team) && (player == nil || shot.playerKey == player) {
            if let a = assists.first(where: { abs($0.t - shot.t) < 0.05 && $0.otherKey == shot.playerKey }) {
                assistedMakes += 1
                if (a.detail["catch_to_shot_s"]?.number ?? 9) <= 1.0 { catchAndShoot += 1 }
            } else {
                unassistedMakes += 1
            }
        }
    }
}

// MARK: - Shot filtering

nonisolated struct ShotFilter: Sendable, Equatable {
    var team: Int?
    var player: Int?
    var result: Result = .all
    var includeFreeThrows = false

    enum Result: String, CaseIterable, Sendable { case all, made, missed }

    func apply(_ shots: [ReportEvent]) -> [ReportEvent] {
        shots.filter { s in
            (team == nil || s.team == team)
                && (player == nil || s.playerKey == player)
                && (includeFreeThrows || !s.isFreeThrow)
                && (result == .all || (result == .made) == s.made)
        }
    }

    static func zones(_ shots: [ReportEvent], court: CourtGeometry) -> [ShotZone: ShootingSplit] {
        var out: [ShotZone: ShootingSplit] = [:]
        for s in shots { out[ShotZone.of(s, court: court), default: ShootingSplit()].add(s) }
        return out
    }
}

// MARK: - Formatting

nonisolated enum StatFormat {
    static func pct(_ v: Double?) -> String {
        guard let v else { return "–" }
        return "\(Int((v * 100).rounded()))%"
    }

    static func number(_ v: Double?, digits: Int = 1) -> String {
        guard let v else { return "–" }
        return v.formatted(.number.precision(.fractionLength(digits)))
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static let mistakeTitles: [String: String] = [
        "bunched": "Spacing: bunched up", "crowding_ball": "Spacing: crowding the ball", "empty_side": "Spacing: empty side",
        "poor_spacing": "Spacing: poor spacing", "standing_still": "Cutting: standing still", "slow_cut": "Cutting: slow cut",
        "cut_into_traffic": "Cutting: cut into traffic", "not_between": "Defense: not between man and rim",
        "no_help": "Defense: no help position", "late_closeout": "Defense: late closeout",
    ]

    /// "drive" → "Drive", "off_ball_screen" → "Off-ball screen".
    static func eventTitle(_ e: ReportEvent) -> String {
        switch e.type {
        case "shot":
            if e.isFreeThrow { return e.made ? "Free throw made" : "Free throw missed" }
            return "\(e.value)PT \(e.made ? "make" : "miss")"
        case "ball_screen": return "Ball screen"
        case "off_ball_screen": return "Off-ball screen"
        case "rebound": return (e.detail["offensive"]?.bool ?? false) ? "Offensive rebound" : "Defensive rebound"
        case "mistake": return mistakeTitles[e.detail["kind"]?.string ?? ""] ?? "Mistake"
        default: return e.type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func kind(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
