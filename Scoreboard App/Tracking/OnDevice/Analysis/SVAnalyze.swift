import Foundation

// GameLog -> players, possession, shots (analyze.py).

nonisolated final class SVPlayer {
    let pid: Int
    let key: Int
    let tids: [Int]
    var team = 0
    var name = ""
    var number = ""
    var nFrames = 0
    var short = ""
    var firstFrame = 0

    init(pid: Int, key: Int, tids: [Int], nFrames: Int) {
        self.pid = pid; self.key = key; self.tids = tids; self.nFrames = nFrames
    }

    var label: String {
        if !name.isEmpty, !number.isEmpty { return "#\(number) \(name)" }
        if !name.isEmpty { return name }
        if !number.isEmpty { return "#\(number)" }
        return short.isEmpty ? "P\(key)" : short
    }
}

/// Per-frame arrays for every player (analyze.Dense). NaN = absent.
nonisolated final class SVDense {
    let T: [Double]
    var pos: [[[Double]]]        // [F][P][2]
    var box: [[[Double]]]        // [F][P][4]
    var observed: [[Bool]]       // [F][P]
    var vel: [[[Double]]]        // [F][P][2]
    var wrists: [[Double]?]      // per frame per player: [6] or nil, flattened [F*P]
    var ball: [[Double]]         // [F][3]
    var ballSeen: [Bool]
    var players: [SVPlayer]
    private var _bv: [[Double]]?
    private var _speed: [[Double]]?

    init(T: [Double], P: Int, players: [SVPlayer]) {
        self.T = T
        let F = T.count
        let nan2 = [Double.nan, .nan], nan4 = [Double.nan, .nan, .nan, .nan]
        pos = Array(repeating: Array(repeating: nan2, count: P), count: F)
        box = Array(repeating: Array(repeating: nan4, count: P), count: F)
        observed = Array(repeating: Array(repeating: false, count: P), count: F)
        vel = Array(repeating: Array(repeating: nan2, count: P), count: F)
        wrists = Array(repeating: nil, count: F * P)
        ball = Array(repeating: [.nan, .nan, .nan], count: F)
        ballSeen = Array(repeating: false, count: F)
        self.players = players
    }

    var F: Int { T.count }
    var P: Int { players.count }
    func present(_ f: Int, _ p: Int) -> Bool { pos[f][p][0].isFinite }
    func wrist(_ f: Int, _ p: Int) -> [Double]? { wrists[f * P + p] }

    func speed() -> [[Double]] {
        if let s = _speed { return s }
        let s = vel.map { row in row.map { hypot($0[0], $0[1]) } }
        _speed = s
        return s
    }

    func ballVelocity() -> [[Double]] {
        if let v = _bv { return v }
        var v = Array(repeating: [Double.nan, .nan], count: F)
        let ok = ball.map { $0[0].isFinite }
        for (s, e) in SVMath.runs(ok) where e - s >= 3 {
            let t = Array(T[s..<e])
            let gx = SVMath.gradient(ball[s..<e].map { $0[0] }, t)
            let gy = SVMath.gradient(ball[s..<e].map { $0[1] }, t)
            for i in 0..<(e - s) { v[s + i] = [gx[i], gy[i]] }
        }
        _bv = v
        return v
    }
}

nonisolated struct SVShot {
    var fRelease: Int
    var fEnd: Int
    var t: Double
    var rim: Int
    var courtRim: Int
    var shooter = -1
    var made = false
    var x = Double.nan
    var y = Double.nan
    var points = 2
    var kind = "FG"
    var confidence = 1.0
}

