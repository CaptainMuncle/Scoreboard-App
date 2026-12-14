import Foundation

// Possession segments and basketball events (events.py).

nonisolated final class SVEvent {
    var type: String
    var t: Double
    var f: Int
    var player: Int
    var other: Int
    var team: Int
    var tEnd: Double?
    var x: Double?
    var y: Double?
    var detail: [String: Any]

    init(_ type: String, _ t: Double, _ f: Int, _ player: Int, _ other: Int, _ team: Int,
         tEnd: Double? = nil, x: Double? = nil, y: Double? = nil, detail: [String: Any] = [:]) {
        self.type = type; self.t = t; self.f = f; self.player = player; self.other = other; self.team = team
        self.tEnd = tEnd; self.x = x; self.y = y; self.detail = detail
    }

    func json(_ D: SVDense) -> [String: Any] {
        var d: [String: Any] = ["type": type, "t": SVMath.round(t, 2), "f": f, "player": player, "other": other, "team": team,
                                "detail": detail]
        d["t_end"] = tEnd.map { SVMath.round($0, 2) } ?? NSNull()
        if let x, x.isFinite, let y, y.isFinite { d["x"] = SVMath.round(x, 1); d["y"] = SVMath.round(y, 1) } else { d["x"] = NSNull(); d["y"] = NSNull() }
        d["player_key"] = player >= 0 ? D.players[player].key as Any : NSNull()
        d["other_key"] = other >= 0 ? D.players[other].key as Any : NSNull()
        return d
    }
}

nonisolated struct SVSegment { var holder: Int; var f0: Int; var f1: Int }

