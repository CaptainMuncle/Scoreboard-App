import SwiftUI

/// Court setup on the iPhone/iPad itself (no computer needed): tap a point on the little
/// court, then tap the same spot in the picture. 4 points work, 6+ spread out is better.
/// The fitted court lines are drawn on the picture so you can see at once if it's right.
struct CourtSetupView: View {
    let image: UIImage
    /// Started from the court finder's best guess: the coach checks it ("Looks right?") or drags a dot.
    let guessed: Bool
    var onSave: (CourtCalibration) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var cal: CourtCalibration
    @State private var active: String?
    @State private var mode: Mode = .point
    @State private var rimTaps: [CGPoint] = []
    @State private var dragging: String?

    enum Mode: Equatable { case point, rim(Int) }

    init(image: UIImage, start: CourtCalibration?, court: String, guessed: Bool = false,
         onSave: @escaping (CourtCalibration) -> Void) {
        self.image = image
        self.guessed = guessed
        self.onSave = onSave
        var c = start ?? CourtCalibration()
        c.court = start?.court ?? court
        let px = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        // a saved setup from a different picture size is scaled to this one
        if let s = start, s.image_size.count == 2, s.image_size[0] > 0, Int(px.width) != s.image_size[0] {
            let k = px.width / Double(s.image_size[0])
            c.points = s.points.mapValues { [$0[0] * k, $0[1] * k] }
            c.rims = s.rims.map { .init(cx: $0.cx * k, cy: $0.cy * k, width_px: $0.width_px * k, court_index: $0.court_index) }
            c.roi = []
        }
        c.image_size = [Int(px.width), Int(px.height)]
        if guessed {
            let spec = CourtSpec.named(c.court)
            let known = c.points.filter { CourtCalibration.floorPoint($0.key, spec) != nil && !$0.key.hasPrefix("xy:") }
            c.points = Self.spread(known, in: px, keep: 6)
        }
        _cal = State(initialValue: c)
        _active = State(initialValue: guessed ? nil : CourtSpec.named(c.court).landmarks.first { c.points[$0.id] == nil }?.id)
    }

    private var spec: CourtSpec { CourtSpec.named(cal.court) }

