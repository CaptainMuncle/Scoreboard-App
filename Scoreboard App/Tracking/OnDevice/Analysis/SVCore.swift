import Foundation

// On-device game analysis: a Swift port of the SCOPED Vision server's tracker and analysis
// (tracking.py, ball.py, pipeline.py, analyze.py, events.py, report.py). The iPad produces the
// same GameLog and the same report JSON as the GPU server, so every Games screen works without
// a computer, and a game can still be sent to the server later for re-analysis.
//
// Everything here is plain Foundation (no UIKit / Vision), runs off the main thread, and is
// covered by the same numbers as the server: thresholds live in `SVConfig`.

// MARK: - Config (config.py)

nonisolated struct SVConfig: Sendable {
    var processFPS: Double = 30
    var hasRefs = true
    var teamNames = ["Home", "Away"]

    // TrackConfig
    var courtMarginFt = 4.0
    var maxLostS = 4.0
    var confirmHits = 3
    var gateFt = 4.5
    var gateFtPerS = 18.0
    var wDist = 1.0
    var wIou = 2.0
    var wApp = 3.0
    var appHardGate = 0.8
    var maxPlayers = 13
    var smoothWindow = 7

    // BallConfig
    var ballMaxGapS = 0.6
    var ballGateRimWidths = 6.0
    var holdMaxMissingS = 1.2
    var switchFrames = 4
    var releaseFrames = 3
    var fastBallBodiesPerS = 5.0

    // ShotConfig
    var zoneHalfWidthRims = 7.0
    var aboveRimRims = 0.6
    var makeBandRims = 0.55
    var shotTimeoutS = 3.0
    var minAirS = 0.25
    var gatherOffsetS = 0.35
    var ftToleranceFt = 2.5

    // EventConfig
    var minPossessionS = 0.25
    var passMinFt = 4.0
    var handoffMaxFt = 3.5
    var assistWindowS = 4.0
    var driveMinGainFt = 8.0
    var driveMaxS = 3.5
    var driveEndMaxRimFt = 14.0
    var driveMinSpeed = 6.0
    var cutMinSpeed = 9.0
    var cutMinS = 0.5
    var cutMinGainFt = 7.0
    var screenStillSpeed = 3.5
    var screenStillS = 0.4
    var screenBrushFt = 4.5
    var screenDefenderFt = 6.0
    var screenCooldownS = 2.0
    var rollPopWindowS = 2.0
}

// MARK: - Court geometry (court.py)

nonisolated struct SVCourt: Sendable {
    var name = "ncaa"
    var length = 94.0
    var width = 50.0
    var rimFromBaseline = 5.25
    var laneWidth = 12.0
    var ftLine = 19.0
    var threeRadius = 22.146
    var threeCorner = 21.65
    var cornerThreeLength = 9.86
    var centerCircle = 6.0

    static func named(_ n: String) -> SVCourt {
        switch n {
        case "nba": return SVCourt(name: "nba", laneWidth: 16, threeRadius: 23.75, threeCorner: 22, cornerThreeLength: 14)
        case "highschool": return SVCourt(name: "highschool", length: 84, threeRadius: 19.75, threeCorner: 19.75, cornerThreeLength: 5.25)
        case "fiba": return SVCourt(name: "fiba", length: 91.86, width: 49.21, rimFromBaseline: 5.18, laneWidth: 16.08,
                                    ftLine: 18.87, threeRadius: 22.15, threeCorner: 21.65, cornerThreeLength: 9.84, centerCircle: 5.91)
        default: return SVCourt()
        }
    }

    var rims: [(Double, Double)] { [(rimFromBaseline, width / 2), (length - rimFromBaseline, width / 2)] }
    func nearestRim(_ x: Double) -> Int { x < length / 2 ? 0 : 1 }
    func isThree(_ x: Double, _ y: Double, rim: Int) -> Bool {
        let (rx, ry) = rims[rim]
        let dxBase = rim == 0 ? x : length - x
        if dxBase <= cornerThreeLength { return abs(y - ry) >= threeCorner }
        return hypot(x - rx, y - ry) >= threeRadius
    }
    func inBounds(_ x: Double, _ y: Double, margin: Double) -> Bool {
        x >= -margin && x <= length + margin && y >= -margin && y <= width + margin
    }

    /// Named floor points, same names as the server and the iPad's court setup.
    var landmarks: [String: (Double, Double)] {
        let L = length, W = width, lw = laneWidth / 2, ft = ftLine, c = W / 2
        return [
            "A_baseline_near_corner": (0, 0), "A_baseline_far_corner": (0, W),
            "A_lane_baseline_near": (0, c - lw), "A_lane_baseline_far": (0, c + lw),
            "A_ft_line_near": (ft, c - lw), "A_ft_line_far": (ft, c + lw), "A_ft_line_center": (ft, c),
            "A_corner3_near_end": (cornerThreeLength, c - threeCorner), "A_corner3_far_end": (cornerThreeLength, c + threeCorner),
            "A_three_top": (rimFromBaseline + threeRadius, c),
            "halfcourt_near": (L / 2, 0), "halfcourt_far": (L / 2, W),
            "center_circle_near": (L / 2, c - centerCircle), "center_circle_far": (L / 2, c + centerCircle), "center_court": (L / 2, c),
            "B_baseline_near_corner": (L, 0), "B_baseline_far_corner": (L, W),
            "B_lane_baseline_near": (L, c - lw), "B_lane_baseline_far": (L, c + lw),
            "B_ft_line_near": (L - ft, c - lw), "B_ft_line_far": (L - ft, c + lw), "B_ft_line_center": (L - ft, c),
            "B_corner3_near_end": (L - cornerThreeLength, c - threeCorner), "B_corner3_far_end": (L - cornerThreeLength, c + threeCorner),
            "B_three_top": (L - rimFromBaseline - threeRadius, c),
        ]
    }
}

