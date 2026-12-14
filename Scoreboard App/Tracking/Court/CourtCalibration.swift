import CoreGraphics
import Foundation

/// Court sizes and the named floor points you tap during court setup. Same as the
/// server's court.py, in feet: x along the length from baseline A, y across from the
/// sideline nearest the camera.
nonisolated struct CourtSpec: Sendable {
    let key: String
    let length: Double
    let width: Double
    let rimFromBaseline: Double
    let laneWidth: Double
    let ftLine: Double
    let threeRadius: Double
    let threeCorner: Double
    let cornerThreeLength: Double

    static let all: [String: CourtSpec] = [
        "ncaa": CourtSpec(key: "ncaa", length: 94, width: 50, rimFromBaseline: 5.25, laneWidth: 12, ftLine: 19,
                          threeRadius: 22.146, threeCorner: 21.65, cornerThreeLength: 9.86),
        "nba": CourtSpec(key: "nba", length: 94, width: 50, rimFromBaseline: 5.25, laneWidth: 16, ftLine: 19,
                         threeRadius: 23.75, threeCorner: 22, cornerThreeLength: 14),
        "highschool": CourtSpec(key: "highschool", length: 84, width: 50, rimFromBaseline: 5.25, laneWidth: 12, ftLine: 19,
                                threeRadius: 19.75, threeCorner: 19.75, cornerThreeLength: 5.25),
        "fiba": CourtSpec(key: "fiba", length: 91.86, width: 49.21, rimFromBaseline: 5.18, laneWidth: 16.08, ftLine: 18.87,
                          threeRadius: 22.15, threeCorner: 21.65, cornerThreeLength: 9.84),
    ]

    static func named(_ k: String) -> CourtSpec { all[k] ?? all["ncaa"]! }

    struct Landmark: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let x: Double
        let y: Double
    }

    /// The points people can actually find on a floor, nearest basket A first.
    var landmarks: [Landmark] {
        let L = length, W = width, c = W / 2, lw = laneWidth / 2
        func side(_ s: String, _ bx: Double, _ sg: Double) -> [Landmark] {
            let ft = bx + sg * ftLine
            return [
                Landmark(id: "\(s)_baseline_near_corner", title: "Basket \(s): corner, near sideline", x: bx, y: 0),
                Landmark(id: "\(s)_baseline_far_corner", title: "Basket \(s): corner, far sideline", x: bx, y: W),
                Landmark(id: "\(s)_lane_baseline_near", title: "Basket \(s): lane at baseline, near", x: bx, y: c - lw),
                Landmark(id: "\(s)_lane_baseline_far", title: "Basket \(s): lane at baseline, far", x: bx, y: c + lw),
                Landmark(id: "\(s)_ft_line_near", title: "Basket \(s): free-throw line, near end", x: ft, y: c - lw),
                Landmark(id: "\(s)_ft_line_far", title: "Basket \(s): free-throw line, far end", x: ft, y: c + lw),
                Landmark(id: "\(s)_three_top", title: "Basket \(s): top of the 3-point arc",
                         x: bx + sg * (rimFromBaseline + threeRadius), y: c),
            ]
        }
        return side("A", 0, 1) + [
            Landmark(id: "halfcourt_near", title: "Half-court line, near sideline", x: L / 2, y: 0),
            Landmark(id: "halfcourt_far", title: "Half-court line, far sideline", x: L / 2, y: W),
            Landmark(id: "center_court", title: "Center of the court", x: L / 2, y: c),
        ] + side("B", L, -1)
    }

    func landmark(_ id: String) -> Landmark? { landmarks.first { $0.id == id } }

    /// Court lines as polylines in feet (for drawing the fitted court back onto the picture).
    var lines: [[CGPoint]] {
        let L = length, W = width, c = W / 2, lw = laneWidth / 2
        var segs: [[CGPoint]] = [
            [CGPoint(x: 0, y: 0), CGPoint(x: L, y: 0)], [CGPoint(x: 0, y: W), CGPoint(x: L, y: W)],
            [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: W)], [CGPoint(x: L, y: 0), CGPoint(x: L, y: W)],
            [CGPoint(x: L / 2, y: 0), CGPoint(x: L / 2, y: W)],
        ]
        for (bx, sg) in [(0.0, 1.0), (L, -1.0)] {
            let ft = bx + sg * ftLine, rx = bx + sg * rimFromBaseline, cl = bx + sg * cornerThreeLength
            segs.append([CGPoint(x: bx, y: c - lw), CGPoint(x: ft, y: c - lw), CGPoint(x: ft, y: c + lw), CGPoint(x: bx, y: c + lw)])
            segs.append([CGPoint(x: bx, y: c - threeCorner), CGPoint(x: cl, y: c - threeCorner)])
            segs.append([CGPoint(x: bx, y: c + threeCorner), CGPoint(x: cl, y: c + threeCorner)])
            let a0 = asin(min(1, threeCorner / threeRadius))
            segs.append(stride(from: -a0, through: a0, by: a0 / 20).map {
                CGPoint(x: rx + sg * threeRadius * cos($0), y: c + threeRadius * sin($0))
            })
        }
        segs.append(stride(from: 0.0, through: 2 * .pi, by: .pi / 24).map {
            CGPoint(x: L / 2 + 6 * cos($0), y: c + 6 * sin($0))
        })
        return segs
    }
}