    /// A guess has a dot for every landmark; keep a few spread-out ones inside the picture,
    /// so dragging one of them visibly moves the court.
    static func spread(_ points: [String: [Double]], in size: CGSize, keep: Int) -> [String: [Double]] {
        let inside = points.filter { _, uv in
            uv.count == 2 && uv[0] > 8 && uv[0] < size.width - 8 && uv[1] > 8 && uv[1] < size.height - 8
        }
        guard inside.count > keep else { return inside }
        var chosen: [String] = []
        let names = inside.keys.sorted()
        // start from the point nearest the picture's centre, then always add the farthest one
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        func d(_ a: [Double], _ b: CGPoint) -> Double { hypot(a[0] - b.x, a[1] - b.y) }
        if let first = names.min(by: { d(inside[$0]!, mid) < d(inside[$1]!, mid) }) { chosen.append(first) }
        while chosen.count < keep {
            let next = names.filter { !chosen.contains($0) }.max { a, b in
                chosen.map { d(inside[a]!, CGPoint(x: inside[$0]![0], y: inside[$0]![1])) }.min()!
                    < chosen.map { d(inside[b]!, CGPoint(x: inside[$0]![0], y: inside[$0]![1])) }.min()!
            }
            guard let next else { break }
            chosen.append(next)
        }
        return inside.filter { chosen.contains($0.key) }
    }
    private var pixelSize: CGSize { CGSize(width: Double(cal.image_size[0]), height: Double(cal.image_size[1])) }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                photo
                Divider()
                sidebar.frame(width: 320)
            }
            .background(Color.black)
            .navigationTitle(guessed ? "Looks right?" : "Set up the court")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(guessed ? "Looks right" : "Save") {
                        CourtCalibration.saved = cal
                        onSave(cal)
                        dismiss()
                    }
                    .disabled(!cal.ready)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: picture

    private var instruction: String {
        switch mode {
        case .rim(let i):
            return rimTaps.isEmpty ? "Rim \(i == 0 ? "A" : "B"): tap the LEFT edge of the rim" : "Now tap the RIGHT edge of the rim"
        case .point:
            if let a = active, let lm = spec.landmark(a) { return "Tap: \(lm.title)" }
            if guessed && active == nil { return "Yellow lines on the court lines? Tap Looks right. If not, drag a dot onto its spot." }
            return cal.ready ? "Looks set. Drag any dot to adjust, or Save." : "Pick a point on the little court"
        }
    }

    private var photo: some View {
        GeometryReader { geo in
            let fit = fitRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: fit.width, height: fit.height)
                    .offset(x: fit.minX, y: fit.minY)
                Canvas { ctx, _ in draw(ctx, fit: fit) }
                    .allowsHitTesting(false)
                Text(instruction)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(12)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in dragChanged(g, fit: fit) }
                .onEnded { g in dragEnded(g, fit: fit) })
        }
    }

    private func fitRect(in size: CGSize) -> CGRect {
        let s = min(size.width / pixelSize.width, size.height / pixelSize.height)
        let w = pixelSize.width * s, h = pixelSize.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func toImage(_ p: CGPoint, _ fit: CGRect) -> CGPoint {
        CGPoint(x: (p.x - fit.minX) / fit.width * pixelSize.width, y: (p.y - fit.minY) / fit.height * pixelSize.height)
    }

    private func toView(_ p: CGPoint, _ fit: CGRect) -> CGPoint {
        CGPoint(x: fit.minX + p.x / pixelSize.width * fit.width, y: fit.minY + p.y / pixelSize.height * fit.height)
    }

    private func dragChanged(_ g: DragGesture.Value, fit: CGRect) {
        guard mode == .point else { return }
        if dragging == nil, g.translation == .zero {
            // grab an existing dot if the touch is near one
            dragging = cal.points.first { _, uv in
                let v = toView(CGPoint(x: uv[0], y: uv[1]), fit)
                return hypot(v.x - g.startLocation.x, v.y - g.startLocation.y) < 28
            }?.key
            if let d = dragging { active = d }
        }
        if let d = dragging {
            let p = toImage(g.location, fit)
            cal.points[d] = [p.x, p.y]
        }
    }

    private func dragEnded(_ g: DragGesture.Value, fit: CGRect) {
        defer { dragging = nil }
        if dragging != nil { return }
        guard fit.contains(g.location) else { return }
        let p = toImage(g.location, fit)
        switch mode {
        case .point:
            guard let a = active else { return }
            cal.points[a] = [p.x, p.y]
            active = spec.landmarks.first { cal.points[$0.id] == nil && $0.id != a }?.id
        case .rim(let i):
            rimTaps.append(p)
            if rimTaps.count == 2 {
                let l = rimTaps[0].x < rimTaps[1].x ? rimTaps[0] : rimTaps[1]
                let r = rimTaps[0].x < rimTaps[1].x ? rimTaps[1] : rimTaps[0]
                cal.rims.removeAll { $0.court_index == i }
                cal.rims.append(.init(cx: (l.x + r.x) / 2, cy: (l.y + r.y) / 2,
                                      width_px: max(4, hypot(r.x - l.x, r.y - l.y)), court_index: i))
                rimTaps = []
                mode = .point
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, fit: CGRect) {
        // fitted court lines
        if let H = cal.homography(), let inv = H.inverse {
            for line in spec.lines {
                var path = Path()
                var started = false
                for p in line {
                    let img = inv.apply(p)
                    guard img.x.isFinite, img.y.isFinite,
                          img.x > -pixelSize.width, img.x < 2 * pixelSize.width,
                          img.y > -pixelSize.height, img.y < 2 * pixelSize.height else { started = false; continue }
                    let v = toView(img, fit)
                    if started { path.addLine(to: v) } else { path.move(to: v); started = true }
                }
                ctx.stroke(path, with: .color(.yellow.opacity(0.85)), lineWidth: 2)
            }
        }
        for (name, uv) in cal.points {
            let v = toView(CGPoint(x: uv[0], y: uv[1]), fit)
            let on = name == active
            ctx.fill(Path(ellipseIn: CGRect(x: v.x - 8, y: v.y - 8, width: 16, height: 16)),
                     with: .color(on ? Theme.amber : Theme.go))
            ctx.stroke(Path(ellipseIn: CGRect(x: v.x - 8, y: v.y - 8, width: 16, height: 16)), with: .color(.black), lineWidth: 2)
        }
        for rim in cal.rims {
            let c = toView(CGPoint(x: rim.cx, y: rim.cy), fit)
            let w = rim.width_px / pixelSize.width * fit.width
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - w / 6, width: w, height: w / 3)),
                       with: .color(.orange), lineWidth: 3)
        }
        for t in rimTaps {
            let v = toView(t, fit)
            ctx.fill(Path(ellipseIn: CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10)), with: .color(.orange))
        }
    }

    // MARK: sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Court", selection: $cal.court) {
                    Text("College").tag("ncaa"); Text("High school").tag("highschool")
                    Text("NBA").tag("nba"); Text("FIBA").tag("fiba")
                }
                .pickerStyle(.segmented)

                MiniCourt(spec: spec, done: Set(cal.points.keys), active: active) { id in
                    active = id
                    mode = .point
                }
                .aspectRatio(spec.length / spec.width, contentMode: .fit)

                Text("Basket A is the one on the LEFT of the picture. Near sideline = the side closest to the camera.")
                    .font(.caption).foregroundStyle(.secondary)

                if let e = cal.errorFeet() {
                    Label(e < 1 ? "Good fit (\(e.formatted(.number.precision(.fractionLength(1)))) ft)"
                                : "Check the dots (\(e.formatted(.number.precision(.fractionLength(1)))) ft off)",
                          systemImage: e < 1 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(e < 1 ? Theme.go : Theme.amber)
                } else {
                    Text("\(cal.points.count) of 4 points").foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("RIMS").font(.caption.bold()).foregroundStyle(.secondary)
                    Text("Needed for makes and misses.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(cal.rims.contains { $0.court_index == 0 } ? "Redo rim A" : "Set rim A") { mode = .rim(0); rimTaps = [] }
                        Button(cal.rims.contains { $0.court_index == 1 } ? "Redo rim B" : "Set rim B") { mode = .rim(1); rimTaps = [] }
                    }
                    .buttonStyle(.bordered)
                }

                ForEach(spec.landmarks) { lm in
                    HStack {
                        Text(lm.title).font(.caption)
                        Spacer()
                        if cal.points[lm.id] != nil {
                            Button { cal.points[lm.id] = nil } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 8)
                    .background(lm.id == active ? Theme.amber.opacity(0.25) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .onTapGesture { active = lm.id; mode = .point }
                }

                Button("Clear all", role: .destructive) { cal.points = [:]; cal.rims = []; active = spec.landmarks.first?.id }
            }
            .padding(14)
        }
        .background(Theme.panel)
    }
}