nonisolated struct SVRim: Codable, Sendable {
    var cx: Double
    var cy: Double
    var width_px: Double
    var court_index: Int
}

/// Court calibration: same JSON as the server's calibration.json.
nonisolated struct SVCalibration: Codable, Sendable {
    var court: String = "ncaa"
    var image_size: [Int] = [1920, 1080]
    var points: [String: [Double]] = [:]
    var rims: [SVRim] = []
    var roi: [[Double]] = []

    var spec: SVCourt { SVCourt.named(court) }
    var ready: Bool { points.count >= 4 }

    private func pairs() -> ([(Double, Double)], [(Double, Double)]) {
        var lm = spec.landmarks
        for name in points.keys where name.hasPrefix("xy:") {
            let v = name.dropFirst(3).split(separator: ",").compactMap { Double($0) }
            if v.count == 2 { lm[name] = (v[0], v[1]) }
        }
        var src: [(Double, Double)] = [], dst: [(Double, Double)] = []
        for (name, uv) in points.sorted(by: { $0.key < $1.key }) where uv.count == 2 {
            if let d = lm[name] { src.append((uv[0], uv[1])); dst.append(d) }
        }
        return (src, dst)
    }

    func homography() -> SVHomography? {
        let (s, d) = pairs()
        return SVHomography.fit(src: s, dst: d)
    }

    func errorFeet() -> Double? {
        guard let H = homography() else { return nil }
        let (s, d) = pairs()
        let e = zip(s, d).map { p, q -> Double in let r = H.apply(p.0, p.1); return hypot(r.0 - q.0, r.1 - q.1) }
        return e.isEmpty ? nil : e.reduce(0, +) / Double(e.count)
    }
}

