import Foundation

// Coaching "mistake" flags: spacing, cutting and defensive position (mistakes.py).
// Mirrors the Python line by line so the iPad and the server flag the same things.
// Each flag is one SVEvent("mistake") per occurrence with
// detail = ["category": spacing|cutting|defense, "kind": ..., "seconds": ..., "note": ...].

/// Thresholds (config.py MistakeConfig). Feet / seconds.
nonisolated struct SVMistakeConfig: Sendable {
    var enabled = true
    var gapS = 0.3                 // a flicker shorter than this doesn't break a run
    var ftExcludeS = 5.0           // ignore this long before a free throw
    var actionBeforeS = 2.5        // a screen / hand-off excuses its two players from this long before ...
    var actionAfterS = 1.5         // ... until this long after it
    var exchangeFt = 6.0           // ball changing hands between teammates this close = a hand-off action
    // spacing
    var bunchedFt = 8.0
    var bunchedMinS = 1.5
    var crowdFt = 9.0
    var crowdMinS = 1.5
    var emptySideMarginFt = 3.0
    var emptySideMinS = 2.5
    // cutting
    var stillSpeed = 1.5
    var stillMinS = 4.0
    var spotUpMarginFt = 2.0
    var cutSlowSpeed = 12.0
    var cutTrafficFt = 5.0
    var cutSettleS = 0.5
    // defense
    var rimRangeFt = 25.0
    var nearBallFt = 10.0
    var betweenMaxAngleDeg = 50.0
    var betweenMinGapFt = 1.5
    var notBetweenMinS = 1.0
    var helpSideFt = 6.0
    var helpMinBallDistFt = 20.0
    var helpMinSagFt = 5.0
    var noHelpMinS = 1.5
    var closeoutCatchS = 1.5
    var closeoutFt = 6.0
    var closeoutMinShotFt = 15.0
}

nonisolated extension SVConfig {
    /// Mistake thresholds (defaults = the server's). To make them tunable on device, add a
    /// stored `var mistakes = SVMistakeConfig()` to SVConfig and delete this property.
    var mistakes: SVMistakeConfig { SVMistakeConfig() }
}

/// (a, b) player pair, ordered like a Python tuple.
nonisolated struct SVPairKey: Hashable, Comparable, Sendable {
    let a: Int, b: Int
    static func < (l: SVPairKey, r: SVPairKey) -> Bool { (l.a, l.b) < (r.a, r.b) }
}

