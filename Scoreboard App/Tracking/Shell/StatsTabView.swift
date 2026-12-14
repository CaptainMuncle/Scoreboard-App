import SwiftUI

/// Stats tab: the scoreboard keeps itself from the film; the stats sit below it.
struct StatsTab: View {
    @Binding var tab: AppTab
    @State private var clip: ClipRequest?
    @State private var playerKey: Int?
    @AppStorage("statsPage") private var pageRaw = Page.summary.rawValue
    private var focus: GameFocus { GameFocus.shared }

    enum Page: String, CaseIterable, Identifiable {
        case summary = "Summary", shots = "Shots", box = "Box", plays = "Plays", coach = "Coach"
        var id: String { rawValue }
    }
    private var page: Page { Page(rawValue: pageRaw) ?? .summary }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                GameBar {
                    Button("Replay") { tab = .replay }.buttonStyle(ChipButtonStyle())
                }
                .padding(.horizontal)
                if let r = focus.report {
                    ScoreHeader(report: r).padding(.horizontal)
                    Picker("Page", selection: $pageRaw) {
                        ForEach(Page.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    pageView(r).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    FocusNotReady(focus: focus)
                    Spacer()
                }
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .task { await focus.load() }
            .sheet(item: $clip) { ClipPlayerView(request: $0, locator: focus.locator) }
            .navigationDestination(item: $playerKey) { key in
                if let r = focus.report { PlayerDetailView(report: r, playerKey: key) { clip = $0 } }
            }
        }
    }

    @ViewBuilder
    private func pageView(_ r: GameReport) -> some View {
        switch page {
        case .summary: SummaryPage(report: r, showsScore: false)
        case .shots: ShotsPage(report: r) { clip = $0 }
        case .box: BoxScorePage(report: r) { playerKey = $0 }
        case .plays: PlaysPage(report: r) { clip = $0 }
        case .coach: CoachPage(report: r, lens: focus.lens)
        }
    }
}

/// Scoreboard header: score in LED digits, game length, and a six-stat strip.
struct ScoreHeader: View {
    let report: GameReport

    var body: some View {
        let a = report.stats(team: 0), b = report.stats(team: 1)
        let made = report.shots.filter(\.made).count
        VStack(alignment: .leading, spacing: 6) {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                side(report.teamName(0), a.int("pts"), Theme.home)
                VStack(spacing: 6) {
                    Text(StatFormat.clock(report.meta.durationS)).font(.seg(28)).foregroundStyle(Theme.accent)
                        .shadow(color: Theme.accent.opacity(0.45), radius: 6)
                    Text("FINAL · FILM").font(.cond(11)).tracking(2).foregroundStyle(.secondary)
                }
                side(report.teamName(1), b.int("pts"), Theme.away)
            }
            .padding(.vertical, 14)
            Rectangle().fill(Theme.line).frame(height: 1)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 0) {
                cell("FG", "\(a.int("fgm"))/\(a.int("fga"))", "\(b.int("fgm"))/\(b.int("fga"))")
                cell("3PT", "\(a.int("tpm"))/\(a.int("tpa"))", "\(b.int("tpm"))/\(b.int("tpa"))")
                cell("REB", "\(a.int("reb"))", "\(b.int("reb"))")
                cell("AST", "\(a.int("ast"))", "\(b.int("ast"))")
                cell("TO", "\(a.int("tov"))", "\(b.int("tov"))")
                cell("PTS/POSS", StatFormat.number(Advanced.pointsPerPossession(a), digits: 2), StatFormat.number(Advanced.pointsPerPossession(b), digits: 2))
            }
        }
        .cameraFrame()
        Text("Score kept by the camera from \(made) made shot\(made == 1 ? "" : "s").")
            .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func side(_ name: String, _ pts: Int, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(name.uppercased()).font(.cond(14)).tracking(2).foregroundStyle(color).lineLimit(1)
            SegmentText(text: Theme.digits(pts, width: pts > 99 ? 3 : 2), color: color, size: 54)
        }
        .frame(maxWidth: .infinity)
    }

    private func cell(_ label: String, _ a: String, _ b: String) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(a).foregroundStyle(Theme.home)
                Text("·").foregroundStyle(.tertiary)
                Text(b).foregroundStyle(Theme.away)
            }
            .font(.seg(17))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(label).font(.cond(10)).tracking(1.4).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .overlay(Rectangle().stroke(Theme.line, lineWidth: 0.5))
    }
}

private struct FlagTally: Identifiable { let key: Int; let good: Int; let bad: Int; var id: Int { key } }

/// Coach page: flags by rule and by player, action mix by group, defense roles.
struct CoachPage: View {
    let report: GameReport
    let lens: LensSummary?