/// 3x3 projective transform (image px -> court ft), least squares on normalised points.
nonisolated struct SVHomography: Sendable {
    var m: [Double]

    func apply(_ x: Double, _ y: Double) -> (Double, Double) {
        let w = m[6] * x + m[7] * y + m[8]
        if abs(w) < 1e-12 { return (.nan, .nan) }
        return ((m[0] * x + m[1] * y + m[2]) / w, (m[3] * x + m[4] * y + m[5]) / w)
    }

    var inverse: SVHomography? {
        let a = m
        let det = a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6])
        guard abs(det) > 1e-15 else { return nil }
        return SVHomography(m: [
            (a[4] * a[8] - a[5] * a[7]) / det, (a[2] * a[7] - a[1] * a[8]) / det, (a[1] * a[5] - a[2] * a[4]) / det,
            (a[5] * a[6] - a[3] * a[8]) / det, (a[0] * a[8] - a[2] * a[6]) / det, (a[2] * a[3] - a[0] * a[5]) / det,
            (a[3] * a[7] - a[4] * a[6]) / det, (a[1] * a[6] - a[0] * a[7]) / det, (a[0] * a[4] - a[1] * a[3]) / det,
        ])
    }

    static func fit(src: [(Double, Double)], dst: [(Double, Double)]) -> SVHomography? {
        guard src.count >= 4, src.count == dst.count else { return nil }
        func norm(_ p: [(Double, Double)]) -> ([(Double, Double)], [Double]) {
            let n = Double(p.count)
            let cx = p.map(\.0).reduce(0, +) / n, cy = p.map(\.1).reduce(0, +) / n
            let d = p.map { hypot($0.0 - cx, $0.1 - cy) }.reduce(0, +) / n
            let s = d > 1e-9 ? 2.0.squareRoot() / d : 1
            return (p.map { (($0.0 - cx) * s, ($0.1 - cy) * s) }, [s, 0, -s * cx, 0, s, -s * cy, 0, 0, 1])
        }
        let (a, Ta) = norm(src), (b, Tb) = norm(dst)
        var AtA = [Double](repeating: 0, count: 64), Atr = [Double](repeating: 0, count: 8)
        for (p, q) in zip(a, b) {
            let rows: [([Double], Double)] = [
                ([p.0, p.1, 1, 0, 0, 0, -q.0 * p.0, -q.0 * p.1], q.0),
                ([0, 0, 0, p.0, p.1, 1, -q.1 * p.0, -q.1 * p.1], q.1),
            ]
            for (r, v) in rows {
                for i in 0..<8 {
                    Atr[i] += r[i] * v
                    for j in 0..<8 { AtA[i * 8 + j] += r[i] * r[j] }
                }
            }
        }
        guard let h = solve(AtA, Atr, n: 8), let TbInv = SVHomography(m: Tb).inverse else { return nil }
        let H = mul(TbInv.m, mul(h + [1], Ta))
        guard abs(H[8]) > 1e-12 else { return nil }
        return SVHomography(m: H.map { $0 / H[8] })
    }

    static func mul(_ a: [Double], _ b: [Double]) -> [Double] {
        var o = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { o[i * 3 + j] += a[i * 3 + k] * b[k * 3 + j] } } }
        return o
    }

    static func solve(_ A: [Double], _ b: [Double], n: Int) -> [Double]? {
        var M = A, v = b
        for c in 0..<n {
            var piv = c
            for r in c..<n where abs(M[r * n + c]) > abs(M[piv * n + c]) { piv = r }
            guard abs(M[piv * n + c]) > 1e-12 else { return nil }
            if piv != c {
                for k in 0..<n { M.swapAt(c * n + k, piv * n + k) }
                v.swapAt(c, piv)
            }
            for r in (c + 1)..<n {
                let f = M[r * n + c] / M[c * n + c]
                if f == 0 { continue }
                for k in c..<n { M[r * n + k] -= f * M[c * n + k] }
                v[r] -= f * v[c]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = v[r]
            for k in (r + 1)..<n { s -= M[r * n + k] * x[k] }
            x[r] = s / M[r * n + r]
        }
        return x
    }
}

// MARK: - GameLog (gamelog.py): the same JSON the server stores as gamelog.json

nonisolated struct SVGameLog: Codable, Sendable {
    var fps: Double = 30
    var image_size: [Int] = [1920, 1080]
    var times: [Double] = []
    /// track id -> rows [frame, x1, y1, x2, y2, court_x, court_y, conf, (lwx, lwy, lwc, rwx, rwy, rwc)]
    var players: [String: [[Double]]] = [:]
    /// per frame [x, y, w, conf] or nil
    var ball: [[Double]?] = []
    /// track id -> [mean feature, n]  (encoded as [[Double], Int] in JSON)
    var feats: [String: SVFeat] = [:]
    /// track id -> [[frame, *feature]]
    var feat_samples: [String: [[Double]]] = [:]

    var nFrames: Int { times.count }

    enum CodingKeys: String, CodingKey { case fps, image_size, times, players, ball, feats, feat_samples }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? 30
        image_size = try c.decodeIfPresent([Int].self, forKey: .image_size) ?? [1920, 1080]
        times = try c.decode([Double].self, forKey: .times)
        players = try c.decodeIfPresent([String: [[Double]]].self, forKey: .players) ?? [:]
        ball = try c.decodeIfPresent([[Double]?].self, forKey: .ball) ?? Array(repeating: nil, count: times.count)
        feats = try c.decodeIfPresent([String: SVFeat].self, forKey: .feats) ?? [:]
        feat_samples = try c.decodeIfPresent([String: [[Double]]].self, forKey: .feat_samples) ?? [:]
    }
}

