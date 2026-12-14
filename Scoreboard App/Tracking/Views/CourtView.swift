import SwiftUI

// MARK: - Court lines

/// Court markings as polylines, in half-court feet: `x` = across (0…width),
/// `y` = depth out from the baseline. The same lines are reused for both ends.
nonisolated enum CourtLines {
    static func half(_ c: CourtGeometry) -> [[CGPoint]] {
        let mid = c.width / 2
        let lane = c.laneWidth / 2
        var lines: [[CGPoint]] = []
        // lane
        lines.append([CGPoint(x: mid - lane, y: 0), CGPoint(x: mid - lane, y: c.ftLineFromBaseline),
                      CGPoint(x: mid + lane, y: c.ftLineFromBaseline), CGPoint(x: mid + lane, y: 0)])
        // free-throw circle
        lines.append(circle(cx: mid, cy: c.ftLineFromBaseline, r: 6))
        // backboard
        lines.append([CGPoint(x: mid - 3, y: 4), CGPoint(x: mid + 3, y: 4)])
        // rim
        lines.append(circle(cx: mid, cy: c.rimFromBaseline, r: 0.75))
        // restricted arc
        lines.append(arc(cx: mid, cy: c.rimFromBaseline, r: 4, from: 0, to: .pi))
        // three-point line: straight corners, then the arc
        var three: [CGPoint] = [CGPoint(x: mid - c.threeCorner, y: 0)]
        let steps = 80
        for i in 0...steps {
            let dx = -c.threeCorner + 2 * c.threeCorner * Double(i) / Double(steps)
            let dy = (c.threeRadius * c.threeRadius - dx * dx).squareRoot()
            let depth = max(c.cornerThreeLength, c.rimFromBaseline + dy)
            three.append(CGPoint(x: mid + dx, y: depth))
        }
        three.append(CGPoint(x: mid + c.threeCorner, y: 0))
        lines.append(three)
        return lines
    }

    static func circle(cx: Double, cy: Double, r: Double) -> [CGPoint] {
        arc(cx: cx, cy: cy, r: r, from: 0, to: 2 * .pi)
    }

    static func arc(cx: Double, cy: Double, r: Double, from a0: Double, to a1: Double) -> [CGPoint] {
        (0...48).map { i in
            let a = a0 + (a1 - a0) * Double(i) / 48
            return CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
        }
    }
}

private let floorColor = Color(red: 0.13, green: 0.10, blue: 0.07)
private let lineColor = Color.white.opacity(0.35)

/// Team colors used on every court drawing: your team white, opponent blue, refs grey.
func teamColor(_ team: Int?) -> Color {
    switch team {
    case 0: Theme.home
    case 1: Theme.away
    default: .gray
    }
}

// MARK: - Half court (shot chart)

/// One half court with the basket at the top. Shots from both ends are folded onto it.
struct HalfCourtView<Overlay: View>: View {
    let court: CourtGeometry
    @ViewBuilder var overlay: (_ toScreen: @escaping (Double, Double) -> CGPoint) -> Overlay

    private var depth: Double { min(court.length / 2, 35) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let map: (Double, Double) -> CGPoint = { across, d in
                CGPoint(x: across / court.width * size.width, y: d / depth * size.height)
            }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for line in CourtLines.half(court) {
                        var p = Path()
                        p.addLines(line.map { map($0.x, $0.y) })
                        ctx.stroke(p, with: .color(lineColor), lineWidth: 1.5)
                    }
                    ctx.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(lineColor), lineWidth: 2)
                }
                overlay(map)
            }
        }
        .aspectRatio(court.width / depth, contentMode: .fit)
        .background(floorColor, in: .rect(cornerRadius: 12))
        .clipShape(.rect(cornerRadius: 12))
    }
}

/// Makes as filled circles, misses as ✕. Tapping a shot reports it.
struct ShotChartView: View {
    let court: CourtGeometry
    let shots: [ReportEvent]
    var selected: ReportEvent.ID?
    var onTap: (ReportEvent) -> Void = { _ in }

    var body: some View {
        HalfCourtView(court: court) { map in
            ForEach(shots.filter { $0.x != nil && !$0.isFreeThrow }) { shot in
                let h = court.halfCourt(x: shot.x ?? 0, y: shot.y ?? 0, basket: shot.basket)
                let p = map(h.across, h.depth)
                ShotMark(made: shot.made, color: teamColor(shot.team), highlighted: shot.id == selected)
                    .position(p)
                    .onTapGesture { onTap(shot) }
                    .accessibilityElement()
                    .accessibilityLabel("\(StatFormat.eventTitle(shot)) at \(StatFormat.clock(shot.t))")
                    .accessibilityAddTraits(.isButton)
            }
        }
    }
}

private struct ShotMark: View {
    let made: Bool
    let color: Color
    var highlighted = false

    var body: some View {
        ZStack {
            if made {
                Circle().fill(Theme.go).frame(width: 14, height: 14)
                Circle().stroke(color, lineWidth: 2).frame(width: 14, height: 14)
            } else {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(Theme.stop)
            }
            if highlighted {
                Circle().stroke(Theme.amber, lineWidth: 3).frame(width: 26, height: 26)
            }
        }
        // generous tap area
        .frame(width: 30, height: 30)
        .contentShape(Rectangle())
    }
}

// MARK: - Full court (replay)

/// The whole floor, near sideline at the bottom (as the camera sees it).
struct FullCourtView<Overlay: View>: View {
    let court: CourtGeometry
    @ViewBuilder var overlay: (_ toScreen: @escaping (Double, Double) -> CGPoint) -> Overlay

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let map: (Double, Double) -> CGPoint = { x, y in
                CGPoint(x: x / court.length * size.width, y: size.height - y / court.width * size.height)
            }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for line in CourtLines.half(court) {
                        // basket A (left) and basket B (right, rotated 180°)
                        for end in 0...1 {
                            var p = Path()
                            p.addLines(line.map { pt in
                                end == 0 ? map(pt.y, pt.x) : map(court.length - pt.y, court.width - pt.x)
                            })
                            ctx.stroke(p, with: .color(lineColor), lineWidth: 1.2)
                        }
                    }
                    var half = Path()
                    half.addLines([map(court.length / 2, 0), map(court.length / 2, court.width)])
                    ctx.stroke(half, with: .color(lineColor), lineWidth: 1.2)
                    var center = Path()
                    center.addLines(CourtLines.circle(cx: court.length / 2, cy: court.width / 2, r: 6).map { map($0.x, $0.y) })
                    ctx.stroke(center, with: .color(lineColor), lineWidth: 1.2)
                    ctx.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(lineColor), lineWidth: 2)
                }
                overlay(map)
            }
        }
        .aspectRatio(court.length / court.width, contentMode: .fit)
        .background(floorColor, in: .rect(cornerRadius: 10))
        .clipShape(.rect(cornerRadius: 10))
    }
}
