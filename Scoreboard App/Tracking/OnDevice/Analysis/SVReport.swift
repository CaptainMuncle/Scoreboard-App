import Foundation

// Full analysis -> the report JSON the Games screens read (report.py). Same keys as the
// server's /api/sessions/<id>/report, so GameReport decodes it unchanged.

nonisolated enum SVReport {
    static let statKeys = ["pts", "fgm", "fga", "tpm", "tpa", "ftm", "fta", "oreb", "dreb", "reb", "ast", "stl", "tov",
                           "passes", "passes_received", "handoffs", "touches", "drives", "drives_beat_defender",
                           "cuts", "cuts_received", "ball_screens_set", "off_ball_screens_set", "screens_used",
                           "time_of_possession_s", "mistakes", "spacing_mistakes", "cut_mistakes", "defense_mistakes"]
    static let ftpsToMph = 0.681818

    static func blank() -> [String: Double] { Dictionary(uniqueKeysWithValues: statKeys.map { ($0, 0.0) }) }

    /// Runs everything and returns the report as a JSON-ready dictionary.
    static func run(log: SVGameLog, calib: SVCalibration, cfg: SVConfig, overrides: [String: Any] = [:]) -> [String: Any] {
        let start = Date()
        if log.nFrames == 0 {
            return ["meta": ["n_frames": 0, "court": calib.court, "duration_s": 0], "teams": teams(cfg), "players": [],
                    "events": [], "shots": [], "team_stats": [:], "possessions": [],
                    "mistakes_summary": ["spacing": 0, "cutting": 0, "defense": 0]]
        }
        let D = SVAnalyze.buildDense(log, cfg: cfg, overrides: overrides)
        let rims = SVAnalyze.resolveRims(calib)
        let holder = SVAnalyze.possession(D, calib: calib, cfg: cfg)
        let shots = rims.isEmpty ? [] : SVAnalyze.shots(D, holder: holder, rims: rims, calib: calib, cfg: cfg)
        let (events, segs, offense) = SVEvents.build(D, holder: holder, shots: shots, calib: calib, cfg: cfg)

        let P = D.P
        var stats = (0..<P).map { _ in blank() }
        for sg in segs {
            stats[sg.holder]["touches"]! += 1
            stats[sg.holder]["time_of_possession_s"]! += D.T[sg.f1] - D.T[sg.f0]
        }
        func inc(_ p: Int, _ k: String, _ v: Double = 1) { stats[p][k]! += v }
        for e in events {
            let p = e.player, o = e.other, d = e.detail
            if p < 0 { continue }
            switch e.type {
            case "shot":
                let made = (d["made"] as? Bool) ?? false
                if (d["kind"] as? String) == "FT" {
                    inc(p, "fta"); if made { inc(p, "ftm") }
                } else {
                    inc(p, "fga"); if made { inc(p, "fgm") }
                    if (d["value"] as? Int) == 3 { inc(p, "tpa"); if made { inc(p, "tpm") } }
                }
                inc(p, "pts", Double((d["points"] as? Int) ?? 0))
            case "rebound":
                inc(p, ((d["offensive"] as? Bool) ?? false) ? "oreb" : "dreb"); inc(p, "reb")
            case "assist": inc(p, "ast")
            case "steal": inc(p, "stl")
            case "turnover": inc(p, "tov")
            case "pass", "handoff":
                inc(p, "passes")
                if e.type == "handoff" { inc(p, "handoffs") }
                if o >= 0 { inc(o, "passes_received") }
            case "drive":
                inc(p, "drives"); if (d["beat_defender"] as? Bool) == true { inc(p, "drives_beat_defender") }
            case "cut":
                inc(p, "cuts"); if (d["received_pass"] as? Bool) == true { inc(p, "cuts_received") }
            case "ball_screen":
                inc(p, "ball_screens_set"); if o >= 0 { inc(o, "screens_used") }
            case "off_ball_screen":
                inc(p, "off_ball_screens_set"); if o >= 0 { inc(o, "screens_used") }
            case "mistake":
                inc(p, "mistakes")
                if let cat = d["category"] as? String, let k = SVMistakes.statOfCategory[cat] { inc(p, k) }
            default: break
            }
        }

        let spd = D.speed()
        let dt = D.F > 1 ? SVMath.gradient(D.T, Array(0..<D.F).map(Double.init)) : [1.0]
        for p in 0..<P { stats[p]["time_of_possession_s"] = SVMath.round(stats[p]["time_of_possession_s"]!, 1) }
        var players: [[String: Any]] = []
        for pl in D.players {
            let p = pl.pid
            var dist = 0.0
            if D.F > 1 {
                for f in 1..<D.F {
                    let st = hypot(D.pos[f][p][0] - D.pos[f - 1][p][0], D.pos[f][p][1] - D.pos[f - 1][p][1])
                    if st.isFinite, st < 3.0 { dist += st }
                }
            }
            var tracked = 0.0
            var sp: [Double] = []
            for f in 0..<D.F where D.present(f, p) {
                tracked += dt[f]
                if spd[f][p].isFinite { sp.append(spd[f][p]) }
            }
            let st = stats[p]
            players.append([
                "key": pl.key, "pid": p, "label": pl.label, "short": pl.short, "name": pl.name, "number": pl.number,
                "team": pl.team, "tids": pl.tids,
                "seconds_tracked": SVMath.round(tracked, 1),
                "distance_ft": dist.rounded(),
                "top_speed_mph": sp.count > 10 ? SVMath.round(SVMath.percentile(sp, 98) * ftpsToMph, 1) : 0.0,
                "avg_speed_mph": sp.isEmpty ? 0.0 : SVMath.round(sp.reduce(0, +) / Double(sp.count) * ftpsToMph, 1),
                "stats": intify(st),
            ])
        }
        // mistakes not pinned on one player (e.g. empty_side) still count for the team
        var mistakesSummary = ["spacing": 0, "cutting": 0, "defense": 0]
        var teamExtra: [Int: [String: Double]] = [0: [:], 1: [:]]
        for e in events where e.type == "mistake" {
            guard let cat = e.detail["category"] as? String else { continue }
            mistakesSummary[cat, default: 0] += 1
            if e.player < 0, e.team == 0 || e.team == 1, let k = SVMistakes.statOfCategory[cat] {
                teamExtra[e.team]!["mistakes", default: 0] += 1
                teamExtra[e.team]![k, default: 0] += 1
            }
        }
        var teamStats: [String: Any] = [:]
        for tm in [0, 1] {
            var agg = blank()
            for (i, pl) in D.players.enumerated() where pl.team == tm {
                for k in statKeys { agg[k]! += stats[i][k]! }
            }
            for (k, v) in teamExtra[tm]! { agg[k]! += v }
            agg["time_of_possession_s"] = SVMath.round(agg["time_of_possession_s"]!, 1)
            teamStats[String(tm)] = intify(agg)
        }

        // replay at ~5 Hz for the court minimap
        let hz = 5.0
        var replay: [[String: Any]] = []
        if D.F > 0 {
            var tg = D.T[0]
            var fi = 0
            while tg <= D.T[D.F - 1] + 1e-6 {
                while fi < D.F - 1, D.T[fi] < tg { fi += 1 }
                let f = fi
                let ps: [[Double]] = (0..<P).filter { D.present(f, $0) }.map {
                    [Double(D.players[$0].key), SVMath.round(D.pos[f][$0][0], 1), SVMath.round(D.pos[f][$0][1], 1)]
                }
                let h = holder[f]
                var b: Any = NSNull()
                if h >= 0, D.present(f, h) { b = [SVMath.round(D.pos[f][h][0], 1), SVMath.round(D.pos[f][h][1], 1)] }
                replay.append(["t": SVMath.round(D.T[f], 2), "p": ps.map { [Int($0[0]), $0[1], $0[2]] as [Any] }, "b": b,
                               "h": h >= 0 ? D.players[h].key as Any : NSNull(), "o": offense[f]])
                tg += 1 / hz
            }
        }
        let ev = events.map { $0.json(D) }
        let known = holder.filter { $0 >= 0 }.count
        var quality: [String: Any] = [
            "ball_seen_pct": SVMath.round(100 * Double(D.ballSeen.filter { $0 }.count) / Double(max(1, D.F)), 1),
            "raw_tracks": log.players.count,
            "players_after_stitch": P,
            "possession_known_pct": SVMath.round(100 * Double(known) / Double(max(1, D.F)), 1),
            "rims": rims.count,
        ]
        quality["calibration_error_ft"] = calib.errorFeet().map { SVMath.round($0, 2) as Any } ?? NSNull()
        return [
            "meta": ["duration_s": SVMath.round(D.T[D.F - 1] - D.T[0], 1), "fps": cfg.processFPS, "n_frames": D.F,
                     "court": calib.court, "court_length": calib.spec.length, "court_width": calib.spec.width,
                     "rims": rims.map { ["cx": $0.cx, "cy": $0.cy, "width_px": $0.width_px, "court_index": $0.court_index] },
                     "segments": [], "analysis_s": SVMath.round(Date().timeIntervalSince(start), 2),
                     "generated": Date().timeIntervalSince1970, "source": "device"],
            "teams": teams(cfg),
            "players": players,
            "team_stats": teamStats,
            "events": ev,
            "shots": ev.filter { ($0["type"] as? String) == "shot" },
            "mistakes_summary": mistakesSummary,
            "possessions": segs.map { ["key": D.players[$0.holder].key, "t0": SVMath.round(D.T[$0.f0], 2), "t1": SVMath.round(D.T[$0.f1], 2)] },
            "replay": ["hz": hz, "frames": replay],
            "quality": quality,
        ]
    }

    static func teams(_ cfg: SVConfig) -> [[String: Any]] {
        [["id": 0, "name": cfg.teamNames.first ?? "Home"], ["id": 1, "name": cfg.teamNames.count > 1 ? cfg.teamNames[1] : "Away"]]
    }

    /// Whole-number stats as Int (like the server), possession time stays a Double.
    private static func intify(_ s: [String: Double]) -> [String: Any] {
        var o: [String: Any] = [:]
        for (k, v) in s { o[k] = k == "time_of_possession_s" ? v as Any : Int(v.rounded()) as Any }
        return o
    }

    /// JSON bytes, with NaN / infinity written as null.
    static func data(_ report: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: clean(report), options: [.sortedKeys])
    }

    private static func clean(_ v: Any) -> Any {
        switch v {
        case let d as [String: Any]: return d.mapValues { clean($0) }
        case let a as [Any]: return a.map { clean($0) }
        case let x as Double: return x.isFinite ? x : NSNull()
        default: return v
        }
    }
}