/// `[mean feature list, n]` -- a heterogeneous JSON array, as the server writes it.
nonisolated struct SVFeat: Codable, Sendable {
    var mean: [Double]
    var n: Int
    init(mean: [Double], n: Int) { self.mean = mean; self.n = n }
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        mean = try c.decode([Double].self)
        n = Int(try c.decode(Double.self))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(mean)
        try c.encode(n)
    }
}

// MARK: - Small numeric helpers (numpy equivalents)

nonisolated enum SVMath {
    /// numpy.gradient(f, x) for 1-D data with non-uniform spacing.
    static func gradient(_ f: [Double], _ x: [Double]) -> [Double] {
        let n = f.count
        guard n >= 2 else { return [Double](repeating: 0, count: n) }
        var g = [Double](repeating: 0, count: n)
        g[0] = (f[1] - f[0]) / (x[1] - x[0])
        g[n - 1] = (f[n - 1] - f[n - 2]) / (x[n - 1] - x[n - 2])
        if n > 2 {
            for i in 1..<(n - 1) {
                let hs = x[i] - x[i - 1], hd = x[i + 1] - x[i]
                g[i] = (hs * hs * f[i + 1] + (hd * hd - hs * hs) * f[i] - hd * hd * f[i - 1]) / (hs * hd * (hd + hs))
            }
        }
        return g
    }

    /// Moving average with edge padding (analyze._smooth).
    static func smooth(_ a: [Double], _ winIn: Int) -> [Double] {
        if winIn <= 1 || a.count < 3 { return a }
        let win = min(winIn, a.count % 2 == 1 ? a.count : a.count - 1)
        if win < 3 { return a }
        let pad = win / 2
        let ap = [Double](repeating: a[0], count: pad) + a + [Double](repeating: a[a.count - 1], count: pad)
        var out = [Double](repeating: 0, count: a.count)
        var s = ap[0..<win].reduce(0, +)
        out[0] = s / Double(win)
        if a.count > 1 {
            for i in 1..<a.count {
                s += ap[i + win - 1] - ap[i - 1]
                out[i] = s / Double(win)
            }
        }
        return out
    }

    /// Runs of true values: (start, endExclusive).
    static func runs(_ m: [Bool]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        var s = -1
        for (i, v) in m.enumerated() {
            if v, s < 0 { s = i }
            if !v, s >= 0 { out.append((s, i)); s = -1 }
        }
        if s >= 0 { out.append((s, m.count)) }
        return out
    }

    static func percentile(_ a: [Double], _ q: Double) -> Double {
        guard !a.isEmpty else { return .nan }
        let s = a.sorted()
        let pos = q / 100 * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = min(s.count - 1, lo + 1)
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }

    static func median(_ a: [Double]) -> Double {
        let v = a.filter { $0.isFinite }.sorted()
        guard !v.isEmpty else { return .nan }
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }

    static func norm(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<min(a.count, b.count) { s += (a[i] - b[i]) * (a[i] - b[i]) }
        return s.squareRoot()
    }

    static func round(_ v: Double, _ d: Int) -> Double {
        let p = pow(10.0, Double(d))
        return (v * p).rounded() / p
    }
}

// MARK: - Assignment (scipy.optimize.linear_sum_assignment)

