import AVFoundation
import SwiftUI

/// Broadcast-style drawing on the real game film, like a halftime breakdown:
///  • a ring on the floor under every player (team colors, the picked player in LED orange)
///  • the moves drawn the Play Creator way (cut solid, dribble dots, pass wave, screen T),
///    laid onto the floor in perspective: the one just done faded, the next ones ahead
///  • the ball
///  • coaching drawings from the review: what went wrong (red ring) and the better path (green arrow)
///
/// Court feet go to the picture through the game's court setup (FilmProjection), which also
/// follows a panning camera, then to the screen where the video sits (aspect fit).
enum FilmOverlay {
    struct Options: Equatable {
        var rings = true
        var paths = true
        var ball = true
    }

    /// Where the video picture sits inside a view of `size` (aspect fit).
    static func videoRect(_ size: CGSize, picture: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return CGRect(origin: .zero, size: size) }
        let s = min(size.width / picture.width, size.height / picture.height)
        let w = picture.width * s, h = picture.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// Court feet -> view point at game time t.
    static func mapper(_ proj: FilmProjection, rect: CGRect, at t: Double) -> (Double, Double) -> CGPoint? {
        let m = proj.matrix(at: t)
        let k = rect.width / proj.size.width
        return { x, y in
            guard let p = FilmProjection.apply(m, x, y) else { return nil }
            return CGPoint(x: rect.minX + p.x * k, y: rect.minY + p.y * k)
        }
    }

    static func teamColor(_ team: Int) -> Color { team == 1 ? Theme.away : Theme.home }

    /// A circle of `r` ft on the floor around (x, y), in perspective.
    static func floorRing(_ x: Double, _ y: Double, r: Double, map: (Double, Double) -> CGPoint?) -> Path? {
        var path = Path()
        for i in 0...24 {
            let a = Double(i) / 24 * 2 * .pi
            guard let p = map(x + r * cos(a), y + r * sin(a)) else { return nil }
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    static func draw(_ ctx: GraphicsContext, size: CGSize, t: Double, motion: ReplayMotion, teams: [Int: Int],
                     proj: FilmProjection, selected: Int?, options: Options,
                     drawings: [ReviewDraw] = [], drawFrom: Double? = nil) {
        let rect = videoRect(size, picture: proj.size)
        let map = mapper(proj, rect: rect, at: t)
        let people = motion.frame(at: t).filter { (teams[$0.key] ?? 2) != 2 }
        // stroke widths in screen points: the floor scale around the players
        let ftPx: CGFloat = {
            let c = people.isEmpty ? (47.0, 25.0) : (people.map(\.x).reduce(0, +) / Double(people.count),
                                                     people.map(\.y).reduce(0, +) / Double(people.count))
            guard let a = map(c.0, c.1), let b = map(c.0 + 1, c.1) else { return 6 }
            return max(2, hypot(b.x - a.x, b.y - a.y))
        }()
        var clipped = ctx
        clipped.clip(to: Path(rect))

        if options.paths {
            let shown = ReplayPaths.shown(motion, at: t, ftPx: ftPx, teams: teams, selected: selected, showDone: true)
            for s in shown {
                let pts = s.move.path.compactMap { map($0.x, $0.y) }
                guard pts.count >= 2 else { continue }
                var shadow = clipped
                shadow.addFilter(.shadow(color: .black.opacity(0.7), radius: 2))
                let split: (Double, Color)? = s.state == .running && !s.ball ? (s.move.progress(at: t), Color.white.opacity(0.25)) : nil
                ReplayPaths.drawMove(shadow, kind: s.move.kind, points: pts, color: s.color, made: s.move.made,
                                     split: split, lw: max(2.2, s.width), ftPx: ftPx,
                                     trimEnd: s.move.kind == .pass || s.move.kind == .handoff ? 1.6 * ftPx : 0)
            }
        }

        if options.rings {
            for p in people {
                let team = teams[p.key] ?? 2
                let picked = p.key == selected
                let color = picked ? Theme.clock : teamColor(team)
                guard let ring = floorRing(p.x, p.y, r: picked ? 2.0 : 1.6, map: map) else { continue }
                clipped.fill(ring, with: .color(color.opacity(picked ? 0.28 : 0.16)))
                clipped.stroke(ring, with: .color(color.opacity(selected == nil || picked ? 0.95 : 0.45)),
                               lineWidth: picked ? 3 : 2)
            }
        }

        if options.ball, let b = motion.ball(at: t), let c = map(b.x, b.y) {
            let r = max(3.5, 0.55 * ftPx)
            clipped.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(Theme.clock))
            clipped.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(.black.opacity(0.6)), lineWidth: 1)
        }

        // Coaching drawings appear at their moment and the arrow grows over 0.8 s.
        for d in drawings {
            let start = drawFrom ?? d.t
            guard t >= start - 0.05 else { continue }
            let grow = min(1, max(0, (t - start) / 0.8))
            drawCoaching(clipped, d, map: map, ftPx: ftPx, grow: grow)
        }
    }

