import SwiftUI

/// Replay tab: the center of SCOPED. The tracked court, one timeline with every play,
/// the players on the floor and the plays around "now" (same design as the website studio).
struct ReplayTab: View {
    @Binding var tab: AppTab
    @State private var sharingWatch = false
    @State private var clip: ClipRequest?
    private var focus: GameFocus { GameFocus.shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GameBar { EmptyView() }
                    if let r = focus.report {
                        StudioView(report: r, lens: focus.lens) { clip = $0 }
                            .id(focus.source.id)
                    } else {
                        FocusNotReady(focus: focus)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("Games", kicker: "games.replay", onInk: true) {
                    SDIconButton("Share watch link", systemImage: "eye", onInk: true) { sharingWatch = true }
                    SDIconButton("Show stats", systemImage: "chart.bar.xaxis", onInk: true) { tab = .stats }
                }
                .background(Theme.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            .task { await focus.load() }
            .sheet(item: $clip) { ClipPlayerView(request: $0, locator: focus.locator) }
            .sheet(isPresented: $sharingWatch) { WatchLinkSheet() }
        }
    }
}

/// One row of the plays feed: a tracked event, a named action or a coaching flag.
private struct FeedItem: Identifiable {
    let id: String
    let t: Double
    let title: String
    let line: String
    let color: Color
    let players: [Int]
    let event: ReportEvent?
}

struct StudioView: View {
    let report: GameReport
    let lens: LensSummary?
    var onClip: (ClipRequest) -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var t = 0.0
    @State private var playing = false
    @State private var speed = 1.0
    @State private var motion: ReplayMotion?
    @State private var lastTick: Date?
    @State private var selected: Int?
    @AppStorage("studioPaths") private var showPaths = true
    @AppStorage("studioTrails") private var showTrails = false
    @AppStorage("studioFeet") private var showFeet = true
    @State private var hasFeet = false

    private static let speeds: [Double] = [0.25, 0.5, 1, 2, 4]
    private var frames: [ReplayFrame] { report.replay?.frames ?? [] }
    private var t0: Double { motion?.t0 ?? 0 }
    private var t1: Double { max((motion?.t1 ?? report.meta.durationS), t0 + 1) }
    private var teams: [Int: Int] { Dictionary(report.players.map { ($0.key, $0.team) }, uniquingKeysWith: { a, _ in a }) }
    private var events: [ReportEvent] { report.events.sorted { $0.t < $1.t } }