nonisolated enum SVAnalyze {
    static let ballDiamFt = 0.78
    typealias Predict = ([[Double]]) -> [Int]

    // MARK: team model
    static func teamModel(_ log: SVGameLog, hasRefs: Bool) -> Predict? {
        var X: [[Double]] = []
        for k in log.feat_samples.keys.sorted(by: { Int($0)! < Int($1)! }) {
            for s in log.feat_samples[k]! { X.append(Array(s.dropFirst())) }
        }
        if X.count < 20 { return nil }
        if X.count > 4000 {
            var rng = SVKMeans.SplitMix(seed: 0)
            var idx = Array(X.indices)
            for i in stride(from: idx.count - 1, to: 0, by: -1) { idx.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
            X = idx.prefix(4000).map { X[$0] }
        }
        var k = hasRefs ? 3 : 2
        var km = SVKMeans.fit(X, k: k)
        var ref: Int? = nil
        var others = [0, 1]
        if k == 3 {
            var counts = [0, 0, 0]
            for l in km.labels { counts[l] += 1 }
            let r = counts.indices.min { counts[$0] < counts[$1] }!
            let os = (0..<3).filter { $0 != r }
            let sep = os.map { SVMath.norm(km.centers[r], km.centers[$0]) }.min()!
            if Double(counts[r]) / Double(counts.reduce(0, +)) > 0.22 || sep < 0.25 {
                km = SVKMeans.fit(X, k: 2)
                k = 2
            } else {
                ref = r
                others = os
            }
        }
        var c0 = others[0], c1 = others[1]
        if km.centers[c0][0] < km.centers[c1][0] { swap(&c0, &c1) }   // team 0 = lighter jersey
        var mapping = [c0: 0, c1: 1]
        if let ref { mapping[ref] = 2 }
        let centers = km.centers
        return { F in F.map { mapping[SVKMeans.nearest($0, centers)] ?? 0 } }
    }

    static func bincount(_ a: [Int]) -> [Int] {
        var c = [0, 0, 0]
        for v in a where v >= 0 && v < 3 { c[v] += 1 }
        return c
    }
    static func argmax(_ a: [Int]) -> Int { a.indices.max { a[$0] < a[$1] || (a[$0] == a[$1] && $0 > $1) }! }

    /// Split tracks whose jersey colour changes for a sustained period (tracker swapped players).
    static func splitByTeam(_ log: SVGameLog, _ predict: Predict?) -> ([Int: [[Double]]], [Int: SVFeat], [Int: [Int]]) {
        var players: [Int: [[Double]]] = [:], feats: [Int: SVFeat] = [:], votes: [Int: [Int]] = [:]
        var newId = (log.players.keys.compactMap { Int($0) }.max() ?? 0) + 1000
        for key in log.players.keys.sorted(by: { Int($0)! < Int($1)! }) {
            let tid = Int(key)!
            let rows = log.players[key]!
            let samples = log.feat_samples[key] ?? []
            guard let predict, samples.count >= 4 else {
                players[tid] = rows
                if let f = log.feats[key] { feats[tid] = f }
                if !samples.isEmpty, let predict { votes[tid] = bincount(predict(samples.map { Array($0.dropFirst()) })) }
                continue
            }
            let fis = samples.map { $0[0] }
            let lab = predict(samples.map { Array($0.dropFirst()) })
            var sm = lab
            for i in lab.indices {
                let w = Array(lab[max(0, i - 2)..<min(lab.count, i + 3)])
                sm[i] = argmaxFirst(bincount(w))
            }
            var runs: [[Int]] = []
            for (i, l) in sm.enumerated() {
                if let last = runs.last, last[0] == l { runs[runs.count - 1][2] = i } else { runs.append([l, i, i]) }
            }
            runs = runs.filter { $0[2] - $0[1] + 1 >= 6 }
            var merged: [[Int]] = []
            for r in runs {
                if let last = merged.last, last[0] == r[0] { merged[merged.count - 1][2] = r[2] } else { merged.append(r) }
            }
            var cuts: [Int] = []
            if merged.count >= 2 {
                for i in 0..<(merged.count - 1) {
                    cuts.append(Int(((fis[merged[i][2]] + fis[merged[i + 1][1]]) / 2).rounded(.down)))
                }
            }
            if cuts.isEmpty {
                players[tid] = rows
                feats[tid] = SVFeat(mean: meanVec(samples.map { Array($0.dropFirst()) }), n: samples.count)
                votes[tid] = bincount(lab)
                continue
            }
            let bounds = [-1] + cuts + [1_000_000_000]
            for k in 0..<(bounds.count - 1) {
                let lo = Double(bounds[k]), hi = Double(bounds[k + 1])
                let part = rows.filter { lo < $0[0] && $0[0] <= hi }
                let ps = samples.filter { lo < $0[0] && $0[0] <= hi }
                if part.isEmpty { continue }
                let nid = k == 0 ? tid : newId
                if k > 0 { newId += 1 }
                players[nid] = part
                if !ps.isEmpty {
                    feats[nid] = SVFeat(mean: meanVec(ps.map { Array($0.dropFirst()) }), n: ps.count)
                    votes[nid] = bincount(predict(ps.map { Array($0.dropFirst()) }))
                }
            }
        }
        return (players, feats, votes)
    }

    /// numpy argmax: first index of the maximum.
    static func argmaxFirst(_ a: [Int]) -> Int {
        var bi = 0
        for i in a.indices where a[i] > a[bi] { bi = i }
        return bi
    }

    static func meanVec(_ v: [[Double]]) -> [Double] {
        guard let first = v.first else { return [] }
        var s = [Double](repeating: 0, count: first.count)
        for x in v { for i in 0..<min(s.count, x.count) { s[i] += x[i] } }
        return s.map { $0 / Double(v.count) }
    }

    // MARK: stitching
    static func stitch(times T: [Double], players: [Int: [[Double]]], feats: [Int: SVFeat], teamOf: [Int: Int],
                       maxGapS: Double = 4.0) -> [[Int]] {
        struct Info { var s: Int; var e: Int; var sp: (Double, Double); var ep: (Double, Double); var feat: [Double]? }
        var info: [Int: Info] = [:]
        for (tid, rows) in players where !rows.isEmpty {
            info[tid] = Info(s: Int(rows[0][0]), e: Int(rows[rows.count - 1][0]), sp: (rows[0][5], rows[0][6]),
                             ep: (rows[rows.count - 1][5], rows[rows.count - 1][6]), feat: feats[tid]?.mean)
        }
        var parent: [Int: Int] = [:]
        for t in info.keys { parent[t] = t }
        func find(_ x: Int) -> Int {
            var a = x
            while parent[a]! != a { parent[a] = parent[parent[a]!]!; a = parent[a]! }
            return a
        }
        func chainSpans(_ root: Int) -> [(Int, Int)] {
            info.keys.filter { find($0) == root }.map { (info[$0]!.s, info[$0]!.e) }.sorted { $0 < $1 }
        }
        var cands: [(Double, Int, Int)] = []
        let ids = info.keys.sorted { (info[$0]!.s, $0) < (info[$1]!.s, $1) }
        for a in ids {
            let A = info[a]!
            for b in ids {
                let B = info[b]!
                if B.s <= A.e { continue }
                let gap = T[B.s] - T[A.e]
                if gap > maxGapS { continue }
                let dist = hypot(B.sp.0 - A.ep.0, B.sp.1 - A.ep.1)
                let lim = 5.0 + 12.0 * gap
                if dist > lim { continue }
                let app = (A.feat == nil || B.feat == nil) ? 0.3 : SVMath.norm(A.feat!, B.feat!)
                if app > 0.45 { continue }
                if let ta = teamOf[a], let tb = teamOf[b], ta != tb { continue }
                cands.append((dist / lim + 1.5 * app + 0.2 * gap, a, b))
            }
        }
        cands.sort { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }
        var hasNext = Set<Int>(), hasPrev = Set<Int>()
        for (_, a, b) in cands {
            if hasNext.contains(a) || hasPrev.contains(b) { continue }
            let ra = find(a), rb = find(b)
            if ra == rb { continue }
            let fa = chainSpans(ra), fb = chainSpans(rb)
            let overlap = fa.contains { s1, e1 in fb.contains { s2, e2 in !(e1 < s2 || e2 < s1) } }
            if overlap { continue }
            parent[rb] = ra
            hasNext.insert(a); hasPrev.insert(b)
        }
        var groups: [Int: [Int]] = [:]
        for t in info.keys { groups[find(t), default: []].append(t) }
        return groups.values.map { $0.sorted { (info[$0]!.s, $0) < (info[$1]!.s, $1) } }
    }

    // MARK: dense arrays
    static func buildDense(_ log: SVGameLog, cfg: SVConfig, overrides: [String: Any] = [:]) -> SVDense {
        let T = log.times
        let F = T.count
        let ignore = Set((overrides["ignore"] as? [Int]) ?? [])
        let predict = teamModel(log, hasRefs: cfg.hasRefs)
        let (spPlayers, spFeats, votes) = splitByTeam(log, predict)
        var teamOf: [Int: Int] = [:]
        for (t, v) in votes where v.reduce(0, +) >= 2 { teamOf[t] = argmaxFirst(v) }
        var chains = stitch(times: T, players: spPlayers, feats: spFeats, teamOf: teamOf)
        // deterministic order: by first frame, then id (the server's dict order is insertion order)
        chains.sort { a, b in
            let fa = spPlayers[a[0]]![0][0], fb = spPlayers[b[0]]![0][0]
            return (fa, a[0]) < (fb, b[0])
        }
        let fps = cfg.processFPS
        let minFrames = max(3, Int(fps * 1.0))
        var players: [SVPlayer] = []
        for ch in chains {
            let n = ch.reduce(0) { $0 + spPlayers[$1]!.count }
            if n < minFrames || ignore.contains(ch[0]) { continue }
            players.append(SVPlayer(pid: players.count, key: ch[0], tids: ch, nFrames: n))
        }
        let P = players.count
        let D = SVDense(T: T, P: P, players: players)
        for p in players {
            for t in p.tids {
                for r in spPlayers[t]! {
                    let fi = Int(r[0])
                    D.pos[fi][p.pid] = [r[5], r[6]]
                    D.box[fi][p.pid] = [r[1], r[2], r[3], r[4]]
                    D.observed[fi][p.pid] = true
                    if r.count >= 14 { D.wrists[fi * P + p.pid] = Array(r[8..<14]) }
                }
            }
        }
        // interpolate short gaps (occlusions) up to 1.5 s
        let maxGap = Int(fps * 1.5)
        for p in 0..<P {
            let idx = (0..<F).filter { D.observed[$0][p] }
            if idx.count < 2 { continue }
            for (a, b) in zip(idx.dropLast(), idx.dropFirst()) where b - a > 1 && b - a <= maxGap {
                for f in (a + 1)..<b {
                    let w = Double(f - a) / Double(b - a)
                    D.pos[f][p] = (0..<2).map { D.pos[a][p][$0] * (1 - w) + D.pos[b][p][$0] * w }
                    D.box[f][p] = (0..<4).map { D.box[a][p][$0] * (1 - w) + D.box[b][p][$0] * w }
                }
            }
        }
        // smooth + velocity per contiguous run
        let win = cfg.smoothWindow
        for p in 0..<P {
            let m = (0..<F).map { D.pos[$0][p][0].isFinite }
            for (s, e) in SVMath.runs(m) {
                for k in 0..<2 {
                    let sm = SVMath.smooth((s..<e).map { D.pos[$0][p][k] }, win)
                    for (i, v) in sm.enumerated() { D.pos[s + i][p][k] = v }
                }
                if e - s >= 3 {
                    let t = Array(T[s..<e])
                    let gx = SVMath.gradient((s..<e).map { D.pos[$0][p][0] }, t)
                    let gy = SVMath.gradient((s..<e).map { D.pos[$0][p][1] }, t)
                    for i in 0..<(e - s) { D.vel[s + i][p] = [gx[i], gy[i]] }
                } else {
                    for f in s..<e { D.vel[f][p] = [0, 0] }
                }
            }
        }
        // teams
        var teams: [Int: Int] = [:]
        if let predict {
            for p in players {
                var v = [0, 0, 0]
                for t in p.tids { if let vt = votes[t] { for i in 0..<3 { v[i] += vt[i] } } }
                if v.reduce(0, +) > 0 {
                    teams[p.pid] = argmaxFirst(v)
                } else {
                    let fs = p.tids.compactMap { spFeats[$0] }
                    if !fs.isEmpty {
                        let w = fs.reduce(0) { $0 + $1.n }
                        var s = [Double](repeating: 0, count: fs[0].mean.count)
                        for f in fs { for i in s.indices { s[i] += f.mean[i] * Double(f.n) } }
                        teams[p.pid] = predict([s.map { $0 / Double(max(1, w)) }])[0]
                    }
                }
            }
        } else {
            teams = clusterTeams(players, spFeats, hasRefs: cfg.hasRefs)
        }
        let pov = (overrides["players"] as? [String: [String: Any]]) ?? [:]
        for p in players {
            p.team = teams[p.pid] ?? 0
            if let o = pov[String(p.key)] {
                p.name = (o["name"] as? String) ?? ""
                if let n = o["number"] { p.number = "\(n)" }
                if let t = o["team"] as? Int { p.team = t }
            }
        }
        // ball (+ interpolation through short gaps)
        for (i, b) in log.ball.enumerated() where i < F {
            if let b, b.count >= 3 { D.ball[i] = Array(b[0..<3]); D.ballSeen[i] = true }
        }
        let seenIdx = (0..<F).filter { D.ballSeen[$0] }
        let maxBGap = Int(fps * cfg.ballMaxGapS)
        if seenIdx.count >= 2 {
            for (a, b) in zip(seenIdx.dropLast(), seenIdx.dropFirst()) where b - a > 1 && b - a <= maxBGap {
                for f in (a + 1)..<b {
                    let w = Double(f - a) / Double(b - a)
                    D.ball[f] = (0..<3).map { D.ball[a][$0] * (1 - w) + D.ball[b][$0] * w }
                }
            }
        }
        // short display ids per team in order of first appearance (H1 ... A1 ... R1)
        for p in players { p.firstFrame = (0..<F).first { D.observed[$0][p.pid] } ?? 0 }
        var counters = [0: 0, 1: 0, 2: 0]
        for p in players.sorted(by: { ($0.firstFrame, $0.key) < ($1.firstFrame, $1.key) }) {
            counters[p.team, default: 0] += 1
            p.short = ([0: "H", 1: "A", 2: "R"][p.team] ?? "P") + String(counters[p.team]!)
        }
        return D
    }

    /// Fallback when there were too few colour samples (appearance.cluster_teams, simplified).
    static func clusterTeams(_ players: [SVPlayer], _ feats: [Int: SVFeat], hasRefs: Bool) -> [Int: Int] {
        var ids: [Int] = [], X: [[Double]] = []
        for p in players {
            let fs = p.tids.compactMap { feats[$0] }
            guard !fs.isEmpty else { continue }
            let w = fs.reduce(0) { $0 + $1.n }
            var s = [Double](repeating: 0, count: fs[0].mean.count)
            for f in fs { for i in s.indices { s[i] += f.mean[i] * Double(f.n) } }
            ids.append(p.pid); X.append(s.map { $0 / Double(max(1, w)) })
        }
        guard ids.count >= 2 else { return Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) }) }
        let km = SVKMeans.fit(X, k: 2, nInit: 10)
        let light = km.centers[0][0] >= km.centers[1][0] ? 0 : 1
        var out: [Int: Int] = [:]
        for (i, pid) in ids.enumerated() { out[pid] = km.labels[i] == light ? 0 : 1 }
        return out
    }

    // MARK: rims
    static func resolveRims(_ calib: SVCalibration) -> [SVRim] { calib.rims }

    // MARK: possession
    /// holder[f] = player index holding the ball, -1 = loose / in the air, -2 = unknown.
    static func possession(_ D: SVDense, calib: SVCalibration, cfg: SVConfig) -> [Int] {
        let F = D.F, P = D.P
        var raw = [Int](repeating: -2, count: F)
        var heights: [Double] = []
        for f in 0..<F { for p in 0..<P { let b = D.box[f][p]; if b[0].isFinite { heights.append(b[3] - b[1]) } } }
        let medH = heights.isEmpty ? 200.0 : SVMath.median(heights)
        let bv = D.ballVelocity()
        let Hinv = calib.homography()?.inverse
        var ppfCache: [String: Double?] = [:]
        func ppf(_ x: Double, _ y: Double) -> Double? {
            let kx = Int((x / 4).rounded(.towardZero)), ky = Int((y / 4).rounded(.towardZero))
            let key = "\(kx),\(ky)"
            if let v = ppfCache[key] { return v }
            var val: Double? = nil
            if let Hinv {
                let cx = Double(kx * 4 + 2), cy = Double(ky * 4 + 2)
                let p0 = Hinv.apply(cx, cy), p1 = Hinv.apply(cx + 1, cy), p2 = Hinv.apply(cx, cy + 1)
                val = (hypot(p1.0 - p0.0, p1.1 - p0.1) + hypot(p2.0 - p0.0, p2.1 - p0.1)) / 2
            }
            ppfCache[key] = val
            return val
        }
        var cands = [[Int: Double]](repeating: [:], count: F)
        var hands = [Bool](repeating: false, count: F)
        for f in 0..<F {
            let x = D.ball[f][0], y = D.ball[f][1], bw = D.ball[f][2]
            if !x.isFinite { continue }
            let bs = hypot(bv[f][0], bv[f][1])
            let fast = bs.isFinite && bs > cfg.fastBallBodiesPerS * medH
            var best = -1, bestS = 1e9, handsP = false
            if !fast {
                for p in 0..<P {
                    let b = D.box[f][p]
                    if !b[0].isFinite { continue }
                    let w = b[2] - b[0], h = b[3] - b[1]
                    let inbox = b[0] - 0.2 * w <= x && x <= b[2] + 0.2 * w && b[1] + 0.12 * h <= y && y <= b[3] + 0.05 * h
                    var wd: [Double] = []
                    if let wq = D.wrist(f, p), wq[0].isFinite {
                        for j in 0..<2 where wq[j * 3 + 2] > 0.3 { wd.append(hypot(x - wq[j * 3], y - wq[j * 3 + 1]) / h) }
                    }
                    let nearWrist = !wd.isEmpty && wd.min()! < 0.15
                    if !(inbox || nearWrist) { continue }
                    let hx = (b[0] + b[2]) / 2, hy = b[1] + 0.55 * h
                    var s = hypot((x - hx) / w, (y - hy) / h)
                    if !wd.isEmpty { s = 0.35 * s + 2.5 * wd.min()! - (nearWrist ? 0.4 : 0) }
                    if D.pos[f][p][0].isFinite, let k = ppf(D.pos[f][p][0], D.pos[f][p][1]), k > 0, bw > 0 {
                        s += 0.6 * abs(Foundation.log(max(1e-3, bw / (SVAnalyze.ballDiamFt * k))))
                    }
                    cands[f][p] = s
                    if s < bestS {
                        best = p; bestS = s
                        let rel = (y - b[1]) / max(1, h)
                        handsP = nearWrist || (0.18 <= rel && rel <= 0.72)
                    }
                }
            }
            raw[f] = best
            if best >= 0 { hands[f] = handsP }
        }
        // hysteresis
        var holder = [Int](repeating: -2, count: F)
        var cur = -1, cand = -1, candN = 0, awayN = 0, candHands = false
        var lastWith = -1e9
        for f in 0..<F {
            var r = raw[f]
            let t = D.T[f]
            if r == -2 {
                if cur >= 0, t - lastWith <= cfg.holdMaxMissingS, D.pos[f][cur][0].isFinite {
                    holder[f] = cur
                } else {
                    holder[f] = cur < 0 ? -2 : -1
                    if cur >= 0, t - lastWith > cfg.holdMaxMissingS { cur = -1 }
                }
                continue
            }
            if cur >= 0, r >= 0, r != cur, let cc = cands[f][cur], let cr = cands[f][r], cc < cr + 0.45 { r = cur }
            if r == cur, cur >= 0 {
                candN = 0; awayN = 0
                lastWith = t
            } else if r >= 0 {
                if cur >= 0, r != cur {
                    let pc = D.pos[f][cur], pr = D.pos[f][r]
                    let far = !(pc[0].isFinite && pr[0].isFinite) || hypot(pc[0] - pr[0], pc[1] - pr[1]) > 5.0
                    if far {
                        awayN += 1
                        if awayN >= cfg.releaseFrames { cur = -1 }
                        holder[f] = cur >= 0 ? cur : -1
                        if cur >= 0 { continue }
                    }
                }
                if r == cand {
                    candN += 1
                    candHands = candHands || hands[f]
                } else {
                    cand = r; candN = 1; candHands = hands[f]
                }
                var need = cur >= 0 ? cfg.switchFrames : max(2, cfg.switchFrames - 1)
                if cur >= 0, D.players[r].team != D.players[cur].team { need = cfg.switchFrames * 2 }
                if candN >= need, candHands {
                    cur = r
                    lastWith = t
                    candN = 0; awayN = 0
                    for k in max(0, f - need + 1)..<f where raw[k] == r { holder[k] = r }
                }
            } else {
                awayN += 1
                if awayN >= cfg.releaseFrames { cur = -1 }
            }
            holder[f] = cur >= 0 ? cur : -1
        }
        return holder
    }

    // MARK: shots
    static func shots(_ D: SVDense, holder: [Int], rims: [SVRim], calib: SVCalibration, cfg: SVConfig) -> [SVShot] {
        let fps = cfg.processFPS
        var out: [SVShot] = []
        let speedAll = D.speed()
        let bv = D.ballVelocity()
        let F = D.F
        let bx = D.ball.map { $0[0] }, by = D.ball.map { $0[1] }
        var heldSinceLast = true
        var f = 0
        while f < F {
            if !bx[f].isFinite { f += 1; continue }
            if holder[f] >= 0 { heldSinceLast = true }
            var hit: Int? = nil
            for (ri, r) in rims.enumerated() where abs(bx[f] - r.cx) < cfg.zoneHalfWidthRims * r.width_px && by[f] < r.cy - cfg.aboveRimRims * r.width_px {
                hit = ri; break
            }
            guard let hitI = hit, heldSinceLast, holder[f] < 0 else { f += 1; continue }
            let r = rims[hitI]
            let v = bv[f]
            if !(v[0].isFinite && hypot(v[0], v[1]) > 2.0 * r.width_px) { f += 1; continue }
            var fRel = f, shooter = -1
            var k = f
            while k > max(-1, f - Int(3 * fps)) {
                if holder[k] >= 0 { fRel = k; shooter = holder[k]; break }
                k -= 1
            }
            var made = false
            var lastCross: (Int, Bool)? = nil
            var fEnd = f
            k = f
            var prev = f
            let belowDeep = r.cy + 2.0 * r.width_px
            while k < F, D.T[k] - D.T[f] < cfg.shotTimeoutS {
                if !bx[k].isFinite { k += 1; continue }
                if by[prev] <= r.cy, r.cy < by[k] {
                    let a = (r.cy - by[prev]) / max(1e-6, by[k] - by[prev])
                    let xc = bx[prev] + a * (bx[k] - bx[prev])
                    lastCross = (k, abs(xc - r.cx) < cfg.makeBandRims * r.width_px)
                }
                if by[k] > belowDeep || abs(bx[k] - r.cx) > (cfg.zoneHalfWidthRims + 2) * r.width_px { fEnd = k; break }
                if holder[k] >= 0, D.T[k] - D.T[f] > 0.3 { fEnd = k; break }
                fEnd = k
                prev = k
                k += 1
            }
            var conf = 1.0
            if let lc = lastCross, lc.1 {
                let kc = lc.0
                let stay = (kc..<min(F, kc + Int(0.35 * fps))).filter { bx[$0].isFinite && by[$0] < r.cy + 1.6 * r.width_px }
                let wander = stay.filter { abs(bx[$0] - r.cx) > 1.1 * r.width_px }
                made = wander.isEmpty
                if stay.isEmpty { conf = 0.7 }
            } else if lastCross == nil {
                conf = 0.6
            }
            if D.T[fEnd] - D.T[fRel] < cfg.minAirS { f = fEnd + 1; continue }
            var s = SVShot(fRelease: fRel, fEnd: fEnd, t: D.T[fRel], rim: hitI, courtRim: r.court_index,
                           shooter: shooter, made: made, confidence: conf)
            if shooter >= 0 {
                let g = max(0, fRel - Int(cfg.gatherOffsetS * fps))
                var p = D.pos[g][shooter]
                if !p[0].isFinite { p = D.pos[fRel][shooter] }
                s.x = p[0]; s.y = p[1]
                let spec = calib.spec
                if s.x.isFinite {
                    let rimXY = spec.rims[s.courtRim]
                    s.points = spec.isThree(s.x, s.y, rim: s.courtRim) ? 3 : 2
                    let ftx = s.courtRim == 0 ? spec.ftLine : spec.length - spec.ftLine
                    if hypot(s.x - ftx, s.y - rimXY.1) < cfg.ftToleranceFt {
                        let a = max(0, fRel - Int(1.2 * fps))
                        var sp: [Double] = []
                        for ff in a..<fRel { sp += speedAll[ff].filter { $0.isFinite } }
                        if !sp.isEmpty, sp.reduce(0, +) / Double(sp.count) < 2.5 { s.kind = "FT"; s.points = 1 }
                    }
                }
            }
            out.append(s)
            heldSinceLast = false
            f = fEnd + 1
        }
        return out
    }
}