    static func style(_ s: String) -> Color {
        switch s {
        case "good": Theme.go
        case "fix": Theme.stop
        default: Theme.amber
        }
    }

    static func drawCoaching(_ ctx: GraphicsContext, _ d: ReviewDraw, map: (Double, Double) -> CGPoint?,
                             ftPx: CGFloat, grow: Double) {
        let color = style(d.style)
        var ctx = ctx
        ctx.addFilter(.shadow(color: .black.opacity(0.8), radius: 3))
        guard d.from.count == 2 else { return }
        if d.type == "ring" {
            guard let ring = floorRing(d.from[0], d.from[1], r: 2.6, map: map) else { return }
            ctx.stroke(ring, with: .color(color), style: StrokeStyle(lineWidth: 3.5, dash: [8, 5]))
            if let label = d.label, !label.isEmpty, let p = map(d.from[0], d.from[1]) {
                // on the floor just in front of the ring, so it never covers the player or the arrow
                tag(ctx, label, at: CGPoint(x: p.x, y: ring.boundingRect.maxY + 13), color: color)
            }
            return
        }
        guard let to = d.to, to.count == 2 else { return }
        // sample the floor line so it bends with the perspective, then cut it at `grow`
        let n = 24
        let full: [CGPoint] = (0...n).compactMap { i in
            let u = Double(i) / Double(n)
            return map(d.from[0] + (to[0] - d.from[0]) * u, d.from[1] + (to[1] - d.from[1]) * u)
        }
        guard full.count >= 2 else { return }
        let shown = Array(full.prefix(max(2, Int((Double(full.count - 1) * grow).rounded()) + 1)))
        var line = Path()
        line.addLines(shown)
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
        if grow >= 1, let tip = shown.last {
            let back = shown[max(0, shown.count - 4)]
            let ang = atan2(tip.y - back.y, tip.x - back.x)
            let len = max(14, 1.4 * ftPx)
            var head = Path()
            head.move(to: tip)
            head.addLine(to: CGPoint(x: tip.x - len * cos(ang - 0.45), y: tip.y - len * sin(ang - 0.45)))
            head.addLine(to: CGPoint(x: tip.x - len * cos(ang + 0.45), y: tip.y - len * sin(ang + 0.45)))
            head.closeSubpath()
            ctx.fill(head, with: .color(color))
            if let label = d.label, !label.isEmpty {
                // past the tip, clear of the line
                let out = CGPoint(x: tip.x + 18 * cos(ang), y: tip.y + 18 * sin(ang))
                tag(ctx, label, at: CGPoint(x: out.x, y: out.y - 14), color: color)
            }
        }
    }

    /// Screen points per foot of floor at (x, y).
    static func localFt(_ x: Double, _ y: Double, _ map: (Double, Double) -> CGPoint?) -> CGFloat {
        guard let a = map(x, y), let b = map(x + 1, y), let c = map(x, y + 1) else { return 6 }
        return max(2, max(hypot(b.x - a.x, b.y - a.y), hypot(c.x - a.x, c.y - a.y)))
    }

