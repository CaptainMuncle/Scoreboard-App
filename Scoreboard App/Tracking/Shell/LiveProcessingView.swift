import SwiftUI

// Live processing: watch the machine work on a game, like the website's #/processing screen.
// Upload → detection → stats, with the frame it is on (players boxed, ball circled), the court map,
// its pace, and the possession it is working on. Data: GET /api/sessions/{id}/processing (+ .jpg).

// MARK: - Model (every field optional so older servers still decode)

struct ProcessingInfo: Decodable {
    var id: String
    var name: String?
    var team_names: [String]?
    var state: String?
    var error: String?
    var recording: Bool?
    var stage: String
    var progress: Double?
    var seconds_received: Double?
    var seconds_processed: Double?
    var seconds_left: Double?
    var eta_s: Double?
    var feed: ProcFeed
    var has_frame: Bool?
    var game: ProcGame?
}

struct ProcFeed: Decodable {
    var stage: String?
    var upload: ProcUpload?
    var detect: ProcDetect?
    var analysis: ProcAnalysis?
    var dots: [ProcDot]?
    var ball: [Double]?
    var frame_t: Double?
}

struct ProcUpload: Decodable {
    var received: Double?
    var total: Double?
    var rate: Double?
    var eta_s: Double?
    var done: Bool?
}

struct ProcDetect: Decodable {
    var piece: Int?
    var t0: Double?
    var duration: Double?
    var frames_done: Int?
    var frames_total: Int?
    var game_t: Double?
    var fps: Double?
    var x_realtime: Double?
    var players_seen: Int?
    var ball_seen_pct: Double?
    var done: Bool?
}

struct ProcAnalysis: Decodable {
    var seconds: Double?
    var partial: Bool?
    var processed_to: Double?
}

/// [x_ft, y_ft, team, label, track id]
struct ProcDot: Decodable, Identifiable {
    var x: Double, y: Double, team: Int, label: String, tid: Int
    var id: Int { tid }
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self)
        y = try c.decode(Double.self)
        team = (try? c.decode(Int.self)) ?? -1
        label = (try? c.decode(String.self)) ?? ""
        tid = (try? c.decode(Int.self)) ?? Int.random(in: 100_000...999_999)
    }
}

struct ProcGame: Decodable {
    var score: [Int]?
    var teams: [ProcTeam]?
    var team_stats: [String: [String: Double]]?
    var possessions: [ProcPossession]?
    var possession_count: Int?
    var current: ProcPossession?
    var events: [ProcEvent]?
    var players: Int?
}

struct ProcTeam: Decodable { var id: Int; var name: String }

struct ProcPossession: Decodable, Identifiable {
    var n: Int
    var team: Int
    var t0: Double
    var t1: Double
    var touches: Int?
    var passes: Int?
    var players: [String]?
    var result: String?
    var id: Int { n }
}

struct ProcEvent: Decodable, Identifiable {
    var type: String
    var t: Double
    var player_label: String?
    var other_label: String?
    var made: Bool?
    var value: Double?
    var isFT = false
    var id: String { "\(t)-\(type)-\(player_label ?? "")" }

