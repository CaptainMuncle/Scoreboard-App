import CoreGraphics
import Foundation

/// Live makes and misses on the device, from the ball's path past a rim. Same idea as the
/// server's shot detector: the ball rises above the rim near it, then drops through the
/// rim's width (make) or doesn't (miss). Works with no server and no Wi-Fi.
nonisolated final class OnDeviceShotTracker {
    struct Shot: Sendable, Identifiable {
        let id = UUID()
        let t: Double
        let made: Bool
        let rim: Int
    }

    private struct Rim { var cx: Double; var cy: Double; var w: Double; var index: Int }
    private var rims: [Rim] = []
    private var hist: [(t: Double, x: Double, y: Double)] = []
    private var active: (rim: Rim, start: Double)?
    private var lastCross: (t: Double, inBand: Bool)?
    private var cooldownUntil = 0.0
    private var droppedBelowSinceShot = true

    var onShot: ((Shot) -> Void)?

    /// Rims in calibration pixels, scaled to the size of the frames being analysed.
    func setRims(_ cal: CourtCalibration?, frameSize: CGSize) {
        guard let cal, cal.image_size.count == 2, cal.image_size[0] > 0 else { rims = []; return }
        let k = Double(frameSize.width) / Double(cal.image_size[0])
        rims = cal.rims.map { Rim(cx: $0.cx * k, cy: $0.cy * k, w: $0.width_px * k, index: $0.court_index) }
    }

    var hasRims: Bool { !rims.isEmpty }

    /// Feed one analysed frame: time in seconds and the ball's centre (nil if not seen).
    func update(t: Double, ball: CGPoint?) {
        guard let b = ball else { return }
        let x = Double(b.x), y = Double(b.y)
        let prev = hist.last
        hist.append((t, x, y))
        hist.removeAll { t - $0.t > 3 }

        if let a = active {
            let r = a.rim
            if let p = prev, t - p.t < 0.6, p.y <= r.cy, y > r.cy {
                let f = (r.cy - p.y) / max(1e-6, y - p.y)
                let xc = p.x + f * (x - p.x)
                lastCross = (t, abs(xc - r.cx) < 0.55 * r.w)
            }
            // a make keeps the ball centred under the rim (the net) for a moment
            if let c = lastCross, c.inBand, t - c.t < 0.35, y < r.cy + 1.6 * r.w, abs(x - r.cx) > 1.1 * r.w {
                lastCross = (c.t, false)
            }
            let done = y > r.cy + 2.0 * r.w || abs(x - r.cx) > 9 * r.w || t - a.start > 3.0
            if done {
                let made = lastCross?.inBand ?? false
                onShot?(Shot(t: a.start, made: made, rim: r.index))
                active = nil
                lastCross = nil
                cooldownUntil = t + 0.7
                droppedBelowSinceShot = false
            }
            return
        }
        for r in rims where y > r.cy + 0.5 * r.w { _ = r; droppedBelowSinceShot = true }
        guard t > cooldownUntil, droppedBelowSinceShot else { return }
        for r in rims where abs(x - r.cx) < 7 * r.w && y < r.cy - 0.6 * r.w {
            // the ball has to be moving (not held up high by someone standing under the rim)
            if let p = prev, t - p.t < 0.5 {
                let speed = hypot(x - p.x, y - p.y) / max(1e-3, t - p.t)
                guard speed > 2 * r.w else { continue }
            } else { continue }
            active = (r, t)
            lastCross = nil
            break
        }
    }

    func reset() {
        hist = []
        active = nil
        lastCross = nil
        cooldownUntil = 0
        droppedBelowSinceShot = true
    }
}
