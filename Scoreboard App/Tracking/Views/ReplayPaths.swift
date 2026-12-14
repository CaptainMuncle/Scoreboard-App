import SwiftUI

/// Draws the replay's moves the way the Play Creator draws actions:
///  • every line goes from where a player starts to the exact spot they stop on
///  • the line's look says what it is: cut solid, dribble dots, pass a wave, screen a T,
///    shot dashed into a ring at the rim (red ✕ on a miss)
///  • an equilateral arrowhead whose tip sits exactly on the end spot
///  • a move that's running shows the part already run faded and the rest solid
///  • coming-up moves get a ring at their end that ticks down like a clock (inside ring next,
///    the one after it just outside)
///  • the team without the ball draws thinner and lighter
enum ReplayPaths {
    /// Which part of a player's window a move is in.
    enum State: Equatable { case past(Int), running, future(Int) }

    struct Shown {
        let move: ReplayMotion.Move
        let state: State
        let color: Color
        let width: CGFloat
        let ball: Bool
    }

    /// Path line width in feet (thinner than court lines), as in the Play Creator.
    static let pathWidthFt = 0.22
    static let defenseWidthFt = 0.15

    /// Everything to draw at time t, oldest first so the newest sits on top.
    static func shown(_ m: ReplayMotion, at t: Double, ftPx: CGFloat, teams: [Int: Int],
                      selected: Int?, showDone: Bool) -> [Shown] {
        var out: [Shown] = []
        let offense = m.offense(at: t)
        for (key, list) in m.moves.sorted(by: { $0.key < $1.key }) {
            let team = teams[key] ?? 2
            guard team != 2, selected == nil || selected == key else { continue }
            let focus = selected == key
            let defense = offense != nil && team != offense
            let w = m.window(list, at: t, past: showDone ? (focus ? 3 : 1) : 0, future: focus ? 3 : 1,
                             memory: focus ? 6 : 1.5, horizon: focus ? 6 : 2.5)
            let base = teamColor(team).opacity(defense ? 0.6 : 1)
            let lw = max(defense ? 1.2 : 1.6, (defense ? defenseWidthFt : pathWidthFt) * ftPx) * (focus ? 1.5 : 1)
            for (i, r) in w.past.enumerated().reversed() {
                out.append(Shown(move: r, state: .past(i), color: base.opacity([0.7, 0.45, 0.28][min(i, 2)]), width: lw, ball: false))
            }
            for r in w.running { out.append(Shown(move: r, state: .running, color: base, width: lw, ball: false)) }
            for (k, r) in w.future.enumerated() {
                out.append(Shown(move: r, state: .future(k), color: base.opacity(1 - 0.15 * Double(k)), width: lw, ball: false))
            }
        }
        // The ball's passes and shots (only the selected player's when one is picked).
        let ballList = selected.map { s in m.ballMoves.filter { $0.key == s || $0.to == s } } ?? m.ballMoves
        let w = m.window(ballList, at: t, past: showDone ? 1 : 0, future: 1, memory: 1, horizon: 2)
        let lw = max(1.6, pathWidthFt * ftPx)
        for (i, r) in w.past.enumerated() { out.append(Shown(move: r, state: .past(i), color: Theme.accent.opacity(0.6), width: lw, ball: true)) }
        for r in w.running { out.append(Shown(move: r, state: .running, color: Theme.accent, width: lw, ball: true)) }
        for (k, r) in w.future.enumerated() { out.append(Shown(move: r, state: .future(k), color: Theme.accent, width: lw, ball: true)) }
        return out
    }

    /// Draws the moves under the players.
    static func draw(_ ctx: GraphicsContext, _ m: ReplayMotion, at t: Double, map: (Double, Double) -> CGPoint,
                     teams: [Int: Int], selected: Int?, showDone: Bool) {
        let ftPx = map(1, 0).x - map(0, 0).x
        let behind = Color.white.opacity(0.18)
        for s in shown(m, at: t, ftPx: ftPx, teams: teams, selected: selected, showDone: showDone) {
            let pts = s.move.path.map { map($0.x, $0.y) }
            // A pass stops at the edge of the receiver's dot, like the Play Creator.
            let trim = s.move.kind == .pass || s.move.kind == .handoff ? (m.radius + 0.35) * ftPx : 0
            let split: (Double, Color)? = s.state == .running && !s.ball ? (s.move.progress(at: t), behind) : nil
            drawMove(ctx, kind: s.move.kind, points: pts, color: s.color, made: s.move.made,
                     split: split, lw: s.width, ftPx: ftPx, trimEnd: trim)
            if case .future(let k) = s.state, let tip = pts.last, !s.ball {
                drawTimingRing(ctx, at: tip, order: k + 1, remaining: (s.move.t0 - t) / 2, color: s.color, ftPx: ftPx)
            }
        }
    }