    /// A small label pill, like a broadcast tag.
    static func tag(_ ctx: GraphicsContext, _ text: String, at p: CGPoint, color: Color) {
        let t = ctx.resolve(Text(text.uppercased()).font(SD.stat(13)).tracking(0.6).foregroundStyle(SD.ink))
        let sz = t.measure(in: CGSize(width: 400, height: 40))
        let box = CGRect(x: p.x - sz.width / 2 - 7, y: p.y - sz.height / 2 - 3, width: sz.width + 14, height: sz.height + 6)
        ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(color))
        ctx.draw(t, at: p)
    }

    /// The player whose ring is under a tap, if any.
    static func hit(_ loc: CGPoint, size: CGSize, t: Double, motion: ReplayMotion, teams: [Int: Int],
                    proj: FilmProjection) -> Int? {
        let map = mapper(proj, rect: videoRect(size, picture: proj.size), at: t)
        var best: (Int, CGFloat)?
        for p in motion.frame(at: t) where (teams[p.key] ?? 2) != 2 {
            guard let c = map(p.x, p.y) else { continue }
            let d = hypot(c.x - loc.x, c.y - loc.y)
            if d < 40, d < (best?.1 ?? .infinity) { best = (p.key, d) }
        }
        return best?.0
    }
}

/// The video itself (AVPlayerLayer, aspect fit), so drawings can sit exactly on the picture.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}

/// Film with the overlay drawn on top, redrawn every frame from the player's clock.
struct FilmOverlayPlayer: View {
    let player: AVPlayer
    /// Game time when the player's clock reads 0.
    let zeroTime: Double
    let motion: ReplayMotion?
    let teams: [Int: Int]
    let projection: FilmProjection?
    @Binding var selected: Int?
    var options: FilmOverlay.Options
    var drawings: [ReviewDraw] = []
    var drawFrom: Double? = nil
    /// Arms and legs of every player on the picture (Apple Vision, on this device).
    var showBodies = true
    @State private var bodyPose = PlaybackBodyPose()

    var body: some View {
        ZStack {
            PlayerLayerView(player: player)
            if showBodies {
                Canvas { ctx, size in
                    let pic = player.currentItem?.presentationSize ?? .zero
                    SkeletonDrawing.draw(ctx, bodies: bodyPose.bodies, in: SkeletonDrawing.fitRect(picture: pic, in: size))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task {
                    while !Task.isCancelled {
                        bodyPose.update(player: player)
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                }
            }
            if let motion, let projection {
                TimelineView(.animation) { _ in
                    Canvas { ctx, size in
                        let t = zeroTime + player.currentTime().seconds
                        FilmOverlay.draw(ctx, size: size, t: t, motion: motion, teams: teams, proj: projection,
                                         selected: selected, options: options, drawings: drawings, drawFrom: drawFrom)
                    }
                }
                .allowsHitTesting(false)
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { loc in
                            let t = zeroTime + player.currentTime().seconds
                            let key = FilmOverlay.hit(loc, size: geo.size, t: t, motion: motion, teams: teams, proj: projection)
                            selected = key == selected ? nil : key
                        }
                }
            }
        }
    }
}

/// Watch a moment of the game with the overlay. Replaces the plain video sheet.
struct FilmView: View {
    let request: ClipRequest
    let locator: VideoLocator
    let report: GameReport
    let source: GameSource
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var zeroTime = 0.0
    @State private var projection: FilmProjection?
    @State private var motion: ReplayMotion?
    @State private var problem: String?
    @State private var selected: Int?
    @State private var options = FilmOverlay.Options()
    @State private var playing = true

