import Foundation

/// One detection in a frame, in CALIBRATION image pixels (scale camera frames to the
/// calibration's image size before passing them in).
nonisolated struct SVDetection: Sendable {
    var x1: Double, y1: Double, x2: Double, y2: Double
    var conf: Double
    var isBall: Bool
    /// Jersey colour as the server's 15-value feature (mean Lab * 2/255, then zeros for the hue histogram).
    var feat: [Double]? = nil
    /// Two wrists (x, y, confidence), or empty.
    var wrists: [(Double, Double, Double)] = []

    var cx: Double { (x1 + x2) / 2 }
    var cy: Double { (y1 + y2) / 2 }
    var w: Double { x2 - x1 }
    var foot: (Double, Double) { ((x1 + x2) / 2, y2) }
    var box: [Double] { [x1, y1, x2, y2] }

    static let featDim = 15
    /// OpenCV-style Lab (0...255) -> feature (same scale as the server's torso_feature).
    static func feature(lab: (Double, Double, Double)) -> [Double] {
        var f = [Double](repeating: 0, count: featDim)
        f[0] = lab.0 / 255 * 2; f[1] = lab.1 / 255 * 2; f[2] = lab.2 / 255 * 2
        return f
    }
}

nonisolated private func iou(_ a: [Double], _ b: [Double]) -> Double {
    let x1 = max(a[0], b[0]), y1 = max(a[1], b[1]), x2 = min(a[2], b[2]), y2 = min(a[3], b[3])
    let inter = max(0, x2 - x1) * max(0, y2 - y1)
    let ua = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return ua > 0 ? inter / ua : 0
}

nonisolated private func featureDistance(_ a: [Double]?, _ b: [Double]?) -> Double {
    guard let a, let b else { return 0.5 }
    return SVMath.norm(a, b)
}

/// Constant-velocity Kalman filter on (x, y, vx, vy) in feet (tracking._KF).
nonisolated struct SVKalman {
    var s: [Double]          // x, y, vx, vy
    var P: [Double]          // 4x4 row-major

    init(_ x: Double, _ y: Double) {
        s = [x, y, 0, 0]
        P = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 25, 0, 0, 0, 0, 25]
    }

    mutating func predict(_ dt: Double) {
        let q = 60.0
        s[0] += s[2] * dt
        s[1] += s[3] * dt
        // P = F P F^T + G G^T q
        var F = [Double](repeating: 0, count: 16)
        F[0] = 1; F[5] = 1; F[10] = 1; F[15] = 1; F[2] = dt; F[7] = dt
        let FP = mm(F, P), Ft = tr(F)
        P = mm(FP, Ft)
        let g = [0.5 * dt * dt, 0.5 * dt * dt, dt, dt]   // G = [[.5dt²,0],[0,.5dt²],[dt,0],[0,dt]]
        // G G^T: rows (0,2) share column 0, rows (1,3) share column 1
        let pairsX = [0, 2], pairsY = [1, 3]
        for i in pairsX { for j in pairsX { P[i * 4 + j] += g[i] * g[j] * q } }
        for i in pairsY { for j in pairsY { P[i * 4 + j] += g[i] * g[j] * q } }
    }

    mutating func update(_ x: Double, _ y: Double, r: Double) {
        let R = r * r
        let yv = [x - s[0], y - s[1]]
        // S = H P H^T + R (2x2)
        let S00 = P[0] + R, S01 = P[1], S10 = P[4], S11 = P[5] + R
        let det = S00 * S11 - S01 * S10
        guard abs(det) > 1e-12 else { return }
        let i00 = S11 / det, i01 = -S01 / det, i10 = -S10 / det, i11 = S00 / det
        // K = P H^T S^-1  (4x2): P H^T = columns 0,1 of P
        var K = [Double](repeating: 0, count: 8)
        for r in 0..<4 {
            let a = P[r * 4 + 0], b = P[r * 4 + 1]
            K[r * 2 + 0] = a * i00 + b * i10
            K[r * 2 + 1] = a * i01 + b * i11
        }
        for r in 0..<4 { s[r] += K[r * 2] * yv[0] + K[r * 2 + 1] * yv[1] }
        // P = (I - K H) P
        var IKH = [Double](repeating: 0, count: 16)
        for i in 0..<4 { IKH[i * 4 + i] = 1 }
        for r in 0..<4 { IKH[r * 4 + 0] -= K[r * 2]; IKH[r * 4 + 1] -= K[r * 2 + 1] }
        P = mm(IKH, P)
        let v = hypot(s[2], s[3])
        if v > 30 { s[2] *= 30 / v; s[3] *= 30 / v }
    }

    private func mm(_ a: [Double], _ b: [Double]) -> [Double] {
        var o = [Double](repeating: 0, count: 16)
        for i in 0..<4 { for k in 0..<4 { let x = a[i * 4 + k]; if x == 0 { continue }; for j in 0..<4 { o[i * 4 + j] += x * b[k * 4 + j] } } }
        return o
    }
    private func tr(_ a: [Double]) -> [Double] {
        var o = [Double](repeating: 0, count: 16)
        for i in 0..<4 { for j in 0..<4 { o[j * 4 + i] = a[i * 4 + j] } }
        return o
    }
}