    private enum K: String, CodingKey { case type, t, player_label, other_label, detail }
    private enum D: String, CodingKey { case made, value, kind }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "play"
        t = (try? c.decode(Double.self, forKey: .t)) ?? 0
        player_label = try? c.decode(String.self, forKey: .player_label)
        other_label = try? c.decode(String.self, forKey: .other_label)
        if let d = try? c.nestedContainer(keyedBy: D.self, forKey: .detail) {
            made = try? d.decode(Bool.self, forKey: .made)
            value = try? d.decode(Double.self, forKey: .value)
            isFT = (try? d.decode(String.self, forKey: .kind)) == "FT"
        }
    }

    var title: String {
        switch type {
        case "shot":
            if isFT { return made == true ? "Free throw made" : "Free throw missed" }
            return "\(Int((value ?? 2).rounded()))PT \(made == true ? "make" : "miss")"
        case "ball_screen": return "Ball screen"
        case "off_ball_screen": return "Off-ball screen"
        default: return type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    var line: String {
        let p = player_label ?? "", o = other_label ?? ""
        switch type {
        case "pass", "handoff": return o.isEmpty ? p : "\(p) → \(o)"
        default: return o.isEmpty ? p : "\(p) · \(o)"
        }
    }
}

// MARK: - Client

extension ServerClient {
    func processing(sessionID: String) async throws -> ProcessingInfo {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/processing"))
        try checkStatus(d, r)
        return try JSONDecoder().decode(ProcessingInfo.self, from: d)
    }

    func processingFrame(sessionID: String) async throws -> Data {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/processing.jpg"))
        try checkStatus(d, r)
        return d
    }
}

extension SessionSummary {
    /// The server is working on this game right now (worth watching live).
    var isWorking: Bool {
        ["downloading", "processing", "waiting_for_segment", "analyzing", "live", "starting"].contains(state ?? "")
    }
}

// MARK: - View

struct LiveProcessingView: View {
    let sessionID: String
    private let hub = TrackingHub.shared

    @State private var info: ProcessingInfo?
    @State private var frame: UIImage?
    @State private var frameT: Double?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let info {
                    content(info)
                } else if let error {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark").font(SD.title(34)).foregroundStyle(Theme.amber)
                        Text(error).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 60)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .navigationTitle(info?.name ?? "Processing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 6) {
                    Circle().fill(step == .done ? Color.gray : Theme.rec).frame(width: 7, height: 7)
                    Text(info?.recording == true ? "LIVE" : step == .done ? "DONE" : "WORKING").font(SD.mono(12, weight: .semibold)).tracking(1.4)
                }
            }
        }
        .task(id: sessionID) { await poll() }
    }

    // MARK: polling

    private func poll() async {
        let client = hub.game.client
        var failures = 0
        while !Task.isCancelled {
            var wait = 1.0
            do {
                let p = try await client.processing(sessionID: sessionID)
                failures = 0
                error = nil
                if p.has_frame == true, p.feed.frame_t != frameT,
                   let d = try? await client.processingFrame(sessionID: sessionID), let img = UIImage(data: d) {
                    frame = img
                    frameT = p.feed.frame_t
                }
                withAnimation(.linear(duration: 0.9)) { info = p }
                if ["done", "error", "waiting_for_calibration"].contains(p.stage), p.recording != true { wait = 6 }
            } catch {
                failures += 1
                if info == nil { self.error = "Can't reach the computer. Check that it's on and connected." }
                wait = min(10, pow(2, Double(failures)))
            }
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    // MARK: steps

    enum Step: Int, CaseIterable { case upload, detect, stats, done
        var label: String { ["Upload", "Detect", "Stats", "Done"][rawValue] }
    }

    private var step: Step {
        guard let p = info else { return .upload }
        switch p.stage {
        case "uploading", "downloading": return .upload
        case "detecting", "queued": return .detect
        case "analyzing": return .stats
        case "done": return .done
        case "live": return (p.seconds_left ?? 0) > 0 ? .detect : .done
        default: return (p.feed.upload?.done == false) ? .upload : .detect
        }
    }

    @ViewBuilder
    private func content(_ p: ProcessingInfo) -> some View {
        if p.stage == "waiting_for_calibration" {
            message("viewfinder", "Set up the court", "Detection starts as soon as the court lines are marked once for this camera spot.")
        } else if p.stage == "error" {
            message("exclamationmark.triangle", "Processing stopped", p.error ?? "Something went wrong on the computer.")
        } else {
            steps
            uploadPanel(p)
            framePanel(p)
            pacePanel(p)
            courtPanel(p)
            if let g = p.game { statsPanels(p, g) }
            else if step != .upload {
                Text("Stats appear here after the first 15–20 seconds of work.").font(SD.body(13)).foregroundStyle(.secondary)
            }
        }
    }

    private func message(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.amber)
            Text(title).font(SD.title(24).weight(.bold))
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 50)
    }

    private var steps: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.rawValue) { s in
                let past = s.rawValue < step.rawValue, now = s == step
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle().fill(past ? Theme.go : now ? Theme.clock : Theme.line2).frame(height: 2)
                    HStack(spacing: 5) {
                        ZStack {
                            Circle().fill(past ? Theme.go : now ? Theme.clock : Theme.surface)
                            if past { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(SD.ink) }
                            else { Text("\(s.rawValue + 1)").font(SD.mono(11, weight: .semibold)).foregroundStyle(now ? SD.ink : .secondary) }
                        }
                        .frame(width: 18, height: 18)
                        Text(s.label.uppercased()).font(SD.mono(12, weight: .semibold)).tracking(1.2)
                            .foregroundStyle(now ? Theme.clock : past ? .primary : .secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func uploadPanel(_ p: ProcessingInfo) -> some View {
        if p.stage == "downloading" {
            bar(title: "Downloading the film", fraction: p.progress ?? 0, left: "", right: "")
        } else if let u = p.feed.upload, u.done != true, let total = u.total, total > 0 {
            let got = u.received ?? 0
            bar(title: "Uploading film", fraction: got / total,
                left: String(format: "%.0f / %.0f MB", got / 1e6, total / 1e6),
                right: (u.rate ?? 0) > 0 ? String(format: "%.1f MB/s · %@ left", (u.rate ?? 0) / 1e6, Self.eta(u.eta_s)) : "")
        }
    }

    private func bar(title: String, fraction: Double, left: String, right: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack { Text(title).font(SD.body(17, weight: .semibold)); Spacer(); Text("\(Int(fraction * 100))%").font(SD.score(18).monospacedDigit()) }
            ProgressView(value: min(1, max(0, fraction))).tint(Theme.clock)
            HStack { Text(left); Spacer(); Text(right) }.font(SD.body(13)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Theme.panel)
        .cameraFrame()
    }

    private func framePanel(_ p: ProcessingInfo) -> some View {
        let d = p.feed.detect
        return ZStack {
            Color.black
            if let frame {
                Image(uiImage: frame).resizable().scaledToFit()
            } else {
                Text(step == .upload ? "WAITING FOR FILM…" : d != nil ? "DETECTIONS ON DEVICE" : "STARTING…")
                    .font(SD.mono(13, weight: .semibold)).tracking(1.4).foregroundStyle(.secondary)
            }
            VStack {
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(step == .done ? Color.gray : Theme.rec).frame(width: 7, height: 7)
                        Text(["Uploading", "Detecting", "Building stats", "Done"][step.rawValue].uppercased())
                    }
                    Spacer()
                    Text(clk(d?.game_t ?? p.seconds_processed ?? 0)).font(SD.score(16).monospacedDigit()).foregroundStyle(Theme.clock)
                }
                Spacer()
                HStack {
                    Text("\(d?.players_seen ?? 0) PLAYERS · BALL \(Int(d?.ball_seen_pct ?? 0))%")
                    Spacer()
                    if let x = d?.x_realtime, x > 0 { Text(String(format: "%.1f× REAL TIME", x)) }
                }
            }
            .font(SD.mono(11, weight: .semibold)).tracking(1.4)
            .shadow(color: .black, radius: 2)
            .padding(10)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipped()
        .cameraFrame()
    }

    private func pacePanel(_ p: ProcessingInfo) -> some View {
        let d = p.feed.detect
        let total = p.seconds_received ?? 0, done = p.seconds_processed ?? 0
        return VStack(spacing: 0) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.surface)
                    Rectangle().fill(Theme.clock).frame(width: g.size.width * (total > 0 ? min(1, done / total) : 0))
                }
            }
            .frame(height: 4)
            HStack(spacing: 0) {
                cell(d?.fps.map { "\(Int($0.rounded()))" } ?? "–", "Frames/s")
                cell(d?.x_realtime.map { String(format: "%.1f×", $0) } ?? "–", "Real time")
                cell(clk(done), "of \(clk(total))")
                cell(step == .done ? "0:00" : p.eta_s.map { clk($0) } ?? "–", "Time left")
            }
        }
        .background(Theme.panel)
        .cameraFrame()
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(SD.score(22).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label.uppercased()).font(SD.mono(11, weight: .semibold)).tracking(1.4).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func courtPanel(_ p: ProcessingInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow("Court · live")
            FullCourtView(court: CourtGeometry()) { toScreen in
                ZStack(alignment: .topLeading) {
                    ForEach(p.feed.dots ?? []) { dot in
                        let pt = toScreen(dot.x, dot.y)
                        VStack(spacing: 1) {
                            if !dot.label.isEmpty { Text(dot.label).font(SD.mono(11, weight: .semibold)).shadow(color: .black, radius: 1) }
                            Circle().fill(teamColor(dot.team)).frame(width: 11, height: 11)
                                .overlay(Circle().stroke(.black, lineWidth: 1))
                        }
                        .position(x: pt.x, y: pt.y - (dot.label.isEmpty ? 0 : 6))
                    }
                    if let b = p.feed.ball, b.count == 2 {
                        let pt = toScreen(b[0], b[1])
                        Circle().fill(SD.ball).frame(width: 7, height: 7).position(pt)
                    }
                }
            }
        }
        .padding(10)
        .background(Theme.panel)
        .cameraFrame()
    }

    private func teamColor(_ t: Int) -> Color { t == 0 ? Theme.home : t == 1 ? Theme.away : .gray }

    private func teamName(_ p: ProcessingInfo, _ g: ProcGame, _ i: Int) -> String {
        if let n = p.team_names, n.count == 2 { return n[i] }
        return g.teams?.first { $0.id == i }?.name ?? (i == 0 ? "Home" : "Away")
    }

    @ViewBuilder
    private func statsPanels(_ p: ProcessingInfo, _ g: ProcGame) -> some View {
        let live = step != .done
        let ts = { (i: Int, k: String) -> Int in Int(g.team_stats?["\(i)"]?[k] ?? 0) }
        VStack(spacing: 0) {
            HStack {
                VStack(spacing: 4) {
                    Text(teamName(p, g, 0).uppercased()).font(SD.stat(14)).tracking(2)
                    Text("\(g.score?.first ?? 0)").font(SD.score(54).monospacedDigit())
                }.frame(maxWidth: .infinity)
                VStack(spacing: 6) {
                    Text(clk(p.feed.analysis?.processed_to ?? p.seconds_processed ?? 0)).font(SD.score(26).monospacedDigit()).foregroundStyle(Theme.clock)
                    Text(live ? "STATS SO FAR" : "FINAL · FILM").font(SD.mono(11, weight: .semibold)).tracking(2).foregroundStyle(.secondary)
                }
                VStack(spacing: 4) {
                    Text(teamName(p, g, 1).uppercased()).font(SD.stat(14)).tracking(2).foregroundStyle(Theme.away)
                    Text("\(g.score?.last ?? 0)").font(SD.score(54).monospacedDigit()).foregroundStyle(Theme.away)
                }.frame(maxWidth: .infinity)
            }
            .padding(.vertical, 14)
            Divider().overlay(Theme.line)
            HStack(spacing: 0) {
                pair("FG", "\(ts(0, "fgm"))/\(ts(0, "fga"))", "\(ts(1, "fgm"))/\(ts(1, "fga"))")
                pair("REB", "\(ts(0, "reb"))", "\(ts(1, "reb"))")
                pair("AST", "\(ts(0, "ast"))", "\(ts(1, "ast"))")
                pair("TO", "\(ts(0, "tov"))", "\(ts(1, "tov"))")
            }
        }
        .background(Theme.panel)
        .cameraFrame()

        if let cur = g.current {
            Eyebrow(live ? "Working on" : "Last possession").padding(.top, 6)
            HStack(spacing: 12) {
                Rectangle().fill(teamColor(cur.team)).frame(width: 4)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Possession \(cur.n) · \(teamName(p, g, cur.team))").font(SD.body(17, weight: .semibold))
                        Spacer()
                        Text("\(clk(cur.t0))–\(clk(cur.t1))").font(SD.score(14).monospacedDigit())
                    }
                    Text(possLine(cur)).font(SD.body(13)).foregroundStyle(.secondary)
                    let r = cur.result ?? ""
                    Text(r.isEmpty ? (live ? "In progress…" : "") : r.capitalized)
                        .font(SD.body(13).weight(.semibold))
                        .foregroundStyle(r.hasPrefix("made") ? Theme.go : r.isEmpty ? Theme.clock : Theme.stop)
                }
                .padding(.vertical, 12).padding(.trailing, 12)
            }
            .background(Theme.panel)
            .cameraFrame()
        }

        Eyebrow("Possessions · \(g.possession_count ?? 0)").padding(.top, 6)
        VStack(spacing: 0) {
            let older = Array((g.possessions ?? []).reversed().dropFirst().prefix(5))
            if older.isEmpty {
                Text("First possession in progress").foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(older) { q in
                HStack(spacing: 10) {
                    Rectangle().fill(teamColor(q.team)).frame(width: 4, height: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("#\(q.n) \(teamName(p, g, q.team))").font(SD.body(15).weight(.semibold))
                        Text(possLine(q)).font(SD.body(13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text((q.result ?? "—").capitalized).font(SD.body(13))
                    Text(clk(q.t0)).font(SD.score(12).monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider().overlay(Theme.line)
            }
        }
        .hairPanel(padding: 0)

        Eyebrow("Latest plays").padding(.top, 6)
        VStack(spacing: 0) {
            let evs = Array((g.events ?? []).reversed().prefix(8))
            if evs.isEmpty { Text("No plays yet").foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(evs) { e in
                HStack(spacing: 10) {
                    Text(clk(e.t)).font(SD.score(12).monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.title).font(SD.body(15).weight(.semibold))
                        Text(e.line).font(SD.body(13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider().overlay(Theme.line)
            }
        }
        .hairPanel(padding: 0)

        Text(live ? "Stats refresh every 15–30 seconds while it works." : "\(g.players ?? 0) players tracked.")
            .font(SD.body(13)).foregroundStyle(.secondary)
    }

    private func pair(_ label: String, _ a: String, _ b: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(a).font(SD.score(16).monospacedDigit())
                Text("·").foregroundStyle(.secondary)
                Text(b).font(SD.score(16).monospacedDigit()).foregroundStyle(Theme.away)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(SD.mono(11, weight: .semibold)).tracking(1.4).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func possLine(_ q: ProcPossession) -> String {
        let t = q.touches ?? 0, ps = q.passes ?? 0
        var s = "\(t) touch\(t == 1 ? "" : "es") · \(ps) pass\(ps == 1 ? "" : "es")"
        if let pl = q.players, !pl.isEmpty { s += " · " + pl.prefix(3).joined(separator: ", ") }
        return s
    }

    /// Game time "M:SS".
    private func clk(_ s: Double) -> String {
        let w = max(0, Int(s))
        return "\(w / 60):" + String(format: "%02d", w % 60)
    }

    private static func eta(_ s: Double?) -> String {
        guard let s else { return "–" }
        if s < 60 { return "\(max(1, Int(s)))s" }
        return "\(Int(s) / 60)m \(String(format: "%02d", Int(s) % 60))s"
    }
}