/// Small top-down court; tap a dot to choose which point to place next.
private struct MiniCourt: View {
    let spec: CourtSpec
    let done: Set<String>
    let active: String?
    var onPick: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            let sx = geo.size.width / spec.length, sy = geo.size.height / spec.width
            // y = 0 (near sideline) at the bottom, like looking at the court from the camera
            let P = { (x: Double, y: Double) in CGPoint(x: x * sx, y: geo.size.height - y * sy) }
            ZStack {
                Canvas { ctx, _ in
                    ctx.fill(Path(CGRect(origin: .zero, size: geo.size)), with: .color(Color(red: 0.78, green: 0.6, blue: 0.38)))
                    for line in spec.lines {
                        var p = Path()
                        for (i, q) in line.enumerated() {
                            let v = P(q.x, q.y)
                            if i == 0 { p.move(to: v) } else { p.addLine(to: v) }
                        }
                        ctx.stroke(p, with: .color(.white.opacity(0.85)), lineWidth: 1)
                    }
                }
                ForEach(spec.landmarks) { lm in
                    let v = P(lm.x, lm.y)
                    Circle()
                        .fill(lm.id == active ? Theme.amber : (done.contains(lm.id) ? Theme.go : Color.black.opacity(0.55)))
                        .frame(width: lm.id == active ? 16 : 11, height: lm.id == active ? 16 : 11)
                        .position(v)
                        .onTapGesture { onPick(lm.id) }
                }
                Text("A").font(.caption.bold()).foregroundStyle(.black).position(P(3, spec.width / 2 + 6))
                Text("B").font(.caption.bold()).foregroundStyle(.black).position(P(spec.length - 3, spec.width / 2 + 6))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
