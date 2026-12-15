import AVKit
import SwiftUI

// MARK: - Shots

struct ShotsPage: View {
    let report: GameReport
    var onClip: (ClipRequest) -> Void

    @State private var filter = ShotFilter()
    @State private var selected: ReportEvent?

    private var players: [ReportPlayer] {
        if let t = filter.team { return report.roster(team: t).filter { $0.stats["fga"] > 0 } }
        return (report.roster(team: 0) + report.roster(team: 1)).filter { $0.stats["fga"] > 0 }
    }

    var body: some View {
        let shots = filter.apply(report.shots)
        ScrollView {
            VStack(spacing: 12) {
                filters
                ShotChartView(court: report.court, shots: shots, selected: selected?.id) { shot in
                    selected = shot
                }
                if let selected { selectedCard(selected) }
                ZoneTable(shots: ShotFilter(team: filter.team, player: filter.player, includeFreeThrows: true)
                            .apply(report.shots),
                          court: report.court)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
    }

    private var filters: some View {
        VStack(spacing: 8) {
            Picker("Team", selection: $filter.team) {
                Text("Both").tag(Int?.none)
                Text(report.teamName(0)).tag(Int?.some(0))
                Text(report.teamName(1)).tag(Int?.some(1))
            }
            .pickerStyle(.segmented)
            .onChange(of: filter.team) { _, _ in filter.player = nil; selected = nil }
            HStack {
                Picker("Result", selection: $filter.result) {
                    Text("All").tag(ShotFilter.Result.all)
                    Text("Makes").tag(ShotFilter.Result.made)
                    Text("Misses").tag(ShotFilter.Result.missed)
                }
                .pickerStyle(.segmented)
                Menu {
                    Button("Everyone") { filter.player = nil }
                    ForEach(players) { p in Button(p.displayName) { filter.player = p.key } }
                } label: {
                    Label(report.player(filter.player)?.displayName ?? "Everyone", systemImage: "person")
                        .lineLimit(1)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func selectedCard(_ shot: ReportEvent) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(StatFormat.eventTitle(shot)).font(SD.body(17, weight: .semibold))
                Text("\(report.label(shot.playerKey)) · \(StatFormat.clock(shot.t))")
                    .font(SD.body(13)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Watch", systemImage: "play.fill") { onClip(ClipRequest(shot)) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.clock)
        }
        .padding(12)
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }
}

/// Makes, attempts, % and points per shot by court zone.
struct ZoneTable: View {
    let shots: [ReportEvent]
    let court: CourtGeometry

    var body: some View {
        let zones = ShotFilter.zones(shots, court: court)
        VStack(spacing: 0) {
            HStack {
                Text("Zone").frame(maxWidth: .infinity, alignment: .leading)
                Text("FG").frame(width: 50, alignment: .trailing)
                Text("%").frame(width: 50, alignment: .trailing)
                Text("Pts/shot").frame(width: 64, alignment: .trailing)
            }
            .font(SD.body(13).weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 6)
            ForEach(ShotZone.allCases) { zone in
                let s = zones[zone] ?? ShootingSplit()
                HStack {
                    Text(zone.title).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(s.made)/\(s.attempts)").frame(width: 50, alignment: .trailing)
                    Text(StatFormat.pct(s.pct)).frame(width: 50, alignment: .trailing)
                    Text(StatFormat.number(s.pointsPerShot, digits: 2)).frame(width: 64, alignment: .trailing)
                }
                .font(SD.body(15).monospacedDigit())
                .foregroundStyle(s.attempts == 0 ? .secondary : .primary)
                .padding(.vertical, 6)
                Divider().opacity(0.4)
            }
        }
        .padding()
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }
}

// MARK: - Plays

struct PlaysPage: View {
    let report: GameReport
    var onClip: (ClipRequest) -> Void

    enum Kind: String, CaseIterable, Identifiable {
        case all = "All", shots = "Shots", passes = "Passes", drives = "Drives", screens = "Screens"
        case cuts = "Cuts", rebounds = "Rebounds", turnovers = "Turnovers", mistakes = "Mistakes"
        var id: String { rawValue }

        func matches(_ type: String) -> Bool {
            switch self {
            case .all: true
            case .shots: type == "shot"
            case .passes: ["pass", "handoff", "assist"].contains(type)
            case .drives: type == "drive"
            case .screens: type == "ball_screen" || type == "off_ball_screen"
            case .cuts: type == "cut"
            case .rebounds: type == "rebound"
            case .turnovers: type == "turnover" || type == "steal"
            case .mistakes: type == "mistake"
            }
        }
    }

    @State private var kind = Kind.all
    @State private var team: Int?

    var body: some View {
        let events = report.events.filter { kind.matches($0.type) && (team == nil || $0.team == team) }
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Kind.allCases) { k in
                        Button(k.rawValue) { kind = k }
                            .buttonStyle(.bordered)
                            .tint(kind == k ? Theme.clock : .gray)
                    }
                }
                .padding(.horizontal)
            }
            Picker("Team", selection: $team) {
                Text("Both").tag(Int?.none)
                Text(report.teamName(0)).tag(Int?.some(0))
                Text(report.teamName(1)).tag(Int?.some(1))
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            List(events) { e in
                Button { onClip(ClipRequest(e)) } label: { PlayRow(event: e, report: report) }
                    .listRowBackground(Theme.panel)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if events.isEmpty { ContentUnavailableView("No plays of this kind", systemImage: "sportscourt") }
            }
        }
    }
}

struct PlayRow: View {
    let event: ReportEvent
    let report: GameReport

    var body: some View {
        HStack(spacing: 12) {
            Text(StatFormat.clock(event.t))
                .font(SD.body(13).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .leading)
            Rectangle().fill(teamColor(event.team)).frame(width: 3, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(StatFormat.eventTitle(event)).font(SD.body(15).weight(.semibold))
                Text(detailText).font(SD.body(13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "play.circle").foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var detailText: String {
        let p = report.label(event.playerKey), o = report.label(event.otherKey)
        let d = event.detail
        switch event.type {
        case "pass", "handoff":
            let ft = d["distance_ft"]?.number.map { " · \(Int($0)) ft" } ?? ""
            return "\(p) → \(o)\(ft)"
        case "assist": return "\(p) to \(o)"
        case "ball_screen":
            let action = d["screener_action"]?.string.map { " · \($0)" } ?? ""
            return "\(p) screens for \(o)\(action)"
        case "off_ball_screen":
            let kind = d["kind"]?.string.map { StatFormat.kind($0) } ?? "Screen"
            return "\(kind): \(p) for \(o)"
        case "drive":
            var parts = [p]
            if let g = d["gain_ft"]?.number { parts.append("\(Int(g)) ft") }
            if d["beat_defender"]?.bool == true { parts.append("beat his man") }
            if let r = d["result"]?.string { parts.append("→ \(StatFormat.kind(r))") }
            return parts.joined(separator: " · ")
        case "cut":
            let kind = d["kind"]?.string.map { StatFormat.kind($0) } ?? "Cut"
            return "\(kind) · \(p)"
        case "steal": return "\(p) from \(o)"
        case "turnover": return o.isEmpty ? p : "\(p) · stolen by \(o)"
        case "mistake": return d["note"]?.string ?? (o.isEmpty ? p : "\(p) with \(o)")
        default: return p
        }
    }
}

// MARK: - Replay

/// Everyone's position on the floor, played back over time.
struct ReplayPage: View {
    let report: GameReport
    var onClip: (ClipRequest) -> Void

    @State private var t = 0.0
    @State private var playing = false
    @State private var speed = 1.0
    @State private var showPaths = true
    @State private var showFeet = true
    @State private var hasFeet = false
    @State private var motion: ReplayMotion?
    @State private var lastTick: Date?

    private var frames: [ReplayFrame] { report.replay?.frames ?? [] }
    private var duration: Double { motion?.t1 ?? frames.last?.t ?? report.meta.durationS }

    var body: some View {
        if frames.isEmpty {
            ContentUnavailableView("No replay for this game", systemImage: "figure.run")
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    TimelineView(.animation(paused: !playing)) { tl in
                        court
                            .onChange(of: tl.date) { _, now in advance(now) }
                    }
                    controls
                    if let e = recentEvent {
                        Button { onClip(ClipRequest(e)) } label: { PlayRow(event: e, report: report) }
                            .padding(10)
                            .background(Theme.panel, in: .rect(cornerRadius: 14))
                            .foregroundStyle(.primary)
                    }
                    legend
                }
                .padding(.horizontal)
            }
            .task {
                guard motion == nil else { return }
                let r = report
                motion = await Task.detached(priority: .userInitiated) { ReplayMotion(report: r) }.value
                if let m = motion { t = m.t0 }
                hasFeet = frames.contains { $0.f?.isEmpty == false }
            }
        }
    }

    /// Smooth playback: moves t by real elapsed time every screen refresh.
    private func advance(_ now: Date) {
        guard playing else { lastTick = nil; return }
        if let last = lastTick { t += min(0.1, now.timeIntervalSince(last)) * speed }
        lastTick = now
        if t >= duration { t = motion?.t0 ?? 0 }
    }

    private var court: some View {
        let teams = Dictionary(report.players.map { ($0.key, $0.team) }, uniquingKeysWith: { a, _ in a })
        let numbers = Dictionary(report.players.map { ($0.key, $0.number) }, uniquingKeysWith: { a, _ in a })
        return FullCourtView(court: report.court) { map in
            Canvas { ctx, size in
                guard let m = motion else { return }
                let ftPx = map(1, 0).x - map(0, 0).x
                let P = m.frame(at: t)
                let ball = m.ball(at: t)
                // where everyone goes next, drawn like the Play Creator's lines
                if showPaths {
                    ReplayPaths.draw(ctx, m, at: t, map: map, teams: teams, selected: nil, showDone: false)
                }
                let r = m.radius * ftPx
                let holder = ball?.flying == false ? ball?.holder : nil
                for p in P {
                    let team = teams[p.key] ?? 2
                    let c = map(p.x, p.y)
                    let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                    ctx.fill(Path(ellipseIn: rect), with: .color(teamColor(team).opacity(team == 2 ? 0.5 : 1)))
                    if holder == p.key {
                        ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -2.5, dy: -2.5)), with: .color(Theme.amber), lineWidth: 2.5)
                    }
                    if let n = numbers[p.key], !n.isEmpty, r > 5 {
                        ctx.draw(Text(n).font(.system(size: max(7, r * 1.05), weight: .bold)).foregroundStyle(team == 0 ? SD.ink : SD.paper), at: c)
                    }
                }
                // both feet on top of each dot (when the camera's pose model saw the ankles)
                if showFeet {
                    for p in P {
                        guard let f = m.feet(p.key, at: t, around: (p.x, p.y)) else { continue }
                        let col = teamColor(teams[p.key] ?? 2).opacity(0.9)
                        let fr = max(1.8, 0.32 * ftPx)
                        for q in [f.left, f.right] {
                            let c = map(q.0, q.1)
                            ctx.fill(Path(roundedRect: CGRect(x: c.x - fr, y: c.y - fr * 0.7, width: 2 * fr, height: 1.4 * fr), cornerRadius: fr * 0.5),
                                     with: .color(col))
                            ctx.stroke(Path(roundedRect: CGRect(x: c.x - fr, y: c.y - fr * 0.7, width: 2 * fr, height: 1.4 * fr), cornerRadius: fr * 0.5),
                                       with: .color(.white), lineWidth: 1)
                        }
                    }
                }
                if let b = ball {
                    let c = map(b.x, b.y)
                    let shadow = CGRect(x: c.x - 0.5 * ftPx + b.z * ftPx, y: c.y - 0.38 * ftPx + b.z * ftPx, width: ftPx, height: 0.76 * ftPx)
                    ctx.fill(Path(ellipseIn: shadow), with: .color(.black.opacity(0.35 - b.z * 0.15)))
                    let br = (0.5 + b.z * 0.35) * ftPx
                    let up = b.z * 1.5 * ftPx
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - br, y: c.y - up - br, width: 2 * br, height: 2 * br)), with: .color(SD.ball))
                }
            }
        }
    }

    private var recentEvent: ReportEvent? {
        report.events.last { $0.t <= t && t - $0.t < 4 && $0.type != "assist" }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Slider(value: $t, in: (motion?.t0 ?? 0)...max(duration, (motion?.t0 ?? 0) + 1))
                .tint(Theme.clock)
            HStack {
                Text(StatFormat.clock(t)).monospacedDigit()
                Spacer()
                Button(speed < 1 ? "½×" : "\(Int(speed))×") { speed = speed >= 4 ? 0.5 : speed * 2 }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Playback speed")
                Toggle(isOn: $showPaths) { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath") }
                    .toggleStyle(.button)
                    .accessibilityLabel("Show where players go next")
                if hasFeet {
                    Toggle(isOn: $showFeet) { Image(systemName: "shoeprints.fill") }
                        .toggleStyle(.button)
                        .accessibilityLabel("Show players' feet")
                }
                Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") { playing.toggle() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.clock)
                Button("Video", systemImage: "film") { onClip(ClipRequest(title: "Video at \(StatFormat.clock(t))", at: t)) }
                    .buttonStyle(.bordered)
            }
            .font(SD.body(15))
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendDot(teamColor(0), report.teamName(0))
            legendDot(teamColor(1), report.teamName(1))
            legendDot(.gray, "Refs")
            legendDot(SD.ball, "Ball")
            Text("Lines: where they go next")
        }
        .font(SD.body(13))
        .foregroundStyle(.secondary)
    }

    private func legendDot(_ c: Color, _ s: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text(s) }
    }
}