nonisolated final class SVTrack {
    let id: Int
    var kf: SVKalman
    var lastT: Double
    var bbox: [Double]
    var feat: [Double]?
    var featSum: [Double]?
    var featN = 0
    var hits = 1
    var confirmed = false

    init(id: Int, x: Double, y: Double, t: Double, bbox: [Double], feat: [Double]?) {
        self.id = id
        kf = SVKalman(x, y)
        lastT = t
        self.bbox = bbox
        if let feat { self.feat = feat; featSum = feat; featN = 1 }
    }

    func addFeat(_ f: [Double]?) {
        guard let f else { return }
        if feat == nil {
            feat = f; featSum = f; featN = 1
        } else {
            feat = zip(feat!, f).map { 0.9 * $0 + 0.1 * $1 }
            featSum = zip(featSum!, f).map { $0 + $1 }
            featN += 1
        }
    }

    var meanFeat: [Double]? { featN == 0 ? nil : featSum?.map { $0 / Double(featN) } }
}

/// Multi-player tracker in court feet (tracking.CourtTracker).
nonisolated final class SVCourtTracker {
    let calib: SVCalibration
    let H: SVHomography?
    let cfg: SVConfig
    private(set) var tracks: [SVTrack] = []
    private(set) var retired: [Int: SVTrack] = [:]
    private var next = 1
    private var lastT: Double?
    var lastClean: [Int: [Double]] = [:]

    init(calib: SVCalibration, cfg: SVConfig) {
        self.calib = calib
        self.cfg = cfg
        H = calib.homography()
    }

    var allTracks: [Int: SVTrack] {
        var d = retired
        for t in tracks { d[t.id] = t }
        return d
    }

    private func insideROI(_ u: Double, _ v: Double) -> Bool {
        let poly = calib.roi
        guard poly.count >= 3 else { return true }
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let xi = poly[i][0], yi = poly[i][1], xj = poly[j][0], yj = poly[j][1]
            if (yi > v) != (yj > v), u < (xj - xi) * (v - yi) / (yj - yi) + xi { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Returns (track id, detection, court xy) for each track matched this frame.
    func update(_ dets: [SVDetection], t: Double) -> [(Int, SVDetection, (Double, Double))] {
        guard let H else { return [] }
        let spec = calib.spec
        lastClean = [:]
        let dt = lastT == nil ? 0 : max(1e-3, t - lastT!)
        lastT = t

        var keep: [(SVDetection, (Double, Double))] = []
        for d in dets where !d.isBall {
            let c = H.apply(d.foot.0, d.foot.1)
            if spec.inBounds(c.0, c.1, margin: cfg.courtMarginFt), insideROI(d.foot.0, d.foot.1) { keep.append((d, c)) }
        }
        keep.sort { $0.0.conf > $1.0.conf }
        var filt: [(SVDetection, (Double, Double))] = []
        for (d, c) in keep where filt.allSatisfy({ hypot(c.0 - $0.1.0, c.1 - $0.1.1) > 1.2 || iou(d.box, $0.0.box) < 0.6 }) {
            filt.append((d, c))
        }
        keep = filt
        let feats = keep.map { $0.0.feat }

        for tr in tracks {
            if t - tr.lastT > 0.5 { tr.kf.s[2] *= pow(0.9, dt * 30); tr.kf.s[3] *= pow(0.9, dt * 30) }
            tr.kf.predict(dt)
        }

        var matches: [(Int, Int)] = []
        var unmatchedD = Array(keep.indices)
        var unmatchedT = Array(tracks.indices)
        let hi = unmatchedD.filter { keep[$0].0.conf >= 0.5 }
        let lo = unmatchedD.filter { keep[$0].0.conf < 0.5 }
        for stage in [hi, lo] {
            if stage.isEmpty || unmatchedT.isEmpty { continue }
            var C = [[Double]](repeating: [Double](repeating: 1e6, count: stage.count), count: unmatchedT.count)
            for (a, ti) in unmatchedT.enumerated() {
                let tr = tracks[ti]
                let age = t - tr.lastT
                let gate = cfg.gateFt + cfg.gateFtPerS * min(age, 1.5)
                for (b, di) in stage.enumerated() {
                    let (d, c) = keep[di]
                    let dist = hypot(c.0 - tr.kf.s[0], c.1 - tr.kf.s[1])
                    if dist > gate { continue }
                    let io = age < 0.5 ? iou(tr.bbox, d.box) : 0
                    let app = featureDistance(tr.feat, feats[di])
                    if feats[di] != nil, tr.featN >= 5, app > cfg.appHardGate { continue }
                    if age > 0.5, app > 0.6 { continue }
                    C[a][b] = cfg.wDist * dist / gate + cfg.wIou * (1 - io) + cfg.wApp * app
                }
            }
            var usedT = Set<Int>(), usedD = Set<Int>()
            for (a, b) in SVAssignment.solve(C) where C[a][b] < 1e5 {
                let ti = unmatchedT[a], di = stage[b]
                matches.append((ti, di))
                usedT.insert(ti); usedD.insert(di)
            }
            unmatchedT.removeAll { usedT.contains($0) }
            unmatchedD.removeAll { usedD.contains($0) }
        }

        var out: [(Int, SVDetection, (Double, Double))] = []
        for (ti, di) in matches {
            let tr = tracks[ti]
            let (d, c) = keep[di]
            tr.kf.update(c.0, c.1, r: d.conf > 0.5 ? 0.5 : 0.9)
            tr.lastT = t
            tr.bbox = d.box
            if let f = feats[di] { tr.addFeat(f); lastClean[tr.id] = f }
            tr.hits += 1
            if tr.hits >= cfg.confirmHits { tr.confirmed = true }
            out.append((tr.id, d, c))
        }
        let nAlive = tracks.filter { $0.confirmed && t - $0.lastT < 0.5 }.count
        for di in unmatchedD {
            if nAlive >= cfg.maxPlayers + 3 { break }
            let (d, c) = keep[di]
            let tr = SVTrack(id: next, x: c.0, y: c.1, t: t, bbox: d.box, feat: feats[di])
            next += 1
            tracks.append(tr)
            out.append((tr.id, d, c))
        }
        var alive: [SVTrack] = []
        for tr in tracks {
            if t - tr.lastT > cfg.maxLostS || (!tr.confirmed && t - tr.lastT > 0.4) {
                if tr.confirmed { retired[tr.id] = tr }
            } else {
                alive.append(tr)
            }
        }
        tracks = alive
        return out
    }
}

/// Picks the real ball out of noisy detections (ball.BallTracker).
nonisolated final class SVBallTracker {
    let cfg: SVConfig
    let scale: Double
    private var hist: [(t: Double, x: Double, y: Double, w: Double)] = []

    init(cfg: SVConfig, scale: Double) { self.cfg = cfg; self.scale = scale }

    private func predict(_ t: Double) -> (Double, Double)? {
        guard let last = hist.last else { return nil }
        if hist.count == 1 || t - last.t > 0.5 { return (last.x, last.y) }
        let recent = hist.suffix(6).filter { last.t - $0.t < 0.4 }
        if recent.count < 2 { return (last.x, last.y) }
        let ts = recent.map(\.t), xs = recent.map(\.x), ys = recent.map(\.y)
        let px = polyval(polyfit(ts, xs, 1), t)
        let py = polyval(polyfit(ts, ys, recent.count >= 4 ? 2 : 1), t)
        if !px.isFinite || !py.isFinite { return (last.x, last.y) }
        return (px, py)
    }

    func update(_ dets: [SVDetection], t: Double) -> SVDetection? {
        let balls = dets.filter(\.isBall)
        guard !balls.isEmpty else { return nil }
        let pred = predict(t)
        var best: SVDetection?
        var bestScore = -1e9
        for d in balls {
            var score = d.conf
            if let pred, let last = hist.last {
                let dt = max(1.0 / 60, t - last.t)
                let maxJump = max(3 * max(d.w, 8), cfg.ballGateRimWidths * scale * dt * 30)
                let dist = hypot(d.cx - pred.0, d.cy - pred.1)
                if dist > maxJump, dt < 0.5 { continue }
                score -= 0.5 * dist / maxJump
            }
            if score > bestScore { best = d; bestScore = score }
        }
        if best == nil {
            if hist.isEmpty || t - hist.last!.t > 0.5 { best = balls.max { $0.conf < $1.conf } } else { return nil }
        }
        hist.append((t, best!.cx, best!.cy, best!.w))
        if hist.count > 300 { hist = Array(hist.suffix(150)) }
        return best
    }

    /// Least-squares polynomial fit (numpy.polyfit), highest power first.
    private func polyfit(_ x: [Double], _ y: [Double], _ deg: Int) -> [Double] {
        let n = deg + 1
        var A = [Double](repeating: 0, count: n * n), b = [Double](repeating: 0, count: n)
        let x0 = x[0]
        for (xi, yi) in zip(x, y) {
            let xx = xi - x0
            var pw = [Double](repeating: 1, count: 2 * n)
            for k in 1..<(2 * n) { pw[k] = pw[k - 1] * xx }
            for r in 0..<n {
                b[r] += pw[r] * yi
                for c in 0..<n { A[r * n + c] += pw[r + c] }
            }
        }
        guard let c = SVHomography.solve(A, b, n: n) else { return [Double](repeating: .nan, count: n) }
        // c[k] multiplies (x - x0)^k; store with the offset so polyval can undo it
        return c + [x0]
    }

    private func polyval(_ c: [Double], _ t: Double) -> Double {
        guard let x0 = c.last else { return .nan }
        let xx = t - x0
        var s = 0.0, p = 1.0
        for k in 0..<(c.count - 1) { s += c[k] * p; p *= xx }
        return s
    }
}

/// Frame-by-frame recorder: tracks players and the ball and writes the GameLog
/// (pipeline.Pipeline.process_frame). Feed it every analysed camera frame.
nonisolated final class SVRecorder {
    let calib: SVCalibration
    let cfg: SVConfig
    let tracker: SVCourtTracker
    let ball: SVBallTracker
    private(set) var log: SVGameLog
    private var lastSampleT = -1e9

    init(calib: SVCalibration, cfg: SVConfig) {
        self.calib = calib
        self.cfg = cfg
        tracker = SVCourtTracker(calib: calib, cfg: cfg)
        let scale = calib.rims.isEmpty ? 30.0 : calib.rims.map(\.width_px).reduce(0, +) / Double(calib.rims.count)
        ball = SVBallTracker(cfg: cfg, scale: scale)
        log = SVGameLog()
        log.fps = cfg.processFPS
        log.image_size = calib.image_size
    }

    /// One analysed frame. Detections must already be in calibration pixels.
    func process(_ dets: [SVDetection], t: Double) {
        let fi = log.times.count
        log.times.append(SVMath.round(t, 4))
        log.ball.append(nil)
        for (tid, d, c) in tracker.update(dets, t: t) {
            var row = [Double(fi), SVMath.round(d.x1, 1), SVMath.round(d.y1, 1), SVMath.round(d.x2, 1), SVMath.round(d.y2, 1),
                       SVMath.round(c.0, 2), SVMath.round(c.1, 2), SVMath.round(d.conf, 2)]
            if d.wrists.count == 2 {
                for w in d.wrists { row += [SVMath.round(w.0, 1), SVMath.round(w.1, 1), SVMath.round(w.2, 2)] }
            }
            log.players[String(tid), default: []].append(row)
        }
        // jersey colour samples about 4 times a second (frame rate on a phone varies, so by time)
        if t - lastSampleT >= 0.25 {
            lastSampleT = t
            for (tid, f) in tracker.lastClean {
                log.feat_samples[String(tid), default: []].append([Double(fi)] + f.map { SVMath.round($0, 3) })
            }
        }
        if let b = ball.update(dets, t: t) {
            log.ball[fi] = [SVMath.round(b.cx, 1), SVMath.round(b.cy, 1), SVMath.round(b.w, 1), SVMath.round(b.conf, 2)]
        }
    }

    /// Mean jersey colour per track; call before analysing or saving.
    func syncFeats() {
        for (tid, tr) in tracker.allTracks {
            if let f = tr.meanFeat { log.feats[String(tid)] = SVFeat(mean: f.map { SVMath.round($0, 4) }, n: tr.featN) }
        }
        // the real analysis frame rate on this device
        if log.times.count > 1, let a = log.times.first, let b = log.times.last, b > a {
            log.fps = Double(log.times.count - 1) / (b - a)
        }
    }
}
