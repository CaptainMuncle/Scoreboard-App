import SwiftUI

/// A request to watch the video around a moment of the game.
struct ClipRequest: Identifiable {
    let id = UUID()
    let title: String
    let start: Double
    let end: Double

    init(_ event: ReportEvent) {
        title = StatFormat.eventTitle(event)
        start = event.t
        end = event.tEnd ?? event.t
    }

    init(title: String, at t: Double) {
        self.title = title
        start = t
        end = t
    }
}

/// One game: stats, shot chart, box score, plays and a court replay.
struct GameDetailView: View {
    let source: GameSource
    private let hub = TrackingHub.shared

    enum Page: String, CaseIterable, Identifiable {
        case summary = "Summary", review = "Review", shots = "Shots", box = "Box", plays = "Plays", replay = "Replay"
        var id: String { rawValue }
    }

    @State private var report: GameReport?
    @State private var summary: SessionSummary?
    @State private var loadError: String?
    @State private var page: Page = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "openDemo"),
           let p = Page.allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) { return p }
        #endif
        return .summary
    }()
    @State private var clip: ClipRequest?
    @State private var playerKey: Int?
    /// Court setup in the app: a still from the game's video to mark the court on.
    @State private var courtPhoto: CourtPhoto?
    @State private var courtError: String?
    @State private var loadingPhoto = false

    struct CourtPhoto: Identifiable {
        let id = UUID()
        let image: UIImage
        var guess: CourtCalibration? = nil
    }

    private var locator: VideoLocator {
        switch source {
        case .demo:
            return .demo
        case .server(let id, _):
            let client = hub.game.client
            return VideoLocator(segments: summary?.segments ?? []) { client.videoURL(sessionID: id, segment: $0) }
        case .local:
            return VideoLocator(segments: []) { _ in nil }
        }
    }

    var body: some View {
        Group {
            if let report {
                VStack(spacing: 0) {
                    Picker("Page", selection: $page) {
                        ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    pageView(report)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            } else if case .server(let id, _) = source, let summary, loadError == nil, !summary.needsCourtSetup,
                      summary.isWorking || (summary.segments_received ?? 0) > 0 {
                // Not done yet: watch the machine work (frame, court map, pace, stats so far).
                LiveProcessingView(sessionID: id)
            } else {
                notReady
            }
        }
        .background(Theme.background)
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if report != nil, case .server(let id, _) = source, summary?.isWorking == true {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { LiveProcessingView(sessionID: id) } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Theme.rec).frame(width: 7, height: 7)
                            Text("LIVE").font(SD.mono(12, weight: .semibold)).tracking(1.4)
                        }
                    }
                }
            }
        }
        .task { await load() }
        // Opening a game makes it the current game in Replay, Stats and Players (as on the website).
        .onAppear { GameFocus.shared.select(source) }
        // Keep checking while the stats are still being made (they fill in as it works).
        .task(id: report == nil) {
            guard case .server = source else { return }
            while (report == nil || summary?.isWorking == true), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(report == nil ? 5 : 15))
                await load()
            }
        }
        .sheet(item: $clip) { ClipPlayerView(request: $0, locator: locator) }
        .fullScreenCover(item: $courtPhoto) { photo in
            CourtSetupView(image: photo.image, start: photo.guess, court: summary?.court ?? hub.settings.court,
                           guessed: photo.guess != nil) { cal in
                hub.game.shareCourtLabel(image: photo.image, calibration: cal, guess: photo.guess)
                Task { await saveCourt(cal) }
            }
        }
        .navigationDestination(item: $playerKey) { key in
            if let report { PlayerDetailView(report: report, playerKey: key) { clip = $0 } }
        }
    }

    @ViewBuilder
    private func pageView(_ report: GameReport) -> some View {
        switch page {
        case .summary: SummaryPage(report: report)
        case .review: ReviewPage(report: report, source: source, locator: locator)
        case .shots: ShotsPage(report: report) { clip = $0 }
        case .box: BoxScorePage(report: report) { playerKey = $0 }
        case .plays: PlaysPage(report: report) { clip = $0 }
        case .replay: ReplayPage(report: report) { clip = $0 }
        }
    }

    private func load() async {
        switch source {
        case .demo:
            do { report = try VideoLocator.demoReport() } catch { loadError = "The demo game is missing from this build." }
        case .server(let id, _):
            let client = hub.game.client
            do {
                let s = try await client.summary(sessionID: id)
                summary = s
                if s.has_report == true { report = try await client.report(sessionID: id) }
                loadError = nil
            } catch {
                loadError = "Can't reach SCOPED Cloud. Check your internet connection and try again."
            }
        case .local(let id, _):
            do { report = try LocalGameStore.report(id) } catch { loadError = "This game's stats couldn't be opened." }
        }
    }

    /// Gets a still from the game's video and opens court setup on it.
    private func openCourtSetup() async {
        guard case .server(let id, _) = source else { return }
        loadingPhoto = true
        defer { loadingPhoto = false }
        do {
            let data = try await hub.game.client.frameJPEG(sessionID: id)
            guard let image = UIImage(data: data) else { throw ServerError.noServer }
            courtError = nil
            // Let the court finder try first: when it's sure there's nothing to tap; otherwise it
            // shows its best guess so the coach only checks it ("Looks right?") or drags a dot.
            let reply = try? await hub.game.client.courtGuess(sessionID: id)
            if reply?.applied == true {
                await load()
                return
            }
            courtPhoto = CourtPhoto(image: image, guess: reply?.guess ?? reply?.calibration)
        } catch {
            courtError = "Couldn't get a picture from the video yet. Wait a few seconds and try again."
        }
    }

    private func saveCourt(_ cal: CourtCalibration) async {
        guard case .server(let id, _) = source else { return }
        do {
            try await hub.game.client.putCalibration(sessionID: id, cal)
            courtError = nil
            await load()
        } catch {
            courtError = "Couldn't save the court setup. Check your connection and try again."
        }
    }

    // MARK: Not ready yet

    private var notReady: some View {
        VStack(spacing: 16) {
            Spacer()
            if let loadError {
                Image(systemName: "wifi.exclamationmark").font(SD.title(34)).foregroundStyle(Theme.amber)
                Text(loadError).multilineTextAlignment(.center)
            } else if let summary {
                if summary.needsCourtSetup {
                    Image(systemName: "viewfinder").font(.system(size: 48)).foregroundStyle(Theme.amber)
                    Text("Set up the court").font(SD.title(24).weight(.bold))
                    Text("Mark 6 or more court spots (corners, lane, free-throw line, half court) and the rims on a still from the video. You only do this once per camera spot.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button(loadingPhoto ? "Finding the court…" : "Set up court") { Task { await openCourtSetup() } }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.clock)
                        .controlSize(.large)
                        .disabled(loadingPhoto)
                    Text(courtError ?? "Save, and stats start on their own.")
                        .font(SD.body(13)).foregroundStyle(courtError == nil ? .secondary : Theme.amber)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView(value: summary.progress ?? 0)
                        .tint(Theme.clock)
                        .frame(maxWidth: 260)
                    Text(summary.statusText).font(SD.body(17, weight: .semibold))
                    Text("Stats appear here when SCOPED Cloud finishes. You can leave this screen.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Summary

struct SummaryPage: View {
    let report: GameReport
    /// The Stats tab shows its own scoreboard above this page.
    var showsScore = true

    var body: some View {
        let a = report.stats(team: 0), b = report.stats(team: 1)
        ScrollView {
            VStack(spacing: 16) {
                if showsScore { scoreHeader(a, b) }
                compare("Shooting", [
                    row("FG", "\(a.int("fgm"))/\(a.int("fga"))", "\(b.int("fgm"))/\(b.int("fga"))"),
                    row("FG%", StatFormat.pct(Advanced.fgPct(a)), StatFormat.pct(Advanced.fgPct(b))),
                    row("3PT", "\(a.int("tpm"))/\(a.int("tpa"))", "\(b.int("tpm"))/\(b.int("tpa"))"),
                    row("3P%", StatFormat.pct(Advanced.threePct(a)), StatFormat.pct(Advanced.threePct(b))),
                    row("FT", "\(a.int("ftm"))/\(a.int("fta"))", "\(b.int("ftm"))/\(b.int("fta"))"),
                    row("Effective FG%", StatFormat.pct(Advanced.eFG(a)), StatFormat.pct(Advanced.eFG(b))),
                    row("True shooting", StatFormat.pct(Advanced.trueShooting(a)), StatFormat.pct(Advanced.trueShooting(b))),
                ])
                compare("Possessions", [
                    row("Points per possession", StatFormat.number(Advanced.pointsPerPossession(a), digits: 2),
                        StatFormat.number(Advanced.pointsPerPossession(b), digits: 2)),
                    row("Possessions", StatFormat.number(Advanced.possessions(a), digits: 0),
                        StatFormat.number(Advanced.possessions(b), digits: 0)),
                    row("Turnover rate", StatFormat.pct(Advanced.turnoverPct(a)), StatFormat.pct(Advanced.turnoverPct(b))),
                    row("Off. rebound %", StatFormat.pct(Advanced.offensiveReboundPct(a, opponent: b)),
                        StatFormat.pct(Advanced.offensiveReboundPct(b, opponent: a))),
                    row("Time with ball", StatFormat.clock(a["time_of_possession_s"]), StatFormat.clock(b["time_of_possession_s"])),
                ])
                compare("Box score", [
                    row("Rebounds (off/def)", "\(a.int("reb")) (\(a.int("oreb"))/\(a.int("dreb")))",
                        "\(b.int("reb")) (\(b.int("oreb"))/\(b.int("dreb")))"),
                    row("Assists", "\(a.int("ast"))", "\(b.int("ast"))"),
                    row("Turnovers", "\(a.int("tov"))", "\(b.int("tov"))"),
                    row("Steals", "\(a.int("stl"))", "\(b.int("stl"))"),
                    row("Assist / turnover", StatFormat.number(Advanced.assistToTurnover(a)),
                        StatFormat.number(Advanced.assistToTurnover(b))),
                ])
                playsCompare
                qualityNote
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
    }

    private var playsCompare: some View {
        let pa = PlayBreakdown(report: report, team: 0), pb = PlayBreakdown(report: report, team: 1)
        return compare("Plays", [
            row("Passes", "\(pa.passes)", "\(pb.passes)"),
            row("Assisted makes", StatFormat.pct(pa.assistedPct), StatFormat.pct(pb.assistedPct)),
            row("Drives (beat man)", "\(pa.drives) (\(pa.drivesBeatDefender))", "\(pb.drives) (\(pb.drivesBeatDefender))"),
            row("Ball screens", "\(pa.ballScreens)", "\(pb.ballScreens)"),
            row("Off-ball screens", "\(pa.offBallScreens.values.reduce(0, +))", "\(pb.offBallScreens.values.reduce(0, +))"),
            row("Cuts", "\(pa.cuts.values.reduce(0, +))", "\(pb.cuts.values.reduce(0, +))"),
            row("Hand-offs", "\(pa.handoffs)", "\(pb.handoffs)"),
        ])
    }

    private func scoreHeader(_ a: StatLine, _ b: StatLine) -> some View {
        HStack {
            teamScore(report.teamName(0), a.int("pts"), color: teamColor(0))
            Text(StatFormat.clock(report.meta.durationS))
                .font(SD.body(13).monospacedDigit())
                .foregroundStyle(.secondary)
            teamScore(report.teamName(1), b.int("pts"), color: teamColor(1))
        }
        .padding()
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }

    private func teamScore(_ name: String, _ pts: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(name.uppercased()).font(SD.body(13).weight(.bold)).foregroundStyle(color).lineLimit(1)
            Text("\(pts)").font(SD.score(44).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
    }

    private typealias Row = (label: String, a: String, b: String)
    private func row(_ l: String, _ a: String, _ b: String) -> Row { (l, a, b) }

    private func compare(_ title: String, _ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(SD.body(17, weight: .semibold))
                Spacer()
                Text(report.teamName(0)).frame(width: 84, alignment: .trailing).foregroundStyle(teamColor(0))
                Text(report.teamName(1)).frame(width: 84, alignment: .trailing).foregroundStyle(teamColor(1))
            }
            .font(SD.body(13).weight(.semibold))
            .lineLimit(1)
            .padding(.bottom, 6)
            ForEach(rows, id: \.label) { r in
                HStack {
                    Text(r.label).foregroundStyle(.secondary)
                    Spacer()
                    Text(r.a).frame(width: 84, alignment: .trailing)
                    Text(r.b).frame(width: 84, alignment: .trailing)
                }
                .font(SD.body(15).monospacedDigit())
                .padding(.vertical, 6)
                Divider().opacity(0.4)
            }
        }
        .padding()
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }

    @ViewBuilder
    private var qualityNote: some View {
        if let q = report.quality {
            Text("Tracking quality: ball seen \(StatFormat.number(q.ballSeenPct, digits: 0))% of the time · ball holder known \(StatFormat.number(q.possessionKnownPct, digits: 0))%. Higher camera spots and better light raise these.")
                .font(SD.body(13))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Box score

struct BoxScorePage: View {
    let report: GameReport
    var onPlayer: (Int) -> Void
    @State private var team = 0

    private struct Column: Identifiable {
        let id: String
        let width: CGFloat
        let value: (ReportPlayer?, StatLine) -> String
    }

    private var columns: [Column] {
        let teamLine = report.stats(team: team)
        return [
            Column(id: "PTS", width: 40) { _, s in "\(s.int("pts"))" },
            Column(id: "FG", width: 48) { _, s in "\(s.int("fgm"))-\(s.int("fga"))" },
            Column(id: "3PT", width: 48) { _, s in "\(s.int("tpm"))-\(s.int("tpa"))" },
            Column(id: "FT", width: 48) { _, s in "\(s.int("ftm"))-\(s.int("fta"))" },
            Column(id: "REB", width: 40) { _, s in "\(s.int("reb"))" },
            Column(id: "AST", width: 40) { _, s in "\(s.int("ast"))" },
            Column(id: "STL", width: 40) { _, s in "\(s.int("stl"))" },
            Column(id: "TO", width: 40) { _, s in "\(s.int("tov"))" },
            Column(id: "eFG", width: 48) { _, s in StatFormat.pct(Advanced.eFG(s)) },
            Column(id: "TS", width: 48) { _, s in StatFormat.pct(Advanced.trueShooting(s)) },
            Column(id: "USG", width: 48) { _, s in StatFormat.pct(Advanced.usage(s, team: teamLine)) },
            Column(id: "TCH", width: 40) { _, s in "\(s.int("touches"))" },
            Column(id: "DRV", width: 40) { _, s in "\(s.int("drives"))" },
            Column(id: "SCR", width: 40) { _, s in "\(s.int("ball_screens_set") + s.int("off_ball_screens_set"))" },
            Column(id: "BALL", width: 48) { _, s in StatFormat.clock(s["time_of_possession_s"]) },
            Column(id: "FT RUN", width: 60) { p, _ in p.map { "\(Int($0.distanceFt))" } ?? "" },
            Column(id: "TOP MPH", width: 64) { p, _ in p.map { StatFormat.number($0.topSpeedMph) } ?? "" },
        ]
    }

    var body: some View {
        VStack(spacing: 8) {
            Picker("Team", selection: $team) {
                Text(report.teamName(0)).tag(0)
                Text(report.teamName(1)).tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ScrollView([.vertical]) {
                HStack(alignment: .top, spacing: 0) {
                    // Player names stay put while the numbers scroll sideways.
                    VStack(alignment: .leading, spacing: 0) {
                        cell("PLAYER", width: 110, header: true, alignment: .leading)
                        ForEach(report.roster(team: team)) { p in
                            Button { onPlayer(p.key) } label: {
                                HStack(spacing: 4) {
                                    Text(p.displayName).lineLimit(1)
                                    Image(systemName: "chevron.right").font(SD.body(11)).foregroundStyle(.tertiary)
                                }
                                .frame(width: 110, height: 44, alignment: .leading)
                            }
                            .foregroundStyle(teamColor(team))
                        }
                        cell("TEAM", width: 110, header: true, alignment: .leading)
                    }
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) { ForEach(columns) { cell($0.id, width: $0.width, header: true) } }
                            ForEach(report.roster(team: team)) { p in
                                HStack(spacing: 0) {
                                    ForEach(columns) { c in cell(c.value(p, p.stats), width: c.width) }
                                }
                            }
                            HStack(spacing: 0) {
                                ForEach(columns) { c in
                                    cell(c.value(nil, report.stats(team: team)), width: c.width, header: true)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal)
                Text("Tap a player for their shot chart and plays. eFG = effective FG%, TS = true shooting, USG = share of team possessions used, TCH = touches, DRV = drives, SCR = screens set, BALL = time holding the ball.")
                    .font(SD.body(13))
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    private func cell(_ text: String, width: CGFloat, header: Bool = false, alignment: Alignment = .trailing) -> some View {
        Text(text)
            .font(header ? SD.mono(11, weight: .bold) : SD.stat(15).monospacedDigit())
            .foregroundStyle(header ? .secondary : .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: width, height: header ? 32 : 44, alignment: alignment)
    }
}