// MARK: - Player

struct PlayerDetailView: View {
    let report: GameReport
    let playerKey: Int
    var onClip: (ClipRequest) -> Void

    var body: some View {
        if let p = report.player(playerKey) {
            let s = p.stats
            let shots = report.shots.filter { $0.playerKey == playerKey }
            let plays = PlayBreakdown(report: report, player: playerKey)
            ScrollView {
                VStack(spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                        tile("PTS", "\(s.int("pts"))")
                        tile("REB", "\(s.int("reb"))")
                        tile("AST", "\(s.int("ast"))")
                        tile("eFG", StatFormat.pct(Advanced.eFG(s)))
                        tile("TS", StatFormat.pct(Advanced.trueShooting(s)))
                        tile("USAGE", StatFormat.pct(Advanced.usage(s, team: report.stats(team: p.team))))
                    }
                    ShotChartView(court: report.court, shots: shots) { onClip(ClipRequest($0)) }
                    ZoneTable(shots: shots, court: report.court)
                    section("Plays", [
                        ("Drives", "\(plays.drives)"),
                        ("Beat his man on drives", "\(plays.drivesBeatDefender)"),
                        ("Assisted makes", "\(plays.assistedMakes) of \(plays.assistedMakes + plays.unassistedMakes)"),
                        ("Catch and shoot makes", "\(plays.catchAndShoot)"),
                        ("Passes (avg length)", "\(plays.passes) (\(StatFormat.number(plays.averagePassFt, digits: 0)) ft)"),
                        ("Ball screens set (roll/pop)", "\(plays.ballScreens) (\(plays.screenRolls)/\(plays.screenPops))"),
                        ("Off-ball screens set", "\(plays.offBallScreens.values.reduce(0, +))"),
                        ("Cuts", "\(plays.cuts.values.reduce(0, +))"),
                        ("Steals / turnovers", "\(s.int("stl")) / \(s.int("tov"))"),
                    ])
                    section("Movement", [
                        ("Touches", "\(s.int("touches"))"),
                        ("Time with the ball", StatFormat.clock(s["time_of_possession_s"])),
                        ("Distance run", "\(Int(p.distanceFt)) ft"),
                        ("Top speed", "\(StatFormat.number(p.topSpeedMph)) mph"),
                        ("Average speed", "\(StatFormat.number(p.avgSpeedMph)) mph"),
                        ("Time tracked", StatFormat.clock(p.secondsTracked)),
                    ])
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Every play").font(SD.body(17, weight: .semibold)).padding(.bottom, 6)
                        ForEach(report.events.filter { $0.playerKey == playerKey || $0.otherKey == playerKey }) { e in
                            Button { onClip(ClipRequest(e)) } label: { PlayRow(event: e, report: report) }
                                .foregroundStyle(.primary)
                            Divider().opacity(0.4)
                        }
                    }
                    .padding()
                    .background(Theme.panel, in: .rect(cornerRadius: 14))
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationTitle(p.displayName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(SD.title(24).weight(.heavy).monospacedDigit())
            Text(label).font(SD.body(11).weight(.bold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }

    private func section(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(SD.body(17, weight: .semibold)).padding(.bottom, 6)
            ForEach(rows, id: \.0) { r in
                HStack {
                    Text(r.0).foregroundStyle(.secondary)
                    Spacer()
                    Text(r.1).monospacedDigit()
                }
                .font(SD.body(15))
                .padding(.vertical, 6)
                Divider().opacity(0.4)
            }
        }
        .padding()
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }
}

// MARK: - Video

/// Plays the video around a moment, starting a few seconds before it.
struct ClipPlayerView: View {
    let request: ClipRequest
    let locator: VideoLocator

    /// With the game's stats loaded, the film opens with rings, paths and the ball drawn on it.
    var body: some View {
        let focus = GameFocus.shared
        if let report = focus.report {
            FilmView(request: request, locator: locator, report: report, source: focus.source)
        } else {
            PlainClipPlayerView(request: request, locator: locator)
        }
    }
}

struct PlainClipPlayerView: View {
    let request: ClipRequest
    let locator: VideoLocator
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player)
                } else if let problem {
                    ContentUnavailableView(problem, systemImage: "film.stack")
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            let lead = 3.0
            guard let spot = locator.locate(max(0, request.start - lead)) else {
                problem = "The video for this game isn't available. It may still be uploading."
                return
            }
            let p = AVPlayer(url: spot.url)
            await p.seek(to: CMTime(seconds: spot.offset, preferredTimescale: 600),
                         toleranceBefore: .zero, toleranceAfter: .zero)
            player = p
            p.play()
        }
        .onDisappear { player?.pause() }
    }
}
