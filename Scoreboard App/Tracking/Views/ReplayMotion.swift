import Foundation

/// Smooth court replay (same model as the website's motion.js).
/// The report stores everyone's position about 5 times a second. This turns that into smooth
/// movement at any frame rate:
///  • players only shuffling in place stay perfectly still until they commit to a move
///  • movement between stored positions eases in and out (no straight-line snapping)
///  • player dots never overlap (they push apart smoothly, like bodies)
///  • the ball flies along passes, shot arcs and rebounds, and dribbles with whoever has it
///  • because the whole game is known, each player's next few seconds can be drawn as a path
/// The stored positions are never changed; this only shapes how they are drawn.
nonisolated final class ReplayMotion: @unchecked Sendable {
    struct Config {
        var hz = 30.0
        var holdFt = 1.6, commitFt = 3.0, commitS = 0.45
        var settleS = 0.6, settleFtS = 2.2
        var smoothS = 0.18
        var radiusFt = 1.15, gapFt = 0.15
        var maxGapS = 1.6
    }

    struct Ball {
        var x: Double, y: Double, z: Double
        var flying: Bool
        var holder: Int?
    }

    private struct Sample { var t: Double, x: Double, y: Double }
    private struct Spline { var T: [Double]; var X: [Double]; var MX: [Double]; var Y: [Double]; var MY: [Double] }
    private struct Flight { var t0: Double, t1: Double; var from: Int?; var to: Int?; var fromXY: (Double, Double)?; var toXY: (Double, Double)?; var kind: String }

    let config: Config
    let t0: Double, t1: Double
    var radius: Double { config.radiusFt }
    private var splines: [Int: Spline] = [:]
    private var dense: [[(key: Int, x: Double, y: Double)]] = []
    private var denseIndex: [[Int: Int]] = []
    private var flights: [Flight] = []
    private let frames: [ReplayFrame]
    private var footTracks: [Int: [(t: Double, o: [Double])]] = [:]
    private let events: [ReportEvent]
    /// Each player's track after still-hold: equal neighbours = standing, anything else = moving.
    private var held: [Int: [Sample]] = [:]
    /// Every player's moves (cuts, dribbles, screens) by player key, in time order.
    private(set) var moves: [Int: [Move]] = [:]
    /// Passes, handoffs and shots, in time order.
    private(set) var ballMoves: [Move] = []
    private let court: CourtGeometry

    init?(report: GameReport, config: Config = Config()) {
        self.config = config
        frames = report.replay?.frames ?? []
        events = report.events.sorted { $0.t < $1.t }
        court = report.court
        guard let first = frames.first, let last = frames.last else { return nil }
        t0 = first.t
        t1 = last.t
        var tracks: [Int: [Sample]] = [:]
        for f in frames { for r in f.p where r.count >= 3 { tracks[Int(r[0]), default: []].append(Sample(t: f.t, x: r[1], y: r[2])) } }
        for (k, s) in tracks {
            let h = holdStill(s)
            held[k] = h
            splines[k] = Self.spline(smooth(h))
        }
        // feet (from the pose model), stored relative to the player's own spot so they stay
        // attached to the smoothed dot
        for f in frames {
            guard let feet = f.f else { continue }
            for r in f.p where r.count >= 3 {
                guard let v = feet[String(Int(r[0]))], v.count == 4 else { continue }
                let o = [v[0] - r[1], v[1] - r[2], v[2] - r[1], v[3] - r[2]]
                guard o.allSatisfy({ abs($0) < 3 }) else { continue }      // bad reading
                footTracks[Int(r[0]), default: []].append((f.t, o))
            }
        }
        buildDense()
        buildFlights(report)
        buildMoves()
    }

    // MARK: still-hold, smoothing, spline

    private func holdStill(_ s: [Sample]) -> [Sample] {
        guard s.count >= 2 else { return s }
        let C = config
        var out: [Sample] = []
        var anchor = (s[0].x, s[0].y), resting = true
        var outsideSince: Double?, slowSince: Double?
        var slow: [Sample] = []
        for i in 0..<s.count {
            let p = s[i], d = hypot(p.x - anchor.0, p.y - anchor.1)
            if resting {
                if d < C.holdFt { out.append(Sample(t: p.t, x: anchor.0, y: anchor.1)); outsideSince = nil; continue }
                if outsideSince == nil { outsideSince = p.t }
                if d >= C.commitFt || p.t - outsideSince! >= C.commitS {
                    resting = false; slowSince = nil; slow = []
                    out.append(p)
                } else { out.append(Sample(t: p.t, x: anchor.0, y: anchor.1)) }
                continue
            }
            let q = s[i - 1], dt = max(1e-3, p.t - q.t), v = hypot(p.x - q.x, p.y - q.y) / dt
            if v < C.settleFtS {
                if slowSince == nil { slowSince = p.t }
                slow.append(p)
                if p.t - slowSince! >= C.settleS {
                    let mx = slow.map(\.x).reduce(0, +) / Double(slow.count), my = slow.map(\.y).reduce(0, +) / Double(slow.count)
                    anchor = (mx, my); resting = true; outsideSince = nil
                    out.append(Sample(t: p.t, x: mx, y: my)); continue
                }
            } else { slowSince = nil; slow = [] }
            out.append(p)
        }
        return out
    }

    private func smooth(_ s: [Sample]) -> [Sample] {
        guard s.count >= 3 else { return s }
        let tau = config.smoothS
        func pass(_ arr: [Sample]) -> [Sample] {
            var r = [arr[0]]
            for i in 1..<arr.count {
                let p = arr[i], q = r[i - 1], a = 1 - exp(-abs(p.t - q.t) / tau)
                let still = arr[i].x == arr[i - 1].x && arr[i].y == arr[i - 1].y
                r.append(still ? p : Sample(t: p.t, x: q.x + (p.x - q.x) * a, y: q.y + (p.y - q.y) * a))
            }
            return r
        }
        return pass(Array(pass(s).reversed())).reversed()
    }

    /// Monotone cubic (Fritsch–Carlson): eases between points, never overshoots.
    private static func spline(_ s: [Sample]) -> Spline {
        let n = s.count, T = s.map(\.t)
        func tangents(_ v: [Double]) -> [Double] {
            var m = [Double](repeating: 0, count: n)
            guard n > 2 else { return m }
            var d: [Double] = []
            for i in 0..<(n - 1) { d.append((v[i + 1] - v[i]) / max(1e-6, T[i + 1] - T[i])) }
            for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i]) }
            return m
        }
        let X = s.map(\.x), Y = s.map(\.y)
        return Spline(T: T, X: X, MX: tangents(X), Y: Y, MY: tangents(Y))
    }

    private func eval(_ sp: Spline, _ t: Double) -> (Double, Double)? {
        let T = sp.T, n = T.count
        guard n > 0, t >= T[0] - 0.05, t <= T[n - 1] + 0.05 else { return nil }
        if n == 1 { return (sp.X[0], sp.Y[0]) }
        var lo = 0, hi = n - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if T[mid] <= t { lo = mid } else { hi = mid } }
        let h = T[hi] - T[lo]
        if h > config.maxGapS { return nil }
        let u = min(1, max(0, (t - T[lo]) / (h == 0 ? 1 : h))), u2 = u * u, u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1, h10 = u3 - 2 * u2 + u, h01 = -2 * u3 + 3 * u2, h11 = u3 - u2
        func f(_ v: [Double], _ m: [Double]) -> Double { h00 * v[lo] + h10 * h * m[lo] + h01 * v[hi] + h11 * h * m[hi] }
        return (f(sp.X, sp.MX), f(sp.Y, sp.MY))
    }

    // MARK: collision-free dense frames

    /// Runs forward in time: each dot follows its real position but carries a small "body"
    /// offset that relaxes to zero; pushes go along the direction between the two dots in the
    /// previous frame, so they slide around each other instead of flipping sides.
    private func buildDense() {
        let C = config, minD = 2 * C.radiusFt + C.gapFt, dt = 1 / C.hz, decay = exp(-dt / 0.35)
        let keys = splines.keys.sorted()
        var prevOff: [Int: (Double, Double)] = [:], prevPos: [Int: (Double, Double)] = [:]
        var t = t0
        while t <= t1 + 1e-6 {
            var P: [(key: Int, x: Double, y: Double)] = []
            for k in keys { if let q = eval(splines[k]!, t) { P.append((k, q.0, q.1)) } }
            var pos = P.map { r -> (Double, Double) in let o = prevOff[r.key] ?? (0, 0); return (r.x + o.0 * decay, r.y + o.1 * decay) }
            for _ in 0..<8 {
                var moved = false
                for i in 0..<pos.count {
                    for j in (i + 1)..<max(i + 1, pos.count) {
                        let dx = pos[j].0 - pos[i].0, dy = pos[j].1 - pos[i].1, d = hypot(dx, dy)
                        if d >= minD { continue }
                        var ux: Double, uy: Double
                        if let a = prevPos[P[i].key], let b = prevPos[P[j].key], hypot(b.0 - a.0, b.1 - a.1) > 1e-3 {
                            let pd = hypot(b.0 - a.0, b.1 - a.1); ux = (b.0 - a.0) / pd; uy = (b.1 - a.1) / pd
                        } else if d > 1e-4 { ux = dx / d; uy = dy / d } else { ux = P[i].key < P[j].key ? 1 : -1; uy = 0 }
                        let along = dx * ux + dy * uy, need = (minD - max(along, -minD)) / 2
                        if need <= 0 { continue }
                        pos[i].0 -= ux * need; pos[i].1 -= uy * need; pos[j].0 += ux * need; pos[j].1 += uy * need
                        moved = true
                    }
                }
                if !moved { break }
            }
            var off: [Int: (Double, Double)] = [:], pp: [Int: (Double, Double)] = [:], idx: [Int: Int] = [:]
            var row: [(key: Int, x: Double, y: Double)] = []
            for (i, r) in P.enumerated() {
                off[r.key] = (pos[i].0 - r.x, pos[i].1 - r.y); pp[r.key] = pos[i]
                idx[r.key] = row.count; row.append((r.key, pos[i].0, pos[i].1))
            }
            dense.append(row); denseIndex.append(idx)
            prevOff = off; prevPos = pp
            t += dt
        }
    }

    /// Everyone's position at time t, with no overlaps.
    func frame(at t: Double) -> [(key: Int, x: Double, y: Double)] {
        guard dense.count > 1 else { return dense.first ?? [] }
        let f = (t - t0) * config.hz
        let i = min(dense.count - 2, max(0, Int(f.rounded(.down)))), u = min(1, max(0, f - Double(i)))
        let a = dense[i], bi = denseIndex[i + 1], b = dense[i + 1]
        return a.map { r in
            guard let j = bi[r.key] else { return r }
            return (r.key, r.x + (b[j].x - r.x) * u, r.y + (b[j].y - r.y) * u)
        }
    }

    func position(_ key: Int, at t: Double) -> (Double, Double)? {
        let i = min(dense.count - 1, max(0, Int(((t - t0) * config.hz).rounded())))
        if i < dense.count, let j = denseIndex[i][key] { return (dense[i][j].x, dense[i][j].y) }
        if let sp = splines[key] { return eval(sp, t) }
        return nil
    }

    /// Where a player's two feet are at time t (court ft), around their drawn spot `at`.
    /// Nil when the pose model didn't see their ankles close to this moment.
    func feet(_ key: Int, at t: Double, around c: (Double, Double)) -> (left: (Double, Double), right: (Double, Double))? {
        guard let tr = footTracks[key], !tr.isEmpty else { return nil }
        var lo = 0, hi = tr.count - 1
        while lo < hi { let m = (lo + hi) / 2; if tr[m].t < t { lo = m + 1 } else { hi = m } }
        let b = tr[lo], a = lo > 0 ? tr[lo - 1] : b
        let o: [Double]
        if a.t <= t && t <= b.t && b.t - a.t < 0.8 {
            let u = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
            let e = u * u * (3 - 2 * u)                                   // ease, like the dots
            o = (0..<4).map { a.o[$0] + (b.o[$0] - a.o[$0]) * e }
        } else if abs(b.t - t) < 0.4 { o = b.o }
        else if abs(a.t - t) < 0.4 { o = a.o }
        else { return nil }
        return ((c.0 + o[0], c.1 + o[1]), (c.0 + o[2], c.1 + o[3]))
    }

    /// The path a player takes over the next `seconds` (only when they really go somewhere).
    func future(_ key: Int, at t: Double, seconds: Double = 2.5, minFt: Double = 3) -> [(Double, Double)]? {
        var pts: [(Double, Double)] = []
        var s = 0.0
        while s <= seconds + 1e-6 { guard let q = position(key, at: min(t1, t + s)) else { break }; pts.append(q); s += 0.1 }
        guard pts.count >= 3 else { return nil }
        var len = 0.0
        for i in 1..<pts.count { len += hypot(pts[i].0 - pts[i - 1].0, pts[i].1 - pts[i - 1].1) }
        if len < minFt { return nil }
        while pts.count > 2, hypot(pts[pts.count - 1].0 - pts[pts.count - 2].0, pts[pts.count - 1].1 - pts[pts.count - 2].1) < 0.05 { pts.removeLast() }
        return pts
    }

    /// Next pass or shot coming up soon (to draw the ball's path ahead).
    func nextBallMove(at t: Double, within: Double = 2) -> ReportEvent? {
        events.first { $0.t >= t && $0.t - t <= within && ["pass", "handoff", "shot"].contains($0.type) }
    }

    // MARK: ball

    /// The rim a shot goes at.
    private func rimXY(_ e: ReportEvent) -> (Double, Double) {
        let L = court.length, rimX = court.rimFromBaseline
        let x: Double
        switch e.basket { case 1: x = L - rimX; case 0: x = rimX; default: x = (e.x ?? 0) > L / 2 ? L - rimX : rimX }
        return (x, court.width / 2)
    }

    private func buildFlights(_ report: GameReport) {
        for e in events {
            if e.type == "pass" || e.type == "handoff", let te = e.tEnd, let o = e.otherKey {
                flights.append(Flight(t0: e.t, t1: max(e.t + 0.25, te), from: e.playerKey, to: o, fromXY: nil, toXY: nil, kind: e.type))
            }
            if e.type == "shot" {
                flights.append(Flight(t0: e.t, t1: max(e.t + 0.6, e.tEnd ?? e.t + 1.1), from: e.playerKey, to: nil, fromXY: nil, toXY: rimXY(e), kind: "shot"))
            }
        }
        for e in events where e.type == "rebound" {
            if let shot = flights.last(where: { $0.kind == "shot" && $0.t1 <= e.t + 0.1 }), e.t - shot.t1 < 4 {
                flights.append(Flight(t0: shot.t1, t1: max(shot.t1 + 0.3, e.t), from: nil, to: e.playerKey, fromXY: shot.toXY, toXY: nil, kind: "rebound"))
            }
        }
        flights.sort { $0.t0 < $1.t0 }
    }

    /// The last stored frame at or before t (binary search).
    private func frameIndex(at t: Double) -> Int? {
        guard !frames.isEmpty else { return nil }
        var lo = 0, hi = frames.count
        while lo < hi { let m = (lo + hi) / 2; if frames[m].t > t { hi = m } else { lo = m + 1 } }
        return max(0, lo - 1)
    }

    private func holder(at t: Double) -> Int? {
        frameIndex(at: t).flatMap { frames[$0].h }
    }

    /// Team on offence at t (0 or 1), nil when unknown.
    func offense(at t: Double) -> Int? {
        guard let i = frameIndex(at: t), let o = frames[i].o, o == 0 || o == 1 else { return nil }
        return o
    }

    func ball(at t: Double) -> Ball? {
        if let fl = flights.first(where: { t >= $0.t0 && t <= $0.t1 }) {
            let src = fl.fromXY ?? fl.from.flatMap { position($0, at: fl.t0) }
            let dst = fl.toXY ?? fl.to.flatMap { position($0, at: t) ?? position($0, at: fl.t1) }
            if let src, let dst {
                let u = (t - fl.t0) / (fl.t1 - fl.t0)
                let e = fl.kind == "shot" ? u : (u < 0.5 ? 2 * u * u : 1 - pow(-2 * u + 2, 2) / 2)
                let lift = fl.kind == "shot" ? sin(.pi * u) : fl.kind == "rebound" ? 0.4 * sin(.pi * u) : 0
                return Ball(x: src.0 + (dst.0 - src.0) * e, y: src.1 + (dst.1 - src.1) * e, z: lift, flying: true, holder: nil)
            }
        }
        if let h = holder(at: t), let p = position(h, at: t) {
            let dribble = abs(sin(t * .pi * 2.2))
            return Ball(x: p.0 + 0.55, y: p.1 + 0.55, z: 0.12 * dribble, flying: false, holder: h)
        }
        if let last = flights.last(where: { $0.t1 < t && $0.kind == "shot" }), t - last.t1 < 1.5, let xy = last.toXY {
            return Ball(x: xy.0, y: xy.1, z: 0, flying: false, holder: nil)
        }
        return nil
    }

    // MARK: moves (drawn like the Play Creator's actions)

    /// One move: from where a player starts going to the spot they stop on (or one leg of it,
    /// split at a sharp corner). Ball moves are passes, handoffs and shots.
    struct Move: Sendable, Identifiable {
        enum Kind: Sendable { case cut, dribble, screen, pass, handoff, shot }
        let id: Int
        /// Who does it (the passer or shooter for ball moves).
        let key: Int
        let kind: Kind
        let t0: Double, t1: Double
        /// The line to draw in court feet: a smooth curve whose last point is the exact stop.
        let path: [CGPoint]
        /// How far along the move the player is, by time: (time, fraction of the distance).
        let pace: [(t: Double, f: Double)]
        var made = true
        /// The receiver of a pass or handoff.
        var to: Int?

        /// 0 before the move, 1 after it; in between, how much of the line is already run.
        func progress(at t: Double) -> Double {
            guard t > t0 else { return 0 }
            guard t < t1, let last = pace.last else { return 1 }
            if t >= last.t { return 1 }
            var lo = 0, hi = pace.count - 1
            while hi - lo > 1 { let m = (lo + hi) / 2; if pace[m].t <= t { lo = m } else { hi = m } }
            let a = pace[lo], b = pace[hi], u = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
            return a.f + (b.f - a.f) * u
        }
    }

    /// The moves to show for one player around time t, like the Play Creator's window:
    /// the ones just done (newest first), the one running now and the next ones coming up.
    struct Window {
        var past: [Move] = []
        var running: [Move] = []
        var future: [Move] = []
    }

    func window(_ list: [Move], at t: Double, past: Int, future: Int, memory: Double, horizon: Double) -> Window {
        var w = Window()
        // first move that has not finished yet
        var lo = 0, hi = list.count
        while lo < hi { let m = (lo + hi) / 2; if list[m].t1 <= t { lo = m + 1 } else { hi = m } }
        var i = lo - 1
        while i >= 0, w.past.count < past, t - list[i].t1 <= memory { w.past.append(list[i]); i -= 1 }
        var j = lo
        while j < list.count, list[j].t0 <= t { w.running.append(list[j]); j += 1 }
        while j < list.count, w.future.count < future, list[j].t0 - t <= horizon { w.future.append(list[j]); j += 1 }
        return w
    }

    private struct TP { var t: Double, x: Double, y: Double }

    private func buildMoves() {
        var nextId = 0
        let screens = events.filter { $0.type == "ball_screen" || $0.type == "off_ball_screen" }
        for k in held.keys.sorted() {
            guard let s = held[k], s.count >= 2 else { continue }
            var list: [Move] = []
            func moving(_ i: Int) -> Bool {
                (s[i].x != s[i - 1].x || s[i].y != s[i - 1].y) && s[i].t - s[i - 1].t <= config.maxGapS
            }
            var i = 1
            while i < s.count {
                guard moving(i) else { i += 1; continue }
                let a = i - 1
                var b = i
                while b + 1 < s.count, moving(b + 1) { b += 1 }
                i = b + 1
                // the drawn dot, every 0.1 s, from the last standing spot to the new one
                var raw: [TP] = []
                var tt = s[a].t
                while tt < s[b].t { if let q = position(k, at: tt) { raw.append(TP(t: tt, x: q.0, y: q.1)) }; tt += 0.1 }
                if let q = position(k, at: s[b].t) { raw.append(TP(t: s[b].t, x: q.0, y: q.1)) }
                raw = Self.trimStill(raw)
                guard raw.count >= 3 else { continue }
                for leg in Self.splitAtCorners(raw) {
                    let len = Self.length(leg)
                    guard len >= 3 else { continue }
                    let t0 = leg[0].t, t1 = leg[leg.count - 1].t
                    var kind = Move.Kind.cut
                    let carried = leg.filter { holder(at: $0.t) == k }.count
                    if Double(carried) >= 0.5 * Double(leg.count) { kind = .dribble }
                    let end = leg[leg.count - 1]
                    if kind == .cut, screens.contains(where: { e in
                        e.playerKey == k && e.t >= t0 - 0.5 && e.t <= t1 + 1.5 &&
                            (position(k, at: e.t).map { hypot($0.0 - end.x, $0.1 - end.y) < 6 } ?? false)
                    }) { kind = .screen }
                    var walked = 0.0, pace: [(t: Double, f: Double)] = [(t0, 0)]
                    for n in 1..<leg.count {
                        walked += hypot(leg[n].x - leg[n - 1].x, leg[n].y - leg[n - 1].y)
                        pace.append((leg[n].t, walked / len))
                    }
                    let corners = Self.simplify(leg.map { CGPoint(x: $0.x, y: $0.y) }, epsilon: 1.0)
                    list.append(Move(id: nextId, key: k, kind: kind, t0: t0, t1: t1,
                                     path: Self.smoothCorners(corners), pace: pace))
                    nextId += 1
                }
            }
            if !list.isEmpty { moves[k] = list }
        }
        // the ball: passes, handoffs and shots
        for e in events {
            guard let a = e.playerKey, let from = position(a, at: e.t) else { continue }
            let p0 = CGPoint(x: from.0, y: from.1)
            if e.type == "pass" || e.type == "handoff", let o = e.otherKey {
                let te = max(e.t + 0.25, e.tEnd ?? e.t + 0.6)
                guard let to = position(o, at: te) else { continue }
                let p1 = CGPoint(x: to.0, y: to.1)
                guard hypot(p1.x - p0.x, p1.y - p0.y) > 2 else { continue }
                var m = Move(id: nextId, key: a, kind: e.type == "pass" ? .pass : .handoff, t0: e.t, t1: te,
                             path: [p0, p1], pace: [(e.t, 0), (te, 1)])
                m.to = o
                ballMoves.append(m); nextId += 1
            } else if e.type == "shot" {
                let r = rimXY(e), te = max(e.t + 0.6, e.tEnd ?? e.t + 1.1)
                var m = Move(id: nextId, key: a, kind: .shot, t0: e.t, t1: te,
                             path: [p0, CGPoint(x: r.0, y: r.1)], pace: [(e.t, 0), (te, 1)])
                m.made = e.made
                ballMoves.append(m); nextId += 1
            }
        }
        ballMoves.sort { $0.t0 < $1.t0 }
    }

    private static func length(_ p: [TP]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Drops the standing still at either end, so a move starts when the player leaves
    /// and ends the moment they reach their spot (the last point is that spot).
    private static func trimStill(_ p: [TP], within: Double = 0.4) -> [TP] {
        guard p.count >= 3, let first = p.first, let last = p.last else { return p }
        var a = 0
        while a + 1 < p.count, hypot(p[a + 1].x - first.x, p[a + 1].y - first.y) < within { a += 1 }
        var b = p.count - 1
        while b - 1 > a, hypot(p[b - 1].x - last.x, p[b - 1].y - last.y) < within { b -= 1 }
        guard b > a else { return [] }
        var out = Array(p[a...b])
        out[0] = TP(t: p[a].t, x: first.x, y: first.y)
        out[out.count - 1] = TP(t: p[b].t, x: last.x, y: last.y)
        return out
    }

    /// Splits a run where the player changes direction sharply (a V cut, a curl into a
    /// screen), so each leg gets its own arrow like a drawn play.
    private static func splitAtCorners(_ p: [TP], turnDeg: Double = 60, minLeg: Double = 3) -> [[TP]] {
        let keep = rdp(p.map { CGPoint(x: $0.x, y: $0.y) }, epsilon: 1.2)
        var cuts: [Int] = []
        var last = 0
        if keep.count >= 3 {
            for n in 1..<(keep.count - 1) {
                let u = p[last], v = p[keep[n]], w = p[keep[n + 1]]
                let a1 = atan2(v.y - u.y, v.x - u.x), a2 = atan2(w.y - v.y, w.x - v.x)
                var turn = abs(a2 - a1) * 180 / .pi
                if turn > 180 { turn = 360 - turn }
                let leg1 = hypot(v.x - u.x, v.y - u.y), leg2 = hypot(w.x - v.x, w.y - v.y)
                if turn >= turnDeg, leg1 >= minLeg, leg2 >= minLeg { cuts.append(keep[n]); last = keep[n] }
            }
        }
        var out: [[TP]] = []
        var start = 0
        for c in cuts + [p.count - 1] where c > start { out.append(Array(p[start...c])); start = c }
        return out
    }

    /// Ramer-Douglas-Peucker: the indices of the points that keep the shape within `epsilon` ft.
    private static func rdp(_ p: [CGPoint], epsilon: Double) -> [Int] {
        guard p.count > 2 else { return Array(p.indices) }
        var keep = [Bool](repeating: false, count: p.count)
        keep[0] = true; keep[p.count - 1] = true
        var stack = [(0, p.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let ax = p[a].x, ay = p[a].y, dx = p[b].x - ax, dy = p[b].y - ay
            let len2 = dx * dx + dy * dy
            var best = -1.0, bi = a
            for n in (a + 1)..<b {
                let d: Double
                if len2 < 1e-9 { d = hypot(p[n].x - ax, p[n].y - ay) } else {
                    let u = min(1, max(0, ((p[n].x - ax) * dx + (p[n].y - ay) * dy) / len2))
                    d = hypot(p[n].x - (ax + dx * u), p[n].y - (ay + dy * u))
                }
                if d > best { best = d; bi = n }
            }
            if best > epsilon { keep[bi] = true; stack.append((a, bi)); stack.append((bi, b)) }
        }
        return keep.indices.filter { keep[$0] }
    }

    private static func simplify(_ p: [CGPoint], epsilon: Double) -> [CGPoint] {
        rdp(p, epsilon: epsilon).map { p[$0] }
    }

    /// Chaikin corner cutting: a few straight pieces become one smooth curve. The first and
    /// last points stay exactly where they are.
    private static func smoothCorners(_ p: [CGPoint], passes: Int = 3) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var pts = p
        for _ in 0..<passes {
            var out = [pts[0]]
            for n in 0..<(pts.count - 1) {
                let a = pts[n], b = pts[n + 1]
                let q = CGPoint(x: 0.75 * a.x + 0.25 * b.x, y: 0.75 * a.y + 0.25 * b.y)
                let r = CGPoint(x: 0.25 * a.x + 0.75 * b.x, y: 0.25 * a.y + 0.75 * b.y)
                if n > 0 { out.append(q) }
                if n < pts.count - 2 { out.append(r) }
            }
            out.append(pts[pts.count - 1])
            pts = out
        }
        return pts
    }
}