nonisolated enum SVAssignment {
    /// Minimum-cost assignment for a rectangular cost matrix (rows x cols).
    /// Returns (row, col) pairs, one per row or column (whichever is fewer).
    static func solve(_ cost: [[Double]]) -> [(Int, Int)] {
        let nr = cost.count
        guard nr > 0 else { return [] }
        let nc = cost[0].count
        guard nc > 0 else { return [] }
        let transposed = nr > nc
        let n = transposed ? nc : nr, m = transposed ? nr : nc
        func c(_ i: Int, _ j: Int) -> Double { transposed ? cost[j][i] : cost[i][j] }
        // Hungarian algorithm (Jonker-Volgenant style potentials), n <= m, 1-indexed
        let INF = Double.greatestFiniteMagnitude
        var u = [Double](repeating: 0, count: n + 1), v = [Double](repeating: 0, count: m + 1)
        var p = [Int](repeating: 0, count: m + 1), way = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            p[0] = i
            var j0 = 0
            var minv = [Double](repeating: INF, count: m + 1)
            var used = [Bool](repeating: false, count: m + 1)
            repeat {
                used[j0] = true
                let i0 = p[j0]
                var delta = INF, j1 = 0
                for j in 1...m where !used[j] {
                    let cur = c(i0 - 1, j - 1) - u[i0] - v[j]
                    if cur < minv[j] { minv[j] = cur; way[j] = j0 }
                    if minv[j] < delta { delta = minv[j]; j1 = j }
                }
                for j in 0...m {
                    if used[j] { u[p[j]] += delta; v[j] -= delta } else { minv[j] -= delta }
                }
                j0 = j1
            } while p[j0] != 0
            repeat {
                let j1 = way[j0]
                p[j0] = p[j1]
                j0 = j1
            } while j0 != 0
        }
        var out: [(Int, Int)] = []
        for j in 1...m where p[j] != 0 {
            let r = p[j] - 1, col = j - 1
            out.append(transposed ? (col, r) : (r, col))
        }
        return out.sorted { $0.0 < $1.0 }
    }
}

// MARK: - K-means (k-means++ init, several restarts, deterministic)

nonisolated enum SVKMeans {
    struct Result { var centers: [[Double]]; var labels: [Int] }

    static func fit(_ X: [[Double]], k: Int, nInit: Int = 4, seed: UInt64 = 0) -> Result {
        var rng = SplitMix(seed: seed)
        var best: Result?
        var bestInertia = Double.infinity
        for _ in 0..<max(1, nInit) {
            var centers = plusPlus(X, k: k, rng: &rng)
            var labels = [Int](repeating: 0, count: X.count)
            for _ in 0..<100 {
                var changed = false
                for (i, x) in X.enumerated() {
                    let l = nearest(x, centers)
                    if l != labels[i] { labels[i] = l; changed = true }
                }
                var sums = [[Double]](repeating: [Double](repeating: 0, count: X[0].count), count: k)
                var counts = [Int](repeating: 0, count: k)
                for (i, x) in X.enumerated() {
                    counts[labels[i]] += 1
                    for d in 0..<x.count { sums[labels[i]][d] += x[d] }
                }
                for c in 0..<k where counts[c] > 0 { centers[c] = sums[c].map { $0 / Double(counts[c]) } }
                if !changed { break }
            }
            let inertia = X.enumerated().reduce(0.0) { acc, e in
                let d = SVMath.norm(e.element, centers[labels[e.offset]]); return acc + d * d
            }
            if inertia < bestInertia { bestInertia = inertia; best = Result(centers: centers, labels: labels) }
        }
        return best!
    }

    static func nearest(_ x: [Double], _ centers: [[Double]]) -> Int {
        var bi = 0, bd = Double.infinity
        for (i, c) in centers.enumerated() {
            let d = SVMath.norm(x, c)
            if d < bd { bd = d; bi = i }
        }
        return bi
    }

    private static func plusPlus(_ X: [[Double]], k: Int, rng: inout SplitMix) -> [[Double]] {
        var centers = [X[Int(rng.next() % UInt64(X.count))]]
        while centers.count < k {
            let d2 = X.map { x in centers.map { let d = SVMath.norm(x, $0); return d * d }.min()! }
            let total = d2.reduce(0, +)
            if total <= 0 { centers.append(X[Int(rng.next() % UInt64(X.count))]); continue }
            var r = Double(rng.next() % 1_000_000) / 1_000_000 * total
            var pick = X.count - 1
            for (i, d) in d2.enumerated() {
                r -= d
                if r <= 0 { pick = i; break }
            }
            centers.append(X[pick])
        }
        return centers
    }

    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
        mutating func next() -> UInt64 {
            state = state &+ 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}
