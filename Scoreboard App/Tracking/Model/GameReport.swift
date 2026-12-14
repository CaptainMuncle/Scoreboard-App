import Foundation

// The full analysis of one tracked game, as returned by the server's
// `/api/sessions/<id>/report`. Court positions are in FEET on a full court:
// x runs along the length (0 = baseline A), y across the width (0 = near sideline).

nonisolated struct GameReport: Decodable, Sendable {
    let meta: ReportMeta
    let teams: [ReportTeam]
    var players: [ReportPlayer]
    let teamStats: [String: StatLine]
    let events: [ReportEvent]
    let shots: [ReportEvent]
    let possessions: [PossessionSpan]
    let replay: Replay?
    let quality: ReportQuality?
    /// The automatic coach review for your team (newer servers).
    let review: CoachReview?

    enum CodingKeys: String, CodingKey {
        case meta, teams, players, events, shots, possessions, replay, quality, review
        case teamStats = "team_stats"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meta = try c.decode(ReportMeta.self, forKey: .meta)
        teams = try c.decodeIfPresent([ReportTeam].self, forKey: .teams) ?? []
        players = try c.decodeIfPresent([ReportPlayer].self, forKey: .players) ?? []
        teamStats = try c.decodeIfPresent([String: StatLine].self, forKey: .teamStats) ?? [:]
        events = try c.decodeIfPresent([ReportEvent].self, forKey: .events) ?? []
        shots = try c.decodeIfPresent([ReportEvent].self, forKey: .shots) ?? []
        possessions = try c.decodeIfPresent([PossessionSpan].self, forKey: .possessions) ?? []
        replay = try c.decodeIfPresent(Replay.self, forKey: .replay)
        quality = try c.decodeIfPresent(ReportQuality.self, forKey: .quality)
        review = try? c.decodeIfPresent(CoachReview.self, forKey: .review)
    }

    // MARK: Lookups

    /// Team 0 and team 1 (2 is referees).
    func teamName(_ id: Int) -> String {
        teams.first { $0.id == id }?.name ?? (id == 0 ? "Home" : "Away")
    }

    func stats(team id: Int) -> StatLine { teamStats[String(id)] ?? StatLine() }

    /// Players on the two teams, best scorers first.
    func roster(team id: Int) -> [ReportPlayer] {
        players.filter { $0.team == id }
            .sorted { ($0.stats["pts"], $0.stats["touches"]) > ($1.stats["pts"], $1.stats["touches"]) }
    }

    func player(_ key: Int?) -> ReportPlayer? {
        guard let key else { return nil }
        return players.first { $0.key == key }
    }

    func label(_ key: Int?) -> String { player(key)?.displayName ?? "" }

    var court: CourtGeometry { CourtGeometry.named(meta.court) }
}

nonisolated struct ReportMeta: Decodable, Sendable {
    var durationS: Double = 0
    var court: String = "ncaa"

    enum CodingKeys: String, CodingKey {
        case durationS = "duration_s", court
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationS = try c.decodeIfPresent(Double.self, forKey: .durationS) ?? 0
        court = try c.decodeIfPresent(String.self, forKey: .court) ?? "ncaa"
    }
}

nonisolated struct ReportTeam: Decodable, Sendable, Identifiable {
    let id: Int
    let name: String
}

/// A box-score line. Kept as a dictionary so new server stats show up without an app update.
nonisolated struct StatLine: Decodable, Sendable {
    var values: [String: Double] = [:]

    init(_ values: [String: Double] = [:]) { self.values = values }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        values = (try? c.decode([String: Double].self)) ?? [:]
    }

    subscript(key: String) -> Double { values[key] ?? 0 }
    func int(_ key: String) -> Int { Int(self[key].rounded()) }
}