    var body: some View {
        ScrollView {
            if let lens {
                VStack(spacing: 12) {
                    rules(lens)
                    mix(lens)
                    flagsByPlayer(lens)
                    defense(lens)
                    Text("Flags follow the rules on the Team tab. Grades use the level set there too.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            } else {
                ProgressView("Reading the film…").padding(40)
            }
        }
    }

    private func rules(_ l: LensSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow("Flags by rule")
            ForEach(l.rules.filter { $0.count > 0 }) { r in
                HStack {
                    Circle().fill(r.good ? Theme.go : Theme.stop).frame(width: 8, height: 8)
                    Text(r.name).font(.subheadline)
                    Spacer()
                    Text("\(r.count)").font(.seg(16))
                }
                .padding(.vertical, 3)
            }
            if l.rules.allSatisfy({ $0.count == 0 }) { Text("No flags in this game.").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairPanel()
    }

    private func mix(_ l: LensSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("What each team did most")
            ForEach([0, 1], id: \.self) { team in
                let m = l.teamMix[team] ?? [:]
                let total = max(1, m.values.reduce(0, +))
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.teamName(team).uppercased()).font(.cond(13)).tracking(1).foregroundStyle(teamColor(team))
                    GeometryReader { geo in
                        HStack(spacing: 1) {
                            ForEach(ActionCategory.all) { c in
                                let n = m[c.id] ?? 0
                                if n > 0 {
                                    Rectangle().fill(c.color).frame(width: max(2, geo.size.width * CGFloat(n) / CGFloat(total) - 1))
                                }
                            }
                        }
                    }
                    .frame(height: 12)
                    .clipShape(.rect(cornerRadius: 2))
                    FlowRow(spacing: 10) {
                        ForEach(ActionCategory.all) { c in
                            if let n = m[c.id], n > 0 {
                                Text("\(c.name) \(n)").font(.caption2).foregroundStyle(c.color)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairPanel()
    }

    private func flagsByPlayer(_ l: LensSummary) -> some View {
        let byPlayer = Dictionary(grouping: l.flags.filter { $0.playerKey != nil }, by: { $0.playerKey! })
        let rows = byPlayer.map { FlagTally(key: $0.key, good: $0.value.filter(\.good).count, bad: $0.value.filter { !$0.good }.count) }
            .sorted { $0.bad - $0.good > $1.bad - $1.good }
        return VStack(alignment: .leading, spacing: 6) {
            Eyebrow("Flags by player")
            ForEach(rows) { r in
                HStack {
                    Text(report.label(r.key)).font(.subheadline).foregroundStyle(teamColor(report.player(r.key)?.team))
                    Spacer()
                    Text("✓ \(r.good)").font(.caption.monospacedDigit()).foregroundStyle(Theme.go)
                    Text("✕ \(r.bad)").font(.caption.monospacedDigit()).foregroundStyle(Theme.stop).frame(width: 44, alignment: .trailing)
                }
                .padding(.vertical, 2)
            }
            if rows.isEmpty { Text("No player flags.").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairPanel()
    }

    private func defense(_ l: LensSummary) -> some View {
        let keys = l.defense.keys.filter { (report.player($0)?.team ?? 2) != 2 }
            .sorted { (report.player($0)?.team ?? 2, $0) < (report.player($1)?.team ?? 2, $1) }
        return VStack(alignment: .leading, spacing: 6) {
            Eyebrow("Defense: where each player stood")
            HStack(spacing: 10) {
                legend(Theme.accent, "On ball"); legend(Theme.go, "Deny"); legend(Theme.amber, "Gap"); legend(Theme.away, "Help"); legend(Theme.stop, "Out")
            }
            ForEach(keys, id: \.self) { k in
                let d = l.defense[k]!
                HStack(spacing: 8) {
                    Text(report.label(k)).font(.caption).lineLimit(1).frame(width: 96, alignment: .leading)
                    GeometryReader { geo in
                        let w = geo.size.width
                        HStack(spacing: 0) {
                            Rectangle().fill(Theme.accent).frame(width: w * d.onBall)
                            Rectangle().fill(Theme.go).frame(width: w * d.deny)
                            Rectangle().fill(Theme.amber).frame(width: w * d.gap)
                            Rectangle().fill(Theme.away).frame(width: w * d.help)
                            Rectangle().fill(Theme.stop).frame(width: w * d.out)
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(height: 10)
                    .clipShape(.rect(cornerRadius: 2))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairPanel()
    }

    private func legend(_ c: Color, _ s: String) -> some View {
        HStack(spacing: 3) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 8, height: 8); Text(s).font(.caption2).foregroundStyle(.secondary) }
    }
}
