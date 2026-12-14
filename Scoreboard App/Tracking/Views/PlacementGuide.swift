import CoreMotion
import Observation
import SwiftUI

/// Reads the phone's angle and shake for the placement guide (level, aimed a little down, on a tripod).
@MainActor @Observable
final class PlacementSensor {
    /// Sideways (landscape).
    var sideways = false
    /// Degrees off level (0 = horizon straight).
    var levelOff = 0.0
    /// Degrees the camera looks down (positive = down).
    var lookingDown = 0.0
    /// Still for the last couple of seconds (on a tripod or propped up).
    var steady = false

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var shake: [Double] = []

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 15
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated { self?.update(m) }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }

    private func update(_ m: CMDeviceMotion) {
        let g = m.gravity
        sideways = abs(g.x) > abs(g.y)
        // landscape: level when gravity points straight along the long side
        levelOff = atan2(g.y, abs(g.x)) * 180 / .pi
        // the camera looks out of the back (-z): looking down tips gravity toward -z
        lookingDown = asin(max(-1, min(1, -g.z))) * 180 / .pi
        let r = m.rotationRate
        shake.append((r.x * r.x + r.y * r.y + r.z * r.z).squareRoot())
        if shake.count > 30 { shake.removeFirst(shake.count - 30) }
        steady = shake.count >= 30 && (shake.max() ?? 1) < 0.08
    }
}

/// Before a game: tells the coach exactly where to put the phone and checks it live,
/// the way fixed-camera systems get their accuracy (same spot, same angle, whole court, every game).
struct PlacementGuide: View {
    @EnvironmentObject var game: GameModel
    @State private var sensor = PlacementSensor()
    var onDone: () -> Void
    var onCheckCourt: () -> Void

    private var courtOK: Bool { game.calibration?.ready == true || game.placement.court == .found }

    private var checks: [(String, Bool, String)] {
        [
            ("Sideways", sensor.sideways, "Turn the phone sideways."),
            ("Level", sensor.sideways && abs(sensor.levelOff) < 3,
             sensor.levelOff > 0 ? "Lower the right side a little." : "Lower the left side a little."),
            ("Aimed a little down", sensor.lookingDown >= 3 && sensor.lookingDown <= 35,
             sensor.lookingDown < 3 ? "Tip the top of the phone forward a little." : "Aim higher: you're looking at the floor."),
            ("Steady", sensor.steady, "Put it on a tripod or prop it so it doesn't move."),
            ("Court lines found", courtOK, courtHint),
            ("Both hoops in view", game.placement.hoops >= 2 || (courtOK && (game.calibration?.rims.count ?? 0) >= 2),
             "Zoom out (0.5×) or move back until both hoops show."),
        ]
    }

    private var courtHint: String {
        switch game.placement.court {
        case .close: return "Almost: line the court up with the outline, or tap Check court."
        case .notFound: return "Show the whole court: both sidelines and both baselines."
        default: return game.serverOK ? "Looking…" : "Needs SCOPED Cloud (check your connection)."
        }
    }

    var body: some View {
        let done = checks.filter(\.1).count
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Place your phone").font(.headline)
                Spacer()
                Text("\(done) of \(checks.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                CourtSpotDiagram().frame(width: 120, height: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text("• Half court, on the side").font(.caption)
                    Text("• As high as you can (top row or 8 ft+)").font(.caption)
                    Text("• Whole court and both hoops in view").font(.caption)
                    Text("• Same spot every game; don't touch it").font(.caption)
                }
            }
            ForEach(checks, id: \.0) { name, ok, fix in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(ok ? Theme.go : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.callout)
                        if !ok { Text(fix).font(.caption).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Button("Hide guide", action: onDone).buttonStyle(.bordered).frame(minHeight: 44)
                Spacer()
                if !courtOK && game.courtGuess != nil {
                    Button("Check court", action: onCheckCourt).buttonStyle(.borderedProminent).frame(minHeight: 44)
                } else if done == checks.count {
                    Button("Ready", action: onDone).buttonStyle(.borderedProminent).frame(minHeight: 44)
                }
            }
        }
        .padding(14)
        .frame(width: 330, alignment: .leading)
        .background(Color(red: 0.06, green: 0.09, blue: 0.07).opacity(0.88), in: RoundedRectangle(cornerRadius: 16))
        .onAppear { sensor.start() }
        .onDisappear { sensor.stop() }
        .task {
            // look again every few seconds until the court is set up (each look keeps the best guess)
            while !Task.isCancelled && game.calibration?.ready != true {
                await game.checkPlacement()
                try? await Task.sleep(for: .seconds(4))
            }
            game.placement.court = .found
        }
    }
}

/// Top view of a court with the phone's spot: half court, on the side, up high.
struct CourtSpotDiagram: View {
    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(x: 6, y: 4, width: size.width - 12, height: size.height - 22)
            ctx.fill(Path(r), with: .color(Color(red: 0.55, green: 0.36, blue: 0.2)))
            ctx.stroke(Path(r), with: .color(.white), lineWidth: 1.5)
            var mid = Path(); mid.move(to: CGPoint(x: r.midX, y: r.minY)); mid.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            ctx.stroke(mid, with: .color(.white), lineWidth: 1)
            for x in [r.minX + 3, r.maxX - 9] {
                ctx.fill(Path(CGRect(x: x, y: r.midY - 3, width: 6, height: 6)), with: .color(.orange))
            }
            // the phone: below the near sideline at half court
            ctx.fill(Path(CGRect(x: r.midX - 7, y: r.maxY + 5, width: 14, height: 9)), with: .color(Theme.go))
            var aim = Path(); aim.move(to: CGPoint(x: r.midX, y: r.maxY + 5)); aim.addLine(to: CGPoint(x: r.minX + 4, y: r.minY + 2))
            aim.move(to: CGPoint(x: r.midX, y: r.maxY + 5)); aim.addLine(to: CGPoint(x: r.maxX - 4, y: r.minY + 2))
            ctx.stroke(aim, with: .color(Theme.go.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        }
        .accessibilityLabel("Put the phone at half court, on the side, aimed at the whole court")
    }
}

/// The court outline to line up with in the camera picture (seen from half court, up high).
struct CourtOutlineGuide: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Path { p in
                // far sideline, near sideline (wider, lower), baselines, half-court line
                p.move(to: CGPoint(x: w * 0.17, y: h * 0.36)); p.addLine(to: CGPoint(x: w * 0.83, y: h * 0.36))
                p.addLine(to: CGPoint(x: w * 0.99, y: h * 0.86)); p.addLine(to: CGPoint(x: w * 0.01, y: h * 0.86))
                p.closeSubpath()
                p.move(to: CGPoint(x: w * 0.5, y: h * 0.36)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.86))
            }
            .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [10, 6]))
            Text("Line the court up with this outline")
                .font(.caption.bold()).padding(6)
                .background(.black.opacity(0.5), in: Capsule())
                .position(x: w * 0.5, y: h * 0.31)
        }
        .allowsHitTesting(false)
    }
}