nonisolated struct ReportPlayer: Decodable, Sendable, Identifiable {
    let key: Int
    let label: String
    var name: String
    var number: String
    let team: Int
    let secondsTracked: Double
    let distanceFt: Double
    let topSpeedMph: Double
    let avgSpeedMph: Double
    let stats: StatLine

    var id: Int { key }

    /// "#23 Jordan", "Jordan", "#23", or the tracker's label such as "A2".
    var displayName: String {
        switch (number.isEmpty, name.isEmpty) {
        case (false, false): "#\(number) \(name)"
        case (true, false): name
        case (false, true): "#\(number)"
        default: label
        }
    }

    enum CodingKeys: String, CodingKey {
        case key, label, name, number, team, stats
        case secondsTracked = "seconds_tracked", distanceFt = "distance_ft"
        case topSpeedMph = "top_speed_mph", avgSpeedMph = "avg_speed_mph"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(Int.self, forKey: .key)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? "P\(key)"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        number = try c.decodeIfPresent(String.self, forKey: .number) ?? ""
        team = try c.decodeIfPresent(Int.self, forKey: .team) ?? 2
        secondsTracked = try c.decodeIfPresent(Double.self, forKey: .secondsTracked) ?? 0
        distanceFt = try c.decodeIfPresent(Double.self, forKey: .distanceFt) ?? 0
        topSpeedMph = try c.decodeIfPresent(Double.self, forKey: .topSpeedMph) ?? 0
        avgSpeedMph = try c.decodeIfPresent(Double.self, forKey: .avgSpeedMph) ?? 0
        stats = try c.decodeIfPresent(StatLine.self, forKey: .stats) ?? StatLine()
    }
}

/// One play: shot, pass, handoff, drive, cut, ball_screen, off_ball_screen,
/// rebound, assist, steal or turnover.
nonisolated struct ReportEvent: Decodable, Sendable, Identifiable {
    let type: String
    let t: Double
    let tEnd: Double?
    let team: Int?
    let x: Double?
    let y: Double?
    let playerKey: Int?
    let otherKey: Int?
    let detail: [String: JSONValue]

    var id: String { "\(type)-\(t)-\(playerKey ?? -1)" }

    enum CodingKeys: String, CodingKey {
        case type, t, team, x, y, detail
        case tEnd = "t_end", playerKey = "player_key", otherKey = "other_key"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        t = try c.decode(Double.self, forKey: .t)
        tEnd = try c.decodeIfPresent(Double.self, forKey: .tEnd)
        team = try c.decodeIfPresent(Int.self, forKey: .team)
        x = try c.decodeIfPresent(Double.self, forKey: .x)
        y = try c.decodeIfPresent(Double.self, forKey: .y)
        playerKey = try c.decodeIfPresent(Int.self, forKey: .playerKey)
        otherKey = try c.decodeIfPresent(Int.self, forKey: .otherKey)
        detail = try c.decodeIfPresent([String: JSONValue].self, forKey: .detail) ?? [:]
    }

    // Shot helpers
    var made: Bool { detail["made"]?.bool ?? false }
    var value: Int { Int(detail["value"]?.number ?? 2) }
    var isFreeThrow: Bool { detail["kind"]?.string == "FT" || value == 1 }
    var basket: Int? { detail["basket"]?.number.map { Int($0) } }
}

nonisolated struct PossessionSpan: Decodable, Sendable {
    let key: Int
    let t0: Double
    let t1: Double
}

/// Everyone's court position about 5 times a second, for the court replay.
nonisolated struct Replay: Decodable, Sendable {
    let hz: Double
    let frames: [ReplayFrame]
}

nonisolated struct ReplayFrame: Decodable, Sendable {
    /// Seconds into the game.
    let t: Double
    /// [player key, x, y] for each tracked person.
    let p: [[Double]]
    /// Ball position, if seen.
    let b: [Double]?
    /// Key of the player holding the ball.
    let h: Int?
    /// Team on offence (0, 1) or -1.
    let o: Int?
    /// Feet on the court from the pose model: player key -> [left x, left y, right x, right y].
    /// Only present for players whose ankles were seen.
    let f: [String: [Double]]?
}

nonisolated struct ReportQuality: Decodable, Sendable {
    let ballSeenPct: Double?
    let possessionKnownPct: Double?
    let calibrationErrorFt: Double?

    enum CodingKeys: String, CodingKey {
        case ballSeenPct = "ball_seen_pct"
        case possessionKnownPct = "possession_known_pct"
        case calibrationErrorFt = "calibration_error_ft"
    }
}