    var body: some View {
        if frames.isEmpty {
            ContentUnavailableView("No tracking data for this game", systemImage: "figure.run")
        } else {
            Group {
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 12) {
                        stage
                        side.frame(width: 320)
                    }
                } else {
                    VStack(spacing: 12) { stage; side }
                }
            }
            .task {
                guard motion == nil else { return }
                let r = report
                motion = await Task.detached(priority: .userInitiated) { ReplayMotion(report: r) }.value
                hasFeet = frames.contains { $0.f?.isEmpty == false }
                if let first = events.first { t = max(t0, first.t - 2) } else { t = t0 }
            }
        }
    }

    // MARK: Stage: court, timeline, transport

    private var stage: some View {
        VStack(spacing: 0) {
            TimelineView(.animation(paused: !playing)) { tl in
                court.onChange(of: tl.date) { _, now in advance(now) }
            }
            .overlay(alignment: .topLeading) { hud }
            transport
        }
        .cameraFrame()
    }

    private var hud: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(report.teamName(0).uppercased())
                Text("VS").foregroundStyle(Theme.away)
                Text(report.teamName(1).uppercased())
            }
            if let team = possessionTeam(at: t) {
                Text("● \(report.teamName(team).uppercased()) BALL").foregroundStyle(teamColor(team))
            }
        }
        .font(SD.mono(11, weight: .semibold))
        .tracking(1.2)
        .foregroundStyle(SD.paper.opacity(0.85))
        .padding(8)
        .allowsHitTesting(false)
    }

    private func advance(_ now: Date) {
        guard playing else { lastTick = nil; return }
        if let last = lastTick { t += min(0.1, now.timeIntervalSince(last)) * speed }
        lastTick = now
        if t >= t1 { t = t1; playing = false }
    }

    private var court: some View {
        let teams = self.teams
        let numbers = Dictionary(report.players.map { ($0.key, $0.number) }, uniquingKeysWith: { a, _ in a })
        let sel = selected
        return FullCourtView(court: report.court) { map in
            Canvas { ctx, _ in
                guard let m = motion else { return }
                let ftPx = map(1, 0).x - map(0, 0).x
                let P = m.frame(at: t)
                let ball = m.ball(at: t)
                let holder = ball?.flying == false ? ball?.holder : nil
                if showPaths {
                    ReplayPaths.draw(ctx, m, at: t, map: map, teams: teams, selected: sel, showDone: showTrails)
                }
                let r = m.radius * ftPx
                for p in P {
                    let team = teams[p.key] ?? 2
                    let c = map(p.x, p.y)
                    let dim = sel != nil && sel != p.key ? 0.45 : 1.0
                    let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                    if sel == p.key {
                        ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -0.7 * ftPx, dy: -0.7 * ftPx)), with: .color(Theme.accent), lineWidth: 2)
                    }
                    ctx.fill(Path(ellipseIn: rect), with: .color(teamColor(team).opacity(team == 2 ? 0.4 : dim)))
                    if holder == p.key {
                        ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -2.5, dy: -2.5)), with: .color(Theme.accent), lineWidth: 2.5)
                    }
                    if let n = numbers[p.key], !n.isEmpty, r > 5 {
                        ctx.draw(Text(n).font(.system(size: max(7, r * 1.05), weight: .bold))
                            .foregroundStyle(team == 0 ? SD.ink : SD.paper), at: c)
                    }
                    if showFeet, team != 2, let f = m.feet(p.key, at: t, around: (p.x, p.y)) {
                        let fr = max(1.8, 0.32 * ftPx)
                        for q in [f.left, f.right] {
                            let fc = map(q.0, q.1)
                            let box = CGRect(x: fc.x - fr, y: fc.y - fr * 0.7, width: 2 * fr, height: 1.4 * fr)
                            ctx.fill(Path(roundedRect: box, cornerRadius: fr * 0.5), with: .color(teamColor(team).opacity(0.9 * dim)))
                            ctx.stroke(Path(roundedRect: box, cornerRadius: fr * 0.5), with: .color(.black), lineWidth: 0.8)
                        }
                    }
                }
                if let b = ball {
                    let c = map(b.x, b.y)
                    let shadow = CGRect(x: c.x - 0.5 * ftPx + b.z * ftPx, y: c.y - 0.38 * ftPx + b.z * ftPx, width: ftPx, height: 0.76 * ftPx)
                    ctx.fill(Path(ellipseIn: shadow), with: .color(.black.opacity(0.35 - b.z * 0.15)))
                    let br = (0.5 + b.z * 0.35) * ftPx, up = b.z * 1.5 * ftPx
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - br, y: c.y - up - br, width: 2 * br, height: 2 * br)), with: .color(Theme.accent))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { loc in tapCourt(loc, map: map) }
        }
    }

    /// Like the Play Creator's court: a touch while playing pauses; tap a player to follow them,
    /// tap a line to jump to just before that move, tap the floor to let go.
    private func tapCourt(_ loc: CGPoint, map: @escaping (Double, Double) -> CGPoint) {
        guard let m = motion else { return }
        if playing { pause() }
        let ftPx = map(1, 0).x - map(0, 0).x
        let hit = m.frame(at: t).filter { (teams[$0.key] ?? 2) != 2 }.min { a, b in
            let pa = map(a.x, a.y), pb = map(b.x, b.y)
            return hypot(pa.x - loc.x, pa.y - loc.y) < hypot(pb.x - loc.x, pb.y - loc.y)
        }
        if let h = hit {
            let ph = map(h.x, h.y)
            if hypot(ph.x - loc.x, ph.y - loc.y) < max(22, 2.5 * ftPx) { select(h.key); return }
        }
        if showPaths, let move = ReplayPaths.hit(m, at: t, loc: loc, map: map, teams: teams,
                                                  selected: selected, showDone: showTrails) {
            selected = move.key
            seek(move.t0 - 0.4)
            return
        }
        selected = nil
    }

    // MARK: Time card (laid out like the Play Creator's: track, then a music-player row)
    //
    //   [ possessions · a dot per play · flags · playhead ]
    //   Play 12 of 48                               12:03
    //    1×      ⏮      ( ▶ )      ⏭      🎬

    private var timeline: some View {
        let span = t1 - t0
        let poss = teamPossessions()
        let ev = events
        let flags = lens?.flags ?? []
        let now = t
        return GeometryReader { geo in
            let inset: CGFloat = 10
            let w = max(geo.size.width - 2 * inset, 1)
            let x: (Double) -> CGFloat = { inset + CGFloat(min(1, max(0, ($0 - t0) / span))) * w }
            let time: (CGFloat) -> Double = { t0 + Double(min(1, max(0, ($0 - inset) / w))) * span }
            let mid: CGFloat = 16
            Canvas { ctx, _ in
                // the bar, tinted by who had the ball
                ctx.fill(Path(roundedRect: CGRect(x: inset, y: mid - 2, width: w, height: 4), cornerRadius: 2),
                         with: .color(.white.opacity(0.12)))
                for p in poss {
                    ctx.fill(Path(CGRect(x: x(p.t0), y: mid - 2, width: max(1, x(p.t1) - x(p.t0)), height: 4)),
                             with: .color(teamColor(p.team).opacity(0.35)))
                }
                // what's been played, solid
                ctx.fill(Path(roundedRect: CGRect(x: inset, y: mid - 2, width: x(now) - inset, height: 4), cornerRadius: 2),
                         with: .color(Theme.accent.opacity(0.85)))
                // a dot where each play starts, colored by group; shots a little bigger
                for e in ev {
                    let r: CGFloat = e.type == "shot" ? 3 : 2.2
                    ctx.fill(Path(ellipseIn: CGRect(x: x(e.t) - r, y: mid + 9 - r, width: 2 * r, height: 2 * r)),
                             with: .color(ActionCategory.of(e.type).color))
                }
                for f in flags {
                    ctx.fill(Path(ellipseIn: CGRect(x: x(f.t) - 2, y: mid + 15, width: 4, height: 4)),
                             with: .color(f.good ? Theme.go : Theme.stop))
                }
                // the playhead
                let head = CGRect(x: x(now) - 7, y: mid - 7, width: 14, height: 14)
                ctx.fill(Path(ellipseIn: head), with: .color(Theme.accent))
                ctx.stroke(Path(ellipseIn: head), with: .color(.black), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if playing { pause() }
                        seek(time(v.location.x))
                    }
                    .onEnded { v in
                        // A tap right on a play's dot jumps to just before that play.
                        guard hypot(v.translation.width, v.translation.height) < 4 else { return }
                        if let e = ev.min(by: { abs(x($0.t) - v.location.x) < abs(x($1.t) - v.location.x) }),
                           abs(x(e.t) - v.location.x) < 8 {
                            seek(e.t - 1.5)
                        }
                    }
            )
        }
        .frame(height: 40)
        .accessibilityElement()
        .accessibilityLabel("Game timeline")
        .accessibilityValue(StatFormat.clock(t))
        .accessibilityAdjustableAction { direction in jump(direction == .increment ? 1 : -1) }
    }

    private var playCountText: String {
        let done = events.filter { $0.t <= t + 0.01 }.count
        return events.isEmpty ? "No plays tracked" : "Play \(max(done, 1)) of \(events.count)"
    }

    private var transport: some View {
        VStack(spacing: 4) {
            timeline
            HStack {
                Text(playCountText).foregroundStyle(.secondary)
                Spacer()
                Text(StatFormat.clock(t)).font(SD.score(18).monospacedDigit()).foregroundStyle(SD.paper)
            }
            .font(SD.body(13).monospacedDigit().bold())
            .padding(.horizontal, 10)

            HStack {
                Button { cycleSpeed() } label: {
                    Text(speedLabel)
                        .font(SD.body(15).bold().monospacedDigit())
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                        .foregroundStyle(speed == 1 ? SD.paper.opacity(0.55) : Theme.accent)
                }
                .accessibilityLabel("Speed \(speedLabel). Tap to change")
                Spacer()
                stepButton(-1)
                Spacer()
                Button { playing ? pause() : play() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(SD.title(24).weight(.bold))
                        .offset(x: playing ? 0 : 2)
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(Theme.accent))
                        .foregroundStyle(SD.ink)
                }
                .accessibilityLabel(playing ? "Pause" : "Play")
                Spacer()
                stepButton(1)
                Spacer()
                Button { onClip(ClipRequest(title: "Video at \(StatFormat.clock(t))", at: t)) } label: {
                    Image(systemName: "film")
                        .font(SD.title(20))
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                        .foregroundStyle(SD.paper.opacity(0.7))
                }
                .accessibilityLabel("Watch the video here")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)

            HStack(spacing: 6) {
                Button("Paths") { showPaths.toggle() }.buttonStyle(ChipButtonStyle(on: showPaths))
                Button("Done paths") { showTrails.toggle() }.buttonStyle(ChipButtonStyle(on: showTrails))
                    .disabled(!showPaths)
                if hasFeet { Button("Feet") { showFeet.toggle() }.buttonStyle(ChipButtonStyle(on: showFeet)) }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 10)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(SD.ink)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func stepButton(_ direction: Int) -> some View {
        Button { jump(direction) } label: {
            Image(systemName: direction < 0 ? "backward.end.fill" : "forward.end.fill")
                .font(SD.title(20).weight(.bold))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
                .foregroundStyle(SD.paper)
        }
        .accessibilityLabel(direction < 0 ? "Previous play" : "Next play")
    }

    private func cycleSpeed() {
        let i = Self.speeds.firstIndex(of: speed) ?? 2
        speed = Self.speeds[(i + 1) % Self.speeds.count]
    }

    private var speedLabel: String {
        speed == 0.25 ? "¼×" : speed == 0.5 ? "½×" : "\(Int(speed))×"
    }

    private func play() { if t >= t1 - 0.1 { t = t0 }; lastTick = nil; playing = true }
    private func pause() { playing = false }
    private func seek(_ v: Double) { t = min(t1, max(t0, v)) }
    private func jump(_ dir: Int) {
        if dir > 0, let e = events.first(where: { $0.t > t + 1.6 }) { seek(e.t - 1.5) }
        else if dir < 0 {
            let before = events.filter { $0.t < t + 1.4 }
            if before.count >= 2 { seek(before[before.count - 2].t - 1.5) } else { seek(t0) }
        }
    }
    private func select(_ key: Int) { selected = selected == key ? nil : key }

    // MARK: Side panel

    private var side: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow("On the floor")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(onFloor, id: \.self) { k in playerChip(k) }
                }
                selectedInfo
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hairPanel()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Eyebrow("Plays")
                    Spacer()
                    Text("\(events.filter { $0.t <= t }.count)/\(events.count)").font(SD.score(12).monospacedDigit()).foregroundStyle(.tertiary)
                }
                let items = feed
                if items.isEmpty {
                    Text("No plays here.").font(SD.body(13)).foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    Button { seek(item.t - 1.5) } label: { feedRow(item) }
                        .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hairPanel()

            CategoryKey()
                .frame(maxWidth: .infinity, alignment: .leading)
                .hairPanel()
        }
    }

    private var onFloor: [Int] {
        guard let m = motion else { return [] }
        let numbers = Dictionary(report.players.map { ($0.key, Int($0.number) ?? 99) }, uniquingKeysWith: { a, _ in a })
        return m.frame(at: t).map { $0.key }
            .filter { (teams[$0] ?? 2) != 2 }
            .sorted { ((teams[$0] ?? 2), numbers[$0] ?? 99) < ((teams[$1] ?? 2), numbers[$1] ?? 99) }
    }

    private func playerChip(_ k: Int) -> some View {
        let p = report.player(k), team = teams[k] ?? 2
        return Button { select(k) } label: {
            HStack(spacing: 8) {
                Text(p?.number.isEmpty == false ? p!.number : "?")
                    .font(SD.mono(12, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(teamColor(team), in: Circle())
                    .foregroundStyle(team == 0 ? SD.ink : SD.paper)
                Text(p.map { $0.name.isEmpty ? $0.displayName : $0.name } ?? "Player")
                    .font(SD.body(15)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(5)
            .background(selected == k ? Theme.accent.opacity(0.08) : Color.clear, in: .rect(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected == k ? Theme.accent : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var selectedInfo: some View {
        if let k = selected, let p = report.player(k) {
            let mine = events.filter { $0.playerKey == k || $0.otherKey == k }
            VStack(alignment: .leading, spacing: 8) {
                Text(p.displayName.uppercased()).font(SD.stat(18)).tracking(1).foregroundStyle(teamColor(p.team))
                HStack(spacing: 6) {
                    stat(speedNow(k), "mph now")
                    stat("\(p.stats.int("pts"))", "pts")
                    stat("\(mine.count)", "plays")
                }
                if let d = lens?.defense[k], d.onBall + d.deny + d.gap + d.help + d.out > 0 {
                    Text("Defense: on ball \(pct(d.onBall)) · deny \(pct(d.deny)) · gap \(pct(d.gap)) · help \(pct(d.help))")
                        .font(SD.body(13)).foregroundStyle(.secondary)
                }
                if let last = mine.last(where: { $0.t <= t }) {
                    Text("Last: \(StatFormat.eventTitle(last)) at \(StatFormat.clock(last.t))").font(SD.body(13)).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        } else {
            Text("Tap a player to follow them.").font(SD.body(13)).foregroundStyle(.secondary)
        }
    }

    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(SD.score(18).monospacedDigit()).foregroundStyle(SD.paper)
            Text(l.uppercased()).font(SD.mono(11, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line, lineWidth: 1))
    }

    private func speedNow(_ k: Int) -> String {
        guard let m = motion, let a = m.position(k, at: t), let b = m.position(k, at: t - 0.25) else { return "–" }
        return String(format: "%.1f", hypot(a.0 - b.0, a.1 - b.1) / 0.25 * 0.6818)
    }

    /// Plays, named actions and flags around now (only the followed player's when one is picked).
    private var feed: [FeedItem] {
        var all: [FeedItem] = events.enumerated().map { i, e in
            FeedItem(id: "e\(i)", t: e.t, title: StatFormat.eventTitle(e), line: detail(e),
                     color: ActionCategory.of(e.type).color, players: [e.playerKey, e.otherKey].compactMap { $0 }, event: e)
        }
        for (i, a) in (lens?.actions ?? []).enumerated() {
            all.append(FeedItem(id: "a\(i)", t: a.t, title: StatFormat.kind(a.kind),
                                line: a.players.map { report.label($0) }.joined(separator: " · "),
                                color: ActionCategory.of(a.kind).color, players: a.players, event: nil))
        }
        for (i, f) in (lens?.flags ?? []).enumerated() {
            all.append(FeedItem(id: "f\(i)", t: f.t, title: (f.good ? "✓ " : "✕ ") + f.ruleName, line: f.note,
                                color: f.good ? Theme.go : Theme.stop, players: f.playerKey.map { [$0] } ?? [], event: nil))
        }
        all.sort { $0.t < $1.t }
        if let s = selected { all = all.filter { $0.players.contains(s) } }
        let i = all.firstIndex { $0.t > t } ?? all.count
        return Array(all[max(0, i - 4)..<min(all.count, i + 8)])
    }

    private func feedRow(_ item: FeedItem) -> some View {
        HStack(spacing: 8) {
            Text(StatFormat.clock(item.t)).font(SD.score(12).monospacedDigit()).foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
            Rectangle().fill(item.color).frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(SD.body(15).weight(.semibold)).lineLimit(1)
                if !item.line.isEmpty { Text(item.line).font(SD.body(13)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(item.t <= t && t - item.t < 2.5 ? Theme.accent.opacity(0.1) : Color.clear, in: .rect(cornerRadius: 4))
        .opacity(item.t > t ? 0.6 : 1)
        .contentShape(Rectangle())
    }

    private func detail(_ e: ReportEvent) -> String {
        let p = report.label(e.playerKey), o = report.label(e.otherKey)
        switch e.type {
        case "pass", "handoff", "assist": return o.isEmpty ? p : "\(p) → \(o)"
        case "ball_screen", "off_ball_screen": return o.isEmpty ? p : "\(p) for \(o)"
        case "mistake": return e.detail["note"]?.string ?? p
        default: return p
        }
    }

    // MARK: Possessions

    private struct Poss { let team: Int; var t0: Double; var t1: Double }

    /// Holder runs merged into team possessions (gaps under 3 s join).
    private func teamPossessions() -> [Poss] {
        var out: [Poss] = []
        for p in report.possessions {
            guard let team = teams[p.key], team == 0 || team == 1 else { continue }
            if var last = out.last, last.team == team, p.t0 - last.t1 < 3 {
                last.t1 = max(last.t1, p.t1); out[out.count - 1] = last
            } else {
                out.append(Poss(team: team, t0: p.t0, t1: p.t1))
            }
        }
        return out
    }

    private func possessionTeam(at t: Double) -> Int? {
        teamPossessions().first { t >= $0.t0 - 0.5 && t <= $0.t1 + 0.5 }?.team
    }
}