nonisolated enum SVEvents {
    static func dist(_ a: [Double], _ b: [Double]) -> Double { hypot(a[0] - b[0], a[1] - b[1]) }
    static func dist(_ a: [Double], _ b: (Double, Double)) -> Double { hypot(a[0] - b.0, a[1] - b.1) }
    static func pos(_ D: SVDense, _ f: Int, _ p: Int) -> [Double] { D.pos[min(max(f, 0), D.F - 1)][p] }

    static func segments(_ holder: [Int], _ D: SVDense, cfg: SVConfig) -> [SVSegment] {
        let fps = cfg.processFPS
        let F = holder.count
        var segs: [SVSegment] = []
        var f = 0
        while f < F {
            let h = holder[f]
            if h < 0 { f += 1; continue }
            var g = f
            while g + 1 < F, holder[g + 1] == h { g += 1 }
            segs.append(SVSegment(holder: h, f0: f, f1: g))
            f = g + 1
        }
        var merged: [SVSegment] = []
        for s in segs {
            if let last = merged.last, last.holder == s.holder, D.T[s.f0] - D.T[last.f1] < 0.8 {
                merged[merged.count - 1].f1 = s.f1
            } else { merged.append(s) }
        }
        let minF = Int(cfg.minPossessionS * fps)
        segs = merged.filter { $0.f1 - $0.f0 + 1 >= max(1, minF) }
        let teams = D.players.map(\.team)
        var out: [SVSegment] = []
        var i = 0
        while i < segs.count {
            let s = segs[i]
            if let a = out.last, i + 1 < segs.count {
                let c = segs[i + 1]
                let short = D.T[s.f1] - D.T[s.f0] < 0.8
                if short, teams[a.holder] == teams[c.holder], teams[c.holder] != teams[s.holder] { i += 1; continue }
            }
            out.append(s)
            i += 1
        }
        if out.count >= 3 {
            for i in 1..<(out.count - 1) {
                let a = out[i - 1], x = out[i], c = out[i + 1]
                if teams[a.holder] == teams[c.holder], teams[c.holder] != teams[x.holder], teams[x.holder] == 0 || teams[x.holder] == 1 {
                    if D.T[x.f1] - D.T[x.f0] < 2.5 {
                        let d = (x.f0...x.f1).compactMap { f -> Double? in
                            let p1 = D.pos[f][x.holder], p2 = D.pos[f][c.holder]
                            return p1[0].isFinite && p2[0].isFinite ? dist(p1, p2) : nil
                        }
                        if !d.isEmpty, SVMath.median(d) < 4.5 { out[i] = SVSegment(holder: c.holder, f0: x.f0, f1: x.f1) }
                    }
                }
            }
        }
        var res: [SVSegment] = []
        for s in out {
            if let last = res.last, last.holder == s.holder, D.T[s.f0] - D.T[last.f1] < 1.5 {
                res[res.count - 1].f1 = s.f1
            } else { res.append(s) }
        }
        return res
    }

    static func attackRim(_ D: SVDense, _ spec: SVCourt, _ f: Int, _ p: Int) -> (Double, Double) {
        var x = pos(D, f, p)[0]
        if !x.isFinite { x = 0 }
        return spec.rims[spec.nearestRim(x)]
    }

    static func defenderMatching(_ D: SVDense, offense: [Int], step: Int) -> [[Int]] {
        let F = D.F, P = D.P
        let teams = D.players.map(\.team)
        var match = Array(repeating: Array(repeating: -1, count: P), count: F)
        var f = 0
        while f < F {
            defer { f += step }
            let ot = offense[f]
            if ot < 0 { continue }
            let off = (0..<P).filter { D.pos[f][$0][0].isFinite && teams[$0] == ot }
            let dfn = (0..<P).filter { D.pos[f][$0][0].isFinite && teams[$0] == 1 - ot }
            if off.isEmpty || dfn.isEmpty { continue }
            let C = off.map { o in dfn.map { d in dist(D.pos[f][o], D.pos[f][d]) } }
            for (a, b) in SVAssignment.solve(C) where C[a][b] < 15 {
                for ff in f..<min(F, f + step) { match[ff][off[a]] = dfn[b] }
            }
        }
        return match
    }

    static func build(_ D: SVDense, holder: [Int], shots: [SVShot], calib: SVCalibration, cfg: SVConfig)
        -> (events: [SVEvent], segs: [SVSegment], offense: [Int]) {
        let fps = cfg.processFPS
        let teams = D.players.map(\.team)
        let segs = segments(holder, D, cfg: cfg)
        var events: [SVEvent] = []
        let F = D.F

        var offense = [Int](repeating: -1, count: F)
        var cur = -1
        var si = 0
        for f in 0..<F {
            while si < segs.count, segs[si].f1 < f { si += 1 }
            if si < segs.count, segs[si].f0 <= f, f <= segs[si].f1 {
                let tm = teams[segs[si].holder]
                cur = (tm == 0 || tm == 1) ? tm : -1
            }
            offense[f] = cur
        }
        for s in shots where s.made && s.shooter >= 0 && (teams[s.shooter] == 0 || teams[s.shooter] == 1) {
            var nf = s.fEnd + 1
            while nf < F, holder[nf] < 0 { offense[nf] = 1 - teams[s.shooter]; nf += 1 }
        }
        let byRelease = shots.sorted { $0.fRelease < $1.fRelease }
        func shotBetween(_ fa: Int, _ fb: Int) -> SVShot? { byRelease.first { fa - 2 <= $0.fRelease && $0.fRelease <= fb } }

        for s in shots {
            events.append(SVEvent("shot", s.t, s.fRelease, s.shooter, -1, s.shooter >= 0 ? teams[s.shooter] : -1,
                                  tEnd: D.T[s.fEnd], x: s.x, y: s.y,
                                  detail: ["made": s.made, "points": s.made ? s.points : 0, "value": s.points,
                                           "kind": s.kind, "confidence": s.confidence, "basket": s.courtRim]))
        }
        var dead: [(Int, Int)] = []
        for s in shots where s.made && s.shooter >= 0 {
            let other = (teams[s.shooter] == 0 || teams[s.shooter] == 1) ? 1 - teams[s.shooter] : -1
            var end = s.fEnd + Int(6 * fps)
            for sg in segs where sg.f0 > s.fEnd && teams[sg.holder] == other && D.T[sg.f1] - D.T[sg.f0] >= 0.8 {
                end = sg.f0; break
            }
            dead.append((s.fEnd, end))
        }
        func inDead(_ f: Int) -> Bool { dead.contains { $0.0 <= f && f <= $0.1 } }
        func segLen(_ sg: SVSegment) -> Double { D.T[sg.f1] - D.T[sg.f0] }

        var lastPassTo: [Int: (Int, Int, Double)] = [:]
        if segs.count >= 2 {
            for i in 1..<segs.count {
                let A = segs[i - 1], B = segs[i]
                let a = A.holder, b = B.holder
                let ta = teams[a], tb = teams[b]
                let t0 = D.T[A.f1], t1 = D.T[B.f0]
                let s = shotBetween(A.f1, B.f0)
                if ta == 2 || tb == 2 { continue }
                if s == nil, inDead(A.f1) || inDead(B.f0) { continue }
                if let s {
                    if !s.made {
                        let off = s.shooter >= 0 && teams[s.shooter] == tb
                        let p = pos(D, B.f0, b)
                        events.append(SVEvent("rebound", t1, B.f0, b, s.shooter, tb, x: p[0], y: p[1], detail: ["offensive": off]))
                    }
                    continue
                }
                if a == b { continue }
                let pa = pos(D, A.f1, a), pb = pos(D, B.f0, b)
                let d = pa[0].isFinite && pb[0].isFinite ? dist(pa, pb) : Double.nan
                if ta == tb {
                    let typ = d.isFinite && d <= cfg.handoffMaxFt && t1 - t0 < 0.6 ? "handoff" : "pass"
                    if typ == "handoff" {
                        let vb = D.vel[min(B.f0 + 2, D.F - 1)][b]
                        if !vb[0].isFinite || hypot(vb[0], vb[1]) < 4.0 { continue }
                    }
                    if typ == "pass", t1 - t0 < 0.15 { continue }
                    events.append(SVEvent(typ, t0, A.f1, a, b, ta, tEnd: t1, x: pa[0], y: pa[1], detail: [
                        "distance_ft": d.isFinite ? SVMath.round(d, 1) as Any : NSNull(),
                        "air_time_s": SVMath.round(t1 - t0, 2),
                        "to_x": pb[0].isFinite ? SVMath.round(pb[0], 1) as Any : NSNull(),
                        "to_y": pb[1].isFinite ? SVMath.round(pb[1], 1) as Any : NSNull(),
                    ]))
                    lastPassTo[i] = (a, i - 1, t1)
                } else {
                    let keeps = segLen(B) >= 0.8 || (i + 1 < segs.count && teams[segs[i + 1].holder] == tb)
                    if !keeps, shotBetween(B.f0, B.f1 + Int(0.5 * fps)) == nil { continue }
                    events.append(SVEvent("turnover", t0, A.f1, a, b, ta, x: pa[0], y: pa[1], detail: ["steal": t1 - t0 < 2.5]))
                    if t1 - t0 < 2.5 { events.append(SVEvent("steal", t1, B.f0, b, a, tb, x: pb[0], y: pb[1])) }
                }
            }
        }
        // assists
        for s in shots where s.made && s.shooter >= 0 && s.kind != "FT" {
            var idx: Int? = nil
            for (i, sg) in segs.enumerated() where sg.holder == s.shooter && sg.f0 <= s.fRelease && s.fRelease <= sg.f1 + 2 { idx = i }
            guard let idx, let lp = lastPassTo[idx] else { continue }
            if s.t - lp.2 <= cfg.assistWindowS {
                events.append(SVEvent("assist", s.t, s.fRelease, lp.0, s.shooter, teams[lp.0], detail: ["catch_to_shot_s": SVMath.round(s.t - lp.2, 2)]))
            }
        }
        // settled half-court offense
        var settled = [Bool](repeating: false, count: F)
        var since = 0.0, prevTeam = -1
        for f in 0..<F {
            let ot = offense[f]
            if ot != prevTeam { since = D.T[f]; prevTeam = ot }
            settled[f] = (ot == 0 || ot == 1) && D.T[f] - since >= 1.5
        }
        for s in shots {
            let a = max(0, s.fRelease - Int(0.3 * fps)), b = min(F, s.fEnd + Int(2.0 * fps))
            if a < b { for f in a..<b { settled[f] = false } }
        }
        let match = defenderMatching(D, offense: offense, step: max(1, Int(fps) / 10))
        events += drives(D, segs, shots, match, calib, cfg)
        events += cuts(D, holder, offense, match, calib, cfg, settled)
        events += screens(D, holder, offense, match, calib, cfg, settled)
        events = foldCuts(events)
        events += SVMistakes.detect(D, holder: holder, shots: shots, segs: segs, offense: offense, settled: settled,
                                    match: match, events: events, calib: calib, cfg: cfg)
        events.sort { ($0.t, $0.type) < ($1.t, $1.type) }
        return (events, segs, offense)
    }

    static func foldCuts(_ events: [SVEvent]) -> [SVEvent] {
        let screens = events.filter { $0.type == "ball_screen" || $0.type == "off_ball_screen" }
        var out: [SVEvent] = []
        for e in events {
            if e.type != "cut" { out.append(e); continue }
            guard let host = screens.first(where: { -1.0 <= e.t - $0.t && e.t - $0.t <= 1.5 && (e.player == $0.player || e.player == $0.other) }) else {
                out.append(e); continue
            }
            let role = e.player == host.other ? "user_cut" : "screener_cut"
            host.detail[role] = e.detail["kind"]
            if role == "screener_cut", host.type == "ball_screen", (e.detail["gain_ft"] as? Double ?? 0) >= 6 {
                host.detail["screener_action"] = "roll"
            }
        }
        return out
    }

    // MARK: drives
    static func drives(_ D: SVDense, _ segs: [SVSegment], _ shots: [SVShot], _ match: [[Int]], _ calib: SVCalibration, _ cfg: SVConfig) -> [SVEvent] {
        let fps = cfg.processFPS
        var out: [SVEvent] = []
        let teams = D.players.map(\.team)
        let spec = calib.spec
        for (i, sg) in segs.enumerated() {
            let p = sg.holder
            if teams[p] != 0 && teams[p] != 1 { continue }
            let rim = attackRim(D, spec, sg.f0, p)
            let fr = Array(sg.f0...sg.f1)
            let pos = fr.map { D.pos[$0][p] }
            if pos.allSatisfy({ !$0[0].isFinite }) { continue }
            let dr = pos.map { hypot($0[0] - rim.0, $0[1] - rim.1) }
            var a = 0
            let maxw = Int(cfg.driveMaxS * fps)
            while a < fr.count - 2 {
                if !dr[a].isFinite { a += 1; continue }
                let winEnd = min(dr.count, a + maxw)
                let win = Array(dr[a..<winEnd])
                guard let j = win.indices.filter({ win[$0].isFinite }).min(by: { (win[$0], $0) < (win[$1], $1) }) else { a += 1; continue }
                var jj = j
                var gain = dr[a] - win[j]
                if gain >= cfg.driveMinGainFt, win[j] <= cfg.driveEndMaxRimFt, j > 0 {
                    var close = [Double](repeating: 0, count: j + 1)
                    if j >= 2 { close = SVMath.gradient(Array(dr[a...(a + j)]), fr[a...(a + j)].map { D.T[$0] }).map { -$0 } }
                    let k0 = close.indices.first { close[$0] > 5.0 } ?? 0
                    let endD = win[j]
                    if k0 > 0, dr[a + k0] - endD >= cfg.driveMinGainFt {
                        a = a + k0; jj = j - k0
                        gain = dr[a] - endD
                    }
                    let aa = a
                    let dt = D.T[fr[aa + jj]] - D.T[fr[aa]]
                    var path = 0.0
                    for q in aa..<(aa + jj) {
                        let st = hypot(pos[q + 1][0] - pos[q][0], pos[q + 1][1] - pos[q][1])
                        if st.isFinite { path += st }
                    }
                    if dt > 0, path / dt >= cfg.driveMinSpeed {
                        let fa = fr[aa], fb = fr[aa + jj]
                        let d = match[fa][p]
                        var beat = false
                        if d >= 0, D.pos[fb][d][0].isFinite {
                            let dd0 = dist(D.pos[fa][d], rim), dd1 = dist(D.pos[fb][d], rim)
                            beat = dd0 < dr[aa] && dd1 > endD + 1.0
                        }
                        var result = "kept"
                        for s in shots where s.shooter == p && sg.f0 <= s.fRelease && s.fRelease <= sg.f1 + 2 {
                            result = s.made ? "shot_made" : "shot_missed"
                        }
                        if result == "kept", i + 1 < segs.count {
                            let nx = segs[i + 1]
                            if D.T[nx.f0] - D.T[sg.f1] < 2.0 { result = teams[nx.holder] == teams[p] ? "pass" : "turnover" }
                        }
                        let side = (pos[aa][1] - rim.1) * (rim.0 < 47 ? 1 : -1) > 0 ? "left" : "right"
                        out.append(SVEvent("drive", D.T[fa], fa, p, d, teams[p], tEnd: D.T[fb], x: pos[aa][0], y: pos[aa][1], detail: [
                            "gain_ft": SVMath.round(gain, 1), "end_rim_ft": SVMath.round(endD, 1),
                            "beat_defender": beat, "result": result, "lane": side]))
                        a = aa + jj + 1
                        continue
                    }
                }
                a += max(1, Int(fps * 0.2))
            }
        }
        return out
    }

    // MARK: cuts
    static func cuts(_ D: SVDense, _ holder: [Int], _ offense: [Int], _ match: [[Int]], _ calib: SVCalibration, _ cfg: SVConfig, _ settled: [Bool]) -> [SVEvent] {
        let fps = cfg.processFPS
        var out: [SVEvent] = []
        let teams = D.players.map(\.team)
        let spd = D.speed()
        let F = D.F, P = D.P
        let spec = calib.spec
        for p in 0..<P {
            if teams[p] != 0 && teams[p] != 1 { continue }
            let fast = (0..<F).map { f in spd[f][p] >= cfg.cutMinSpeed && offense[f] == teams[p] && holder[f] != p && settled[f] }
            for (s, e) in SVMath.runs(fast) {
                if Double(e - s) < cfg.cutMinS * fps { continue }
                let pa = max(0, s - Int(0.6 * fps)), pb = max(1, s - Int(0.1 * fps))
                if pa < pb {
                    let pre = (pa..<pb).map { spd[$0][p] }.filter { $0.isFinite }
                    if !pre.isEmpty, pre.reduce(0, +) / Double(pre.count) > 0.65 * cfg.cutMinSpeed { continue }
                }
                let s0 = max(0, s - Int(0.15 * fps))
                let p0 = D.pos[s0][p], p1 = D.pos[e - 1][p]
                if !(p0[0].isFinite && p1[0].isFinite) { continue }
                let rim = spec.rims[spec.nearestRim(p1[0])]
                let g = dist(p0, rim) - dist(p1, rim)
                let hf = holder[s0]
                let ballP: [Double]? = hf >= 0 ? D.pos[s0][hf] : nil
                var kind: String? = nil
                if g >= cfg.cutMinGainFt {
                    kind = "basket_cut"
                    let d = match[s0][p]
                    if d >= 0, let bp = ballP, D.pos[s0][d][0].isFinite, bp[0].isFinite, dist(D.pos[s0][d], bp) < dist(p0, bp) - 1.0 {
                        kind = "backdoor_cut"
                    }
                } else if let bp = ballP, bp[0].isFinite {
                    let gb = dist(p0, bp) - dist(p1, bp)
                    if gb >= cfg.cutMinGainFt, g < 0 { kind = "flash_cut" }
                }
                guard let kind else { continue }
                let endF = min(F - 1, e + Int(1.5 * fps))
                let got = (s...endF).contains { holder[$0] == p }
                // average speed over the cut (path length / time)
                var path = 0.0
                if e - 1 > s {
                    for k in s..<(e - 1) {
                        let st = hypot(D.pos[k + 1][p][0] - D.pos[k][p][0], D.pos[k + 1][p][1] - D.pos[k][p][1])
                        if st.isFinite { path += st }
                    }
                }
                let dur = D.T[e - 1] - D.T[s]
                let cutSpeed = dur > 0 ? path / dur : 0.0
                out.append(SVEvent("cut", D.T[s], s, p, match[s0][p], teams[p], tEnd: D.T[e - 1], x: p0[0], y: p0[1], detail: [
                    "kind": kind, "gain_ft": SVMath.round(g, 1), "received_pass": got,
                    "to_x": SVMath.round(p1[0], 1), "to_y": SVMath.round(p1[1], 1),
                    "speed_ft_s": SVMath.round(cutSpeed, 1)]))
            }
        }
        return out
    }

    // MARK: screens
    static func screens(_ D: SVDense, _ holder: [Int], _ offense: [Int], _ match: [[Int]], _ calib: SVCalibration, _ cfg: SVConfig, _ settled: [Bool]) -> [SVEvent] {
        let fps = cfg.processFPS
        var out: [SVEvent] = []
        let teams = D.players.map(\.team)
        let spd = D.speed()
        let F = D.F, P = D.P
        let spec = calib.spec
        let stillN = max(1, Int(cfg.screenStillS * fps))
        var still = Array(repeating: Array(repeating: false, count: P), count: F)
        if F >= stillN {
            for p in 0..<P {
                var csum = [0.0]
                for f in 0..<F { csum.append(csum[f] + ((spd[f][p] < cfg.screenStillSpeed && spd[f][p].isFinite) ? 1 : 0)) }
                for f in (stillN - 1)..<F { still[f][p] = csum[f + 1] - csum[f + 1 - stillN] >= Double(stillN) * 0.85 }
            }
        }
        var lastPair: [String: Double] = [:]
        let step = max(1, Int(fps) / 15)
        var f = 0
        while f < F {
            defer { f += step }
            let ot = offense[f]
            if (ot != 0 && ot != 1) || !settled[f] { continue }
            let offp = (0..<P).filter { teams[$0] == ot && D.pos[f][$0][0].isFinite }
            for S in offp {
                if !still[f][S] || holder[f] == S { continue }
                for U in offp {
                    if U == S || !(spd[f][U] >= 5.0) { continue }
                    if dist(D.pos[f][U], D.pos[f][S]) > cfg.screenBrushFt { continue }
                    let key = "\(S),\(U)"
                    if D.T[f] - (lastPair[key] ?? -1e9) < cfg.screenCooldownS { continue }
                    let fb = max(0, f - Int(0.6 * fps))
                    let Dd = match[fb][U]
                    if Dd < 0 { continue }
                    let dd = (max(0, f - Int(0.4 * fps))..<min(F, f + Int(0.6 * fps))).compactMap { k -> Double? in
                        D.pos[k][Dd][0].isFinite ? dist(D.pos[k][Dd], D.pos[k][S]) : nil
                    }
                    if dd.isEmpty || dd.min()! > cfg.screenDefenderFt { continue }
                    let fr = Array(max(0, f - Int(0.5 * fps))..<min(F, f + Int(0.5 * fps)))
                    let fc = fr.map { k -> (Double, Int) in (D.pos[k][U][0].isFinite ? dist(D.pos[k][U], D.pos[k][S]) : 99, k) }
                        .min { $0 < $1 }!.1
                    lastPair[key] = D.T[fc]
                    let hw = Array(holder[max(0, fc - Int(0.6 * fps))..<min(F, fc + Int(0.6 * fps))])
                    if hw.contains(S) { continue }
                    let rim = spec.rims[spec.nearestRim(D.pos[fc][S][0])]
                    let onBall = holder[fc] == U || holder[f] == U
                    let w2 = min(F - 1, fc + Int(cfg.rollPopWindowS * fps))
                    let w0 = max(0, fc - Int(0.8 * fps))
                    var detail: [String: Any] = ["defender": Dd, "defender_key": D.players[Dd].key]
                    let typ: String
                    if onBall {
                        typ = "ball_screen"
                        let spot = D.pos[fc][S]
                        func nearRim(_ k: Int) -> Int {
                            let h = holder[k]
                            return offp.filter { q in q != h && D.pos[k][q][0].isFinite && dist(D.pos[k][q], rim) < 9.0 }.count
                        }
                        let before = nearRim(fc)
                        var after = 0
                        var k = min(F - 1, fc + Int(0.5 * fps))
                        let kstep = max(1, Int(fps) / 10)
                        while k <= w2 { after = max(after, nearRim(k)); k += kstep }
                        var action = "stay"
                        if after > before {
                            action = "roll"
                        } else {
                            for q in offp {
                                if holder[w2] == q || !D.pos[fc][q][0].isFinite || !D.pos[w2][q][0].isFinite { continue }
                                if dist(D.pos[fc][q], spot) <= 5.0, dist(D.pos[w2][q], rim) - dist(D.pos[fc][q], rim) >= 4.0,
                                   dist(D.pos[w2][q], rim) >= 17.0 { action = "pop" }
                            }
                        }
                        detail["screener_action"] = action
                        detail["passed_to_screener"] = holder[fc...w2].contains(S)
                    } else {
                        typ = "off_ball_screen"
                        let u0 = D.pos[w0][U], u2 = D.pos[w2][U]
                        var kind = "screen"
                        if u0[0].isFinite, u2[0].isFinite {
                            let gr = dist(u0, rim) - dist(u2, rim)
                            let baseX = rim.0 < spec.length / 2 ? 0.0 : spec.length
                            let up = abs(u2[0] - baseX) - abs(u0[0] - baseX)
                            let lat = abs(u2[1] - u0[1])
                            let hf = holder[fc]
                            var awayBall = false
                            if hf >= 0, D.pos[fc][hf][0].isFinite { awayBall = dist(u2, D.pos[fc][hf]) > dist(u0, D.pos[fc][hf]) + 3 }
                            if gr >= 5 { kind = "back_screen" }
                            else if awayBall, lat >= 4 { kind = "flare_screen" }
                            else if up >= 6 { kind = "down_screen" }
                            else if lat >= 8 { kind = "cross_screen" }
                        }
                        detail["kind"] = kind
                        detail["user_received_pass"] = holder[fc...w2].contains(U)
                    }
                    let sp = D.pos[fc][S]
                    out.append(SVEvent(typ, D.T[fc], fc, S, U, ot, x: sp[0], y: sp[1], detail: detail))
                }
            }
        }
        return out
    }
}