nonisolated enum SVMistakes {
    static let category: [String: String] = [
        "bunched": "spacing", "crowding_ball": "spacing", "empty_side": "spacing",
        "standing_still": "cutting", "slow_cut": "cutting", "cut_into_traffic": "cutting",
        "not_between": "defense", "no_help": "defense", "late_closeout": "defense"]
    static let statOfCategory = ["spacing": "spacing_mistakes", "cutting": "cut_mistakes", "defense": "defense_mistakes"]

    /// Fill False gaps of at most maxGap frames that sit between two True runs.
    static func bridge(_ m: [Bool], _ maxGap: Int) -> [Bool] {
        var out = m
        if maxGap <= 0 { return out }
        var prevEnd = -1
        for (s, e) in SVMath.runs(m) {
            if prevEnd >= 0, s - prevEnd <= maxGap { for f in prevEnd..<s { out[f] = true } }
            prevEnd = e
        }
        return out
    }

    /// At / behind the 3-pt line (minus margin).
    static func beyondArc(_ spec: SVCourt, _ x: Double, _ y: Double, _ rimIndex: Int, _ margin: Double) -> Bool {
        let r = spec.rims[rimIndex]
        let dxBase = rimIndex == 0 ? x : spec.length - x
        if dxBase <= spec.cornerThreeLength { return abs(y - r.1) >= spec.threeCorner - margin }
        return hypot(x - r.0, y - r.1) >= spec.threeRadius - margin
    }

    static func segDist(_ p: [Double], _ a: [Double], _ b: (Double, Double)) -> Double {
        let vx = b.0 - a[0], vy = b.1 - a[1]
        let L2 = vx * vx + vy * vy
        let u = L2 <= 1e-9 ? 0.0 : max(0.0, min(1.0, ((p[0] - a[0]) * vx + (p[1] - a[1]) * vy) / L2))
        return hypot(p[0] - (a[0] + u * vx), p[1] - (a[1] + u * vy))
    }

    private static func f0(_ v: Double) -> String { String(format: "%.0f", v) }
    private static func f1(_ v: Double) -> String { String(format: "%.1f", v) }

    static func detect(_ D: SVDense, holder: [Int], shots: [SVShot], segs: [SVSegment], offense: [Int], settled: [Bool],
                       match: [[Int]], events: [SVEvent], calib: SVCalibration, cfg: SVConfig) -> [SVEvent] {
        let mc = cfg.mistakes
        if !mc.enabled || D.F == 0 { return [] }
        let fps = cfg.processFPS
        let F = D.F, P = D.P
        let T = D.T
        let teams = D.players.map(\.team)
        let spec = calib.spec
        let cy = spec.width / 2
        let pos = D.pos
        let spd = D.speed()
        let gap = max(0, Int(mc.gapS * fps))
        func pres(_ f: Int, _ p: Int) -> Bool { pos[f][p][0].isFinite }
        func dist(_ a: [Double], _ b: [Double]) -> Double { hypot(a[0] - b[0], a[1] - b[1]) }
        func dist(_ a: [Double], _ b: (Double, Double)) -> Double { hypot(a[0] - b.0, a[1] - b.1) }
        func label(_ p: Int) -> String { D.players[p].label }

        // live half-court: settled, the defense doesn't have it, not lining up for free throws
        var live = (0..<F).map { f in settled[f] && (holder[f] < 0 || teams[holder[f]] == offense[f]) }
        for s in shots where s.kind == "FT" {
            let a = max(0, s.fRelease - Int(mc.ftExcludeS * fps)), b = min(F, s.fEnd + 1)
            if a < b { for f in a..<b { live[f] = false } }
        }
        // attacked rim per frame: nearest to the offense's mean x
        var rimIdx = [Int](repeating: 0, count: F)
        for f in 0..<F where live[f] {
            let xs = (0..<P).filter { teams[$0] == offense[f] && pres(f, $0) }.map { pos[f][$0][0] }
            if !xs.isEmpty { rimIdx[f] = spec.nearestRim(xs.reduce(0, +) / Double(xs.count)) }
        }
        // screens / hand-offs excuse both players around the action
        var busy = Array(repeating: Array(repeating: false, count: P), count: F)
        var pairWin: [SVPairKey: [(Int, Int)]] = [:]
        var acts: [(Int, Int, Int)] = events.filter {
            ["ball_screen", "off_ball_screen", "handoff"].contains($0.type) && $0.player >= 0 && $0.other >= 0
        }.map { ($0.player, $0.other, $0.f) }
        if segs.count >= 2 {
            for i in 1..<segs.count {
                let A = segs[i - 1], B = segs[i]
                let a = A.holder, b = B.holder
                if a != b, teams[a] == teams[b], teams[a] == 0 || teams[a] == 1, T[B.f0] - T[A.f1] < 0.6,
                   pres(A.f1, a), pres(B.f0, b), dist(pos[A.f1][a], pos[B.f0][b]) <= mc.exchangeFt {
                    acts.append((a, b, A.f1))
                }
            }
        }
        for (a, b, fa) in acts {
            let w0 = max(0, fa - Int(mc.actionBeforeS * fps)), w1 = min(F - 1, fa + Int(mc.actionAfterS * fps))
            if w0 <= w1 { for f in w0...w1 { busy[f][a] = true; busy[f][b] = true } }
            pairWin[SVPairKey(a: min(a, b), b: max(a, b)), default: []].append((w0, w1))
        }
        func pairBusy(_ a: Int, _ b: Int, _ f: Int) -> Bool {
            (pairWin[SVPairKey(a: min(a, b), b: max(a, b))] ?? []).contains { $0.0 <= f && f <= $0.1 }
        }

        var out: [SVEvent] = []
        func emit(_ kind: String, _ s: Int, _ e: Int, _ player: Int, _ other: Int, _ team: Int, _ xy: [Double]?,
                  _ extra: [String: Any], _ note: String) {
            let dur = T[e - 1] - T[s]
            var detail: [String: Any] = ["category": category[kind]!, "kind": kind, "seconds": SVMath.round(dur, 1)]
            for (k, v) in extra { detail[k] = v }
            detail["note"] = note
            out.append(SVEvent("mistake", T[s], s, player, other, team, tEnd: T[e - 1], x: xy?[0], y: xy?[1], detail: detail))
        }
        func runList(_ mask: [Bool], _ minS: Double) -> [(Int, Int)] {
            SVMath.runs(bridge(mask, gap)).filter { T[$0.1 - 1] - T[$0.0] >= minS }
        }
        func minFinite(_ v: ArraySlice<Double>) -> Double { v.filter { $0.isFinite }.min() ?? .nan }

        // per-frame masks
        var bunch: [SVPairKey: [Double]] = [:]        // (a, b) -> distance (nan = not bunched)
        var crowd: [Int: [Double]] = [:]
        var crowdH: [Int: [Int]] = [:]
        var side: [Int: [Bool]] = [1: [Bool](repeating: false, count: F), -1: [Bool](repeating: false, count: F)]
        var still: [Int: [Bool]] = [:]
        var nb: [SVPairKey: [Double]] = [:]           // (defender, man) -> angle off the man->rim line
        var nh: [SVPairKey: [Double]] = [:]           // (defender, man) -> distance to his man
        let nanRow = [Double](repeating: .nan, count: F)
        let cosMax = cos(mc.betweenMaxAngleDeg * Double.pi / 180)
        for f in 0..<F where live[f] {
            let ot = offense[f], h = holder[f]
            let offp = (0..<P).filter { teams[$0] == ot && pres(f, $0) }
            let offb = offp.filter { $0 != h }
            let rim = spec.rims[rimIdx[f]]
            let hb = h >= 0 && pres(f, h)
            for i in 0..<offb.count {
                for j in (i + 1)..<max(i + 1, offb.count) {
                    let a = offb[i], b = offb[j]
                    let d = dist(pos[f][a], pos[f][b])
                    if d < mc.bunchedFt, !pairBusy(a, b, f) { bunch[SVPairKey(a: a, b: b), default: nanRow][f] = d }
                }
            }
            if hb {
                let B = pos[f][h]
                for q in offb {
                    let d = dist(pos[f][q], B)
                    if d < mc.crowdFt, !busy[f][q] {
                        crowd[q, default: nanRow][f] = d
                        crowdH[q, default: [Int](repeating: -1, count: F)][f] = h
                    }
                }
                if offb.count >= 4 {
                    for sg in [1.0, -1.0] {
                        if offb.allSatisfy({ (pos[f][$0][1] - cy) * sg >= mc.emptySideMarginFt }), (B[1] - cy) * sg >= -2.0 {
                            side[Int(sg)]![f] = true
                        }
                    }
                }
            }
            for p in offb {
                if busy[f][p] || !(spd[f][p] < mc.stillSpeed) { continue }
                if beyondArc(spec, pos[f][p][0], pos[f][p][1], rimIdx[f], mc.spotUpMarginFt) { continue }
                still[p, default: [Bool](repeating: false, count: F)][f] = true
            }
            if !hb { continue }
            let B = pos[f][h]
            let by = B[1] - cy
            for o in offp {
                let d = match[f][o]
                if d < 0 || !pres(f, d) || busy[f][o] { continue }
                let M = pos[f][o], Dp = pos[f][d]
                let dm = dist(M, rim)
                if dm > mc.rimRangeFt || dm < 1e-6 { continue }
                if o == h || dist(M, B) <= mc.nearBallFt {
                    let g = dist(Dp, M)
                    if g >= mc.betweenMinGapFt {
                        let c = ((Dp[0] - M[0]) * (rim.0 - M[0]) + (Dp[1] - M[1]) * (rim.1 - M[1])) / (g * dm)
                        if c < cosMax {
                            nb[SVPairKey(a: d, b: o), default: nanRow][f] = acos(max(-1.0, min(1.0, c))) * 180 / Double.pi
                        }
                    }
                } else if o != h {
                    let my = M[1] - cy
                    if by * my < 0, abs(by) >= mc.helpSideFt, abs(my) >= mc.helpSideFt, dist(M, B) >= mc.helpMinBallDistFt {
                        let sag = abs(my) - abs(Dp[1] - cy)
                        if sag < mc.helpMinSagFt { nh[SVPairKey(a: d, b: o), default: nanRow][f] = dist(Dp, M) }
                    }
                }
            }
        }

        // spacing
        for k in bunch.keys.sorted() {
            let dd = bunch[k]!
            let a = k.a, b = k.b
            for (s, e) in runList(dd.map { $0.isFinite }, mc.bunchedMinS) {
                let kf = max(0, s - Int(1.0 * fps))
                func moved(_ p: Int) -> Double { let m = dist(pos[kf][p], pos[s][p]); return m.isFinite ? m : 0 }
                let (pl, ot) = moved(a) >= moved(b) ? (a, b) : (b, a)
                let dmin = minFinite(dd[s..<e])
                let dur = T[e - 1] - T[s]
                emit("bunched", s, e, pl, ot, offense[s], pos[s][pl], ["distance_ft": SVMath.round(dmin, 1)],
                     "\(label(pl)) and \(label(ot)) within \(f0(dmin)) ft for \(f1(dur)) s")
            }
        }
        for q in crowd.keys.sorted() {
            let dd = crowd[q]!
            for (s, e) in runList(dd.map { $0.isFinite }, mc.crowdMinS) {
                let h = crowdH[q]![s]
                let dmin = minFinite(dd[s..<e])
                let dur = T[e - 1] - T[s]
                emit("crowding_ball", s, e, q, h, offense[s], pos[s][q], ["distance_ft": SVMath.round(dmin, 1)],
                     "\(label(q)) within \(f0(dmin)) ft of the ball (\(label(h))) for \(f1(dur)) s")
            }
        }
        for sg in [1, -1] {
            for (s, e) in runList(side[sg]!, mc.emptySideMinS) {
                let ot = offense[s]
                let ps = (0..<P).filter { teams[$0] == ot && pres(s, $0) && $0 != holder[s] }
                let xy: [Double]? = ps.isEmpty ? nil : [ps.map { pos[s][$0][0] }.reduce(0, +) / Double(ps.count),
                                                        ps.map { pos[s][$0][1] }.reduce(0, +) / Double(ps.count)]
                let nm = sg > 0 ? "far" : "near"
                let dur = T[e - 1] - T[s]
                emit("empty_side", s, e, -1, -1, ot, xy, ["side": nm],
                     "Whole offense on the \(nm) side for \(f1(dur)) s - the other side is empty")
            }
        }
        // cutting
        for p in still.keys.sorted() {
            for (s, e) in runList(still[p]!, mc.stillMinS) {
                let r = spec.rims[rimIdx[s]]
                let dur = T[e - 1] - T[s]
                emit("standing_still", s, e, p, -1, offense[s], pos[s][p], ["rim_ft": SVMath.round(dist(pos[s][p], r), 1)],
                     "\(label(p)) stood still inside the arc for \(f1(dur)) s")
            }
        }
        let drives = events.filter { $0.type == "drive" }
        for c in events where c.type == "cut" {
            let p = c.player
            let fs = c.f
            let tEnd = c.tEnd ?? c.t
            var fe = fs
            while fe < F, T[fe] < tEnd { fe += 1 }
            fe = min(fe, F - 1)
            let sp = (c.detail["speed_ft_s"] as? Double) ?? 0.0
            if sp < mc.cutSlowSpeed {
                emit("slow_cut", fs, fe + 1, p, c.other, c.team, pos[fs][p], ["speed_ft_s": sp],
                     "\(label(p)) cut at \(f0(sp)) ft/s - cut harder")
            }
            let fz = min(F - 1, fe + Int(mc.cutSettleS * fps))
            let p1 = pos[fz][p]
            if !p1[0].isFinite { continue }
            var best = -1, bd = mc.cutTrafficFt
            for q in 0..<P {
                if q == p || teams[q] != teams[p] || q == holder[fz] || !pres(fs, q) { continue }
                var d1 = dist(p1, pos[fs][q])
                if pres(fz, q) { d1 = max(d1, dist(p1, pos[fz][q])) }
                if d1 < bd { best = q; bd = d1 }
            }
            var into = "teammate"
            if best < 0 {
                let h = holder[fz]
                if h >= 0, h != p, teams[h] == teams[p] {
                    for dv in drives where dv.player == h && dv.t <= tEnd && (dv.tEnd ?? dv.t) >= c.t && pres(dv.f, h) {
                        let r = spec.rims[spec.nearestRim(p1[0])]
                        let dl = segDist(p1, pos[dv.f][h], r)
                        if dl < mc.cutTrafficFt { best = h; bd = dl; into = "drive_lane"; break }
                    }
                }
            }
            if best >= 0 {
                let what = into == "teammate" ? "a teammate's spot" : "the driving lane"
                emit("cut_into_traffic", fs, fz + 1, p, best, c.team, p1, ["distance_ft": SVMath.round(bd, 1), "into": into],
                     "\(label(p)) cut into \(what) (\(label(best)), \(f0(bd)) ft)")
            }
        }
        // defense
        for k in nb.keys.sorted() {
            let aa = nb[k]!
            for (s, e) in runList(aa.map { $0.isFinite }, mc.notBetweenMinS) {
                let amax = aa[s..<e].filter { $0.isFinite }.max() ?? .nan
                let dur = T[e - 1] - T[s]
                emit("not_between", s, e, k.a, k.b, teams[k.a], pos[s][k.a], ["angle_deg": SVMath.round(amax, 1)],
                     "\(label(k.a)) not between \(label(k.b)) and the rim for \(f1(dur)) s")
            }
        }
        for k in nh.keys.sorted() {
            let dd = nh[k]!
            for (s, e) in runList(dd.map { $0.isFinite }, mc.noHelpMinS) {
                let g = minFinite(dd[s..<e])
                let dur = T[e - 1] - T[s]
                emit("no_help", s, e, k.a, k.b, teams[k.a], pos[s][k.a], ["distance_ft": SVMath.round(g, 1)],
                     "\(label(k.a)) stayed \(f0(g)) ft from \(label(k.b)) on the weak side for \(f1(dur)) s instead of helping")
            }
        }
        let catches = events.filter { ($0.type == "pass" || $0.type == "handoff") && $0.other >= 0 && $0.tEnd != nil }
        for s in shots {
            let sh = s.shooter
            if s.kind == "FT" || sh < 0 || !(teams[sh] == 0 || teams[sh] == 1) { continue }
            guard let c = catches.last(where: { $0.other == sh && 0 <= s.t - $0.tEnd! && s.t - $0.tEnd! <= mc.closeoutCatchS }) else { continue }
            let fr = s.fRelease
            if !pres(fr, sh) { continue }
            let S = pos[fr][sh]
            if dist(S, spec.rims[spec.nearestRim(S[0])]) < mc.closeoutMinShotFt { continue }
            var dn = Double.infinity, near = -1
            for q in 0..<P where teams[q] == 1 - teams[sh] && pres(fr, q) {
                let dq = dist(pos[fr][q], S)
                if dq < dn { dn = dq; near = q }
            }
            if near < 0 || dn <= mc.closeoutFt { continue }
            var fc = 0
            while fc < F, T[fc] < c.tEnd! { fc += 1 }
            fc = min(F - 1, fc)
            var d = match[fc][sh]
            if d < 0 { d = near }
            let xy: [Double]? = pres(fr, d) ? pos[fr][d] : nil
            let cts = SVMath.round(s.t - c.tEnd!, 2)
            out.append(SVEvent("mistake", s.t, fr, d, sh, teams[d], tEnd: nil, x: xy?[0], y: xy?[1], detail: [
                "category": "defense", "kind": "late_closeout", "seconds": cts,
                "distance_ft": SVMath.round(dn, 1), "catch_to_shot_s": cts,
                "note": "\(label(sh)) caught and shot with nobody within \(f0(dn)) ft (\(label(d)) late)"]))
        }
        out.sort { a, b in
            let ka = a.detail["kind"] as! String, kb = b.detail["kind"] as! String
            return (a.t, ka, a.player, a.other) < (b.t, kb, b.player, b.other)
        }
        return out
    }
}