    /// The move under a tap, if one is close enough (a player's line wins over the ball's).
    static func hit(_ m: ReplayMotion, at t: Double, loc: CGPoint, map: (Double, Double) -> CGPoint,
                    teams: [Int: Int], selected: Int?, showDone: Bool) -> ReplayMotion.Move? {
        let ftPx = map(1, 0).x - map(0, 0).x
        var best: (ReplayMotion.Move, CGFloat)?
        for s in shown(m, at: t, ftPx: ftPx, teams: teams, selected: selected, showDone: showDone) where !s.ball {
            let d = ScreenLine(s.move.path.map { map($0.x, $0.y) }).distance(to: loc)
            if d < 14, d < (best?.1 ?? .infinity) { best = (s.move, d) }
        }
        return best?.0
    }

    // MARK: One move

    static func drawMove(_ ctx: GraphicsContext, kind: ReplayMotion.Move.Kind, points: [CGPoint], color: Color,
                         made: Bool = true, split: (fraction: Double, behind: Color)? = nil,
                         lw: CGFloat, ftPx: CGFloat, trimEnd: CGFloat = 0) {
        let full = ScreenLine(points)
        guard full.length > 3 else { return }
        let arrowLen = max(7, 1.73 * ftPx), arrowHalf = arrowLen * 0.578
        let ring = max(3.5, 0.9 * ftPx)
        let tipS = full.length - min(trimEnd, full.length * 0.4)
        let tip = full.at(tipS).p
        let back = full.at(max(tipS - max(2, 0.6 * ftPx), 0)).p
        var dir = CGPoint(x: tip.x - back.x, y: tip.y - back.y)
        let dl = hypot(dir.x, dir.y)
        dir = dl > 0 ? CGPoint(x: dir.x / dl, y: dir.y / dl) : CGPoint(x: 0, y: -1)
        let bodyEnd: CGFloat = switch kind {
        case .cut, .pass, .dribble: tipS - arrowLen + 0.5
        case .shot: tipS - ring
        case .handoff: tipS - max(2.5, 0.6 * ftPx)
        case .screen: tipS
        }
        let body = ScreenLine(full.slice(0, max(bodyEnd, 0.5)))
        if let split {
            let s = CGFloat(min(max(split.fraction, 0), 1)) * full.length
            drawBody(ctx, kind, body, from: 0, to: s, color: split.behind, lw: lw, ftPx: ftPx)
            drawBody(ctx, kind, body, from: s, to: body.length, color: color, lw: lw, ftPx: ftPx)
        } else {
            drawBody(ctx, kind, body, from: 0, to: body.length, color: color, lw: lw, ftPx: ftPx)
        }
        // The end: arrowhead, screen bar, handoff bars or the shot's ring.
        let n = CGPoint(x: -dir.y, y: dir.x)
        let shading = GraphicsContext.Shading.color(color)
        switch kind {
        case .cut, .pass, .dribble:
            let base = CGPoint(x: tip.x - dir.x * arrowLen, y: tip.y - dir.y * arrowLen)
            var a = Path()
            a.move(to: tip)
            a.addLine(to: CGPoint(x: base.x + n.x * arrowHalf, y: base.y + n.y * arrowHalf))
            a.addLine(to: CGPoint(x: base.x - n.x * arrowHalf, y: base.y - n.y * arrowHalf))
            a.closeSubpath()
            ctx.fill(a, with: shading)
        case .screen:
            let h = max(5, 1.25 * ftPx)
            var bar = Path()
            bar.move(to: CGPoint(x: tip.x + n.x * h, y: tip.y + n.y * h))
            bar.addLine(to: CGPoint(x: tip.x - n.x * h, y: tip.y - n.y * h))
            ctx.stroke(bar, with: shading, style: StrokeStyle(lineWidth: lw * 1.7, lineCap: .round))
        case .handoff:
            let h = max(4.5, 1.1 * ftPx)
            for k in [0, max(2.5, 0.6 * ftPx)] {
                let c = CGPoint(x: tip.x - dir.x * k, y: tip.y - dir.y * k)
                var bar = Path()
                bar.move(to: CGPoint(x: c.x + n.x * h, y: c.y + n.y * h))
                bar.addLine(to: CGPoint(x: c.x - n.x * h, y: c.y - n.y * h))
                ctx.stroke(bar, with: shading, style: StrokeStyle(lineWidth: lw * 1.3, lineCap: .round))
            }
        case .shot:
            let rect = CGRect(x: tip.x - ring, y: tip.y - ring, width: 2 * ring, height: 2 * ring)
            ctx.stroke(Path(ellipseIn: rect), with: made ? shading : .color(Theme.stop), lineWidth: lw)
            if !made {
                let k = ring * 0.55
                var x = Path()
                x.move(to: CGPoint(x: tip.x - k, y: tip.y - k)); x.addLine(to: CGPoint(x: tip.x + k, y: tip.y + k))
                x.move(to: CGPoint(x: tip.x + k, y: tip.y - k)); x.addLine(to: CGPoint(x: tip.x - k, y: tip.y + k))
                ctx.stroke(x, with: .color(Theme.stop), lineWidth: lw * 0.8)
            }
        }
    }