/// What the server stores as calibration.json. Built on the iPad by tapping the court.
nonisolated struct CourtCalibration: Codable, Sendable, Equatable {
    struct Rim: Codable, Sendable, Equatable {
        var cx: Double
        var cy: Double
        var width_px: Double
        var court_index: Int
    }

    var court: String = "ncaa"
    var image_size: [Int] = [1920, 1080]
    var points: [String: [Double]] = [:]
    var rims: [Rim] = []
    var roi: [[Double]] = []

    var ready: Bool { points.count >= 4 }

    /// Floor homography (image pixels -> court feet), or nil with fewer than 4 points.
    func homography() -> Homography? {
        let spec = CourtSpec.named(court)
        var src: [CGPoint] = [], dst: [CGPoint] = []
        for (name, uv) in points where uv.count == 2 {
            guard let lm = Self.floorPoint(name, spec) else { continue }
            src.append(CGPoint(x: uv[0], y: uv[1]))
            dst.append(lm)
        }
        return Homography.fit(from: src, to: dst)
    }

    /// Mean distance (feet) between the tapped points and where the fit puts them. Under ~1 ft is good.
    func errorFeet() -> Double? {
        guard let H = homography() else { return nil }
        let spec = CourtSpec.named(court)
        var errs: [Double] = []
        for (name, uv) in points where uv.count == 2 {
            guard let lm = Self.floorPoint(name, spec) else { continue }
            let p = H.apply(CGPoint(x: uv[0], y: uv[1]))
            errs.append(hypot(p.x - lm.x, p.y - lm.y))
        }
        return errs.isEmpty ? nil : errs.reduce(0, +) / Double(errs.count)
    }

    /// A named landmark, or a plain floor point written "xy:<x feet>,<y feet>" (automatic setup uses these).
    static func floorPoint(_ name: String, _ spec: CourtSpec) -> CGPoint? {
        if let lm = spec.landmark(name) { return CGPoint(x: lm.x, y: lm.y) }
        guard name.hasPrefix("xy:") else { return nil }
        let parts = name.dropFirst(3).split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : nil
    }

    /// Calibration for the same camera spot, as last saved on this device.
    static var saved: CourtCalibration? {
        get {
            guard let d = UserDefaults.standard.data(forKey: "courtCalibration") else { return nil }
            return try? JSONDecoder().decode(CourtCalibration.self, from: d)
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "courtCalibration")
        }
    }
}