    private var teams: [Int: Int] { Dictionary(report.players.map { ($0.key, $0.team) }, uniquingKeysWith: { a, _ in a }) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let player {
                    FilmOverlayPlayer(player: player, zeroTime: zeroTime, motion: options == .init(rings: false, paths: false, ball: false) ? nil : motion,
                                      teams: teams, projection: projection, selected: $selected, options: options)
                } else if let problem {
                    ContentUnavailableView(problem, systemImage: "film.stack")
                } else {
                    ProgressView()
                }
            }
            .frame(maxHeight: .infinity)
            controls
        }
        .background(Color.black)
        .task { await start() }
        .onDisappear { player?.pause() }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Text(request.title).font(SD.stat(15)).tracking(0.8).lineLimit(1)
                Spacer()
                if let s = selected, let p = report.player(s) {
                    Text(p.displayName).font(SD.mono(13, weight: .semibold)).foregroundStyle(Theme.clock)
                }
            }
            if projection == nil, player != nil {
                Text("Set up the court for this game to draw on the film.").font(SD.body(13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                toggle("Rings", $options.rings)
                toggle("Paths", $options.paths)
                toggle("Ball", $options.ball)
                Spacer()
            }
            HStack {
                Button("Close") { dismiss() }
                    .frame(minWidth: 64, minHeight: 44)
                Spacer()
                Button { step(-5) } label: { Image(systemName: "gobackward.5") }.frame(width: 44, height: 44)
                Button {
                    playing.toggle()
                    if playing { player?.play() } else { player?.pause() }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(SD.title(24))
                }
                .frame(width: 56, height: 44)
                .background(Theme.clock, in: Capsule())
                .foregroundStyle(SD.ink)
                Button { step(5) } label: { Image(systemName: "goforward.5") }.frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func toggle(_ title: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(title).font(SD.mono(13, weight: .semibold)).tracking(0.8)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(on.wrappedValue ? Theme.clock : Theme.surface, in: Capsule())
                .foregroundStyle(on.wrappedValue ? SD.ink : SD.paper)
        }
    }

    private func step(_ s: Double) {
        guard let player else { return }
        let to = max(0, player.currentTime().seconds + s)
        player.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func start() async {
        motion = ReplayMotion(report: report)
        let lead = 3.0
        guard let spot = locator.locate(max(0, request.start - lead)) else {
            problem = "The video for this game isn't available. It may still be uploading."
            return
        }
        zeroTime = max(0, request.start - lead) - spot.offset
        let p = AVPlayer(url: spot.url)
        await p.seek(to: CMTime(seconds: spot.offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player = p
        p.play()
        projection = await FilmOverlayData.projection(for: source)
    }
}

/// Loads (and remembers) each game's court -> picture mapping.
@MainActor
enum FilmOverlayData {
    private static var cache: [String: FilmProjection] = [:]

    static func projection(for source: GameSource) async -> FilmProjection? {
        if let p = cache[source.id] { return p }
        let p: FilmProjection?
        switch source {
        case .demo: p = FilmProjection.demo()
        case .server(let id, _): p = try? await TrackingHub.shared.game.client.projection(sessionID: id)
        case .local: p = nil
        }
        if let p { cache[source.id] = p }
        return p
    }
}

#if DEBUG
/// A still of the demo film with the overlay, to check the drawing lines up with the floor.
private struct FilmOverlayStill: View {
    let t: Double
    @State private var image: UIImage?

    var body: some View {
        let report = try? VideoLocator.demoReport()
        let motion = report.flatMap { ReplayMotion(report: $0) }
        let teams = Dictionary((report?.players ?? []).map { ($0.key, $0.team) }, uniquingKeysWith: { a, _ in a })
        let drawings = report?.review?.fixes.first { $0.topic == "standing_still" }?.draw ?? []
        ZStack {
            Color.black
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            if let motion, let proj = FilmProjection.demo() {
                Canvas { ctx, size in
                    FilmOverlay.draw(ctx, size: size, t: t, motion: motion, teams: teams, proj: proj,
                                     selected: 5, options: .init(),
                                     drawings: drawings, drawFrom: t - 1)
                }
            }
        }
        .task {
            guard let url = Bundle.main.url(forResource: "DemoGame", withExtension: "mp4") else { return }
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            if let cg = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                image = UIImage(cgImage: cg)
            }
        }
    }
}

#Preview("Film overlay") {
    FilmOverlayStill(t: 23.5).frame(height: 260)
}
#endif