    private static func drawBody(_ ctx: GraphicsContext, _ kind: ReplayMotion.Move.Kind, _ body: ScreenLine,
                                 from s0: CGFloat, to s1: CGFloat, color: Color, lw: CGFloat, ftPx: CGFloat) {
        let s1 = min(s1, body.length)
        guard s1 > s0 else { return }
        let shading = GraphicsContext.Shading.color(color)
        let round = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
        switch kind {
        case .cut, .screen:
            ctx.stroke(ScreenLine.path(body.slice(s0, s1)), with: shading, style: round)
        case .pass:
            // A smooth wave that settles into a straight line at both ends.
            let amp = max(1.4, 0.34 * ftPx), wave = max(9, 2.2 * ftPx), ramp = max(3, 0.9 * ftPx)
            var pts: [CGPoint] = []
            var s = s0
            while s <= s1 {
                let (p, tan) = body.at(s)
                let env = max(0, min(1, s / ramp, (body.length - s) / ramp))
                let off = amp * sin(2 * .pi * s / wave) * env
                pts.append(CGPoint(x: p.x - tan.y * off, y: p.y + tan.x * off))
                s += 1.5
            }
            pts.append(body.at(s1).p)
            ctx.stroke(ScreenLine.path(pts), with: shading, style: round)
        case .dribble, .handoff:
            // Little dots: the bounces of the dribble.
            let r = max(1.1, 0.21 * ftPx), step = max(5, 0.8 * ftPx)
            var s = max(3, ftPx)
            while s <= body.length - 1 {
                if s >= s0 && s < s1 {
                    let c = body.at(s).p
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: shading)
                }
                s += step
            }
        case .shot:
            let on = max(3.5, 0.9 * ftPx), off = max(2.5, 0.55 * ftPx)
            ctx.stroke(ScreenLine.path(body.slice(s0, s1)), with: shading,
                       style: StrokeStyle(lineWidth: lw, lineCap: .round, dash: [on, off], dashPhase: s0))
        }
    }

    /// A ring around the end of an upcoming move that ticks down like a clock: full two
    /// seconds before the move starts, gone when it starts.
    static func drawTimingRing(_ ctx: GraphicsContext, at c: CGPoint, order: Int, remaining: Double, color: Color, ftPx: CGFloat) {
        let radius = max(8, 1.75 * ftPx) + CGFloat(order - 1) * max(2.5, 0.5 * ftPx)
        let lw = max(1.2, 0.3 * ftPx)
        let full = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
        ctx.stroke(full, with: .color(color.opacity(0.18)), lineWidth: lw)
        let fraction = min(max(remaining, 0), 1)
        guard fraction > 0.005 else { return }
        var arc = Path()
        arc.addArc(center: c, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        ctx.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: lw, lineCap: .round))
    }
}

/// A screen polyline measured by arc length.
struct ScreenLine {
    let points: [CGPoint]
    let cumulative: [CGFloat]
    var length: CGFloat { cumulative.last ?? 0 }

    init(_ points: [CGPoint]) {
        self.points = points
        var cum: [CGFloat] = [0]
        for (a, b) in zip(points, points.dropFirst()) { cum.append(cum[cum.count - 1] + hypot(b.x - a.x, b.y - a.y)) }
        cumulative = cum
    }

    /// Point and unit tangent at arc length s.
    func at(_ s: CGFloat) -> (p: CGPoint, t: CGPoint) {
        guard points.count > 1 else { return (points.first ?? .zero, CGPoint(x: 0, y: 1)) }
        let s = min(max(s, 0), length)
        var lo = 1, hi = cumulative.count - 1
        while lo < hi { let m = (lo + hi) / 2; if cumulative[m] < s { lo = m + 1 } else { hi = m } }
        let a = points[lo - 1], b = points[lo]
        let seg = cumulative[lo] - cumulative[lo - 1]
        let f = seg > 0 ? (s - cumulative[lo - 1]) / seg : 0
        let d = hypot(b.x - a.x, b.y - a.y)
        let tan = d > 0 ? CGPoint(x: (b.x - a.x) / d, y: (b.y - a.y) / d) : CGPoint(x: 0, y: 1)
        return (CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f), tan)
    }

    /// The piece between arc lengths s0 and s1.
    func slice(_ s0: CGFloat, _ s1: CGFloat) -> [CGPoint] {
        guard s1 > s0, points.count > 1 else { return [] }
        var out = [at(s0).p]
        for (i, p) in points.enumerated() where cumulative[i] > s0 && cumulative[i] < s1 { out.append(p) }
        out.append(at(s1).p)
        return out
    }

    func distance(to q: CGPoint) -> CGFloat {
        guard points.count > 1 else { return points.first.map { hypot($0.x - q.x, $0.y - q.y) } ?? .infinity }
        var best = CGFloat.infinity
        for (a, b) in zip(points, points.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
            let u = len2 > 0 ? min(1, max(0, ((q.x - a.x) * dx + (q.y - a.y) * dy) / len2)) : 0
            best = min(best, hypot(q.x - (a.x + dx * u), q.y - (a.y + dy * u)))
        }
        return best
    }

    static func path(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: first)
        for q in pts.dropFirst() { p.addLine(to: q) }
        return p
    }
}