/// 3x3 projective transform fitted by least squares (normalised DLT with h33 = 1).
nonisolated struct Homography: Sendable {
    var m: [Double]   // row-major 3x3

    func apply(_ p: CGPoint) -> CGPoint {
        let w = m[6] * p.x + m[7] * p.y + m[8]
        guard abs(w) > 1e-12 else { return CGPoint(x: CGFloat.nan, y: CGFloat.nan) }
        return CGPoint(x: (m[0] * p.x + m[1] * p.y + m[2]) / w, y: (m[3] * p.x + m[4] * p.y + m[5]) / w)
    }

    var inverse: Homography? {
        let a = m
        let det = a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6])
        guard abs(det) > 1e-15 else { return nil }
        let inv = [
            (a[4] * a[8] - a[5] * a[7]) / det, (a[2] * a[7] - a[1] * a[8]) / det, (a[1] * a[5] - a[2] * a[4]) / det,
            (a[5] * a[6] - a[3] * a[8]) / det, (a[0] * a[8] - a[2] * a[6]) / det, (a[2] * a[3] - a[0] * a[5]) / det,
            (a[3] * a[7] - a[4] * a[6]) / det, (a[1] * a[6] - a[0] * a[7]) / det, (a[0] * a[4] - a[1] * a[3]) / det,
        ]
        return Homography(m: inv)
    }

    static func fit(from src: [CGPoint], to dst: [CGPoint]) -> Homography? {
        guard src.count >= 4, src.count == dst.count else { return nil }
        // normalise both point sets for numerical stability
        func norm(_ p: [CGPoint]) -> (pts: [CGPoint], T: [Double]) {
            let cx = p.map(\.x).reduce(0, +) / Double(p.count), cy = p.map(\.y).reduce(0, +) / Double(p.count)
            let d = p.map { hypot($0.x - cx, $0.y - cy) }.reduce(0, +) / Double(p.count)
            let s = d > 1e-9 ? sqrt(2) / d : 1
            return (p.map { CGPoint(x: ($0.x - cx) * s, y: ($0.y - cy) * s) }, [s, 0, -s * cx, 0, s, -s * cy, 0, 0, 1])
        }
        let (a, Ta) = norm(src), (b, Tb) = norm(dst)
        // A h = r  (8 unknowns), solved via normal equations
        var AtA = [Double](repeating: 0, count: 64), Atr = [Double](repeating: 0, count: 8)
        for (p, q) in zip(a, b) {
            let rows: [([Double], Double)] = [
                ([p.x, p.y, 1, 0, 0, 0, -q.x * p.x, -q.x * p.y], q.x),
                ([0, 0, 0, p.x, p.y, 1, -q.y * p.x, -q.y * p.y], q.y),
            ]
            for (r, v) in rows {
                for i in 0..<8 {
                    Atr[i] += r[i] * v
                    for j in 0..<8 { AtA[i * 8 + j] += r[i] * r[j] }
                }
            }
        }
        guard let h = solve(AtA, Atr, n: 8) else { return nil }
        let Hn = h + [1]
        // H = Tb^-1 * Hn * Ta
        guard let TbInv = Homography(m: Tb).inverse else { return nil }
        let H = mul(TbInv.m, mul(Hn, Ta))
        let s = H[8]
        guard abs(s) > 1e-12 else { return nil }
        return Homography(m: H.map { $0 / s })
    }

    private static func mul(_ a: [Double], _ b: [Double]) -> [Double] {
        var o = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { o[i * 3 + j] += a[i * 3 + k] * b[k * 3 + j] } } }
        return o
    }

    /// Gaussian elimination with partial pivoting.
    private static func solve(_ A: [Double], _ b: [Double], n: Int) -> [Double]? {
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

extension CourtCalibration {
    /// How a finished setup relates to the court finder's guess: "confirmed" (Looks right, no dots moved),
    /// "dragged" (started from the guess, some dots moved) or "manual" (no guess).
    func labelKind(from guess: CourtCalibration?) -> String {
        guard let guess else { return "manual" }
        let shared = points.keys.filter { guess.points[$0] != nil }
        guard !shared.isEmpty else { return "manual" }
        let moved = shared.contains { k in
            let a = points[k]!, b = guess.points[k]!
            return a.count < 2 || b.count < 2 || hypot(a[0] - b[0], a[1] - b[1]) > 2
        }
        return moved ? "dragged" : "confirmed"
    }
}
