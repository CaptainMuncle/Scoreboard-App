import SwiftUI

/// Where an imported game is, minute by minute: made ready on the phone, sent to SCOPED Cloud,
/// tracked there, then stats. Film goes up in 1-minute pieces, so each cell is a minute of the game.
struct FilmPipeline: Equatable {
    enum Cell: Equatable { case waiting, ready, sent, tracked }
    enum Step: Int, CaseIterable {
        case ready, send, track, stats
        var title: String {
            switch self {
            case .ready: "Ready"
            case .send: "Send"
            case .track: "Track"
            case .stats: "Stats"
            }
        }
    }

    var total: Int
    var prepared: Int
    var sent: Int
    var tracked: Int
    var hasStats = false
    var needsCourt = false
    /// SCOPED Cloud is downloading it from a link (0...1, or nil if not).
    var downloading: Double?
    /// For one long piece (a link), how far tracking is through it.
    var trackFraction: Double?
    var failed: String?
    /// "minute" when each piece is a minute, otherwise "part".
    var unit = "minute"

    func cell(_ i: Int) -> Cell {
        if i < tracked { return .tracked }
        if i < sent { return .sent }
        if i < prepared { return .ready }
        return .waiting
    }

    var current: Step {
        if downloading != nil { return .send }
        if prepared < total { return .ready }
        if sent < total { return .send }
        if tracked < total { return .track }
        return .stats
    }

    func isDone(_ step: Step) -> Bool {
        switch step {
        case .ready: prepared >= total
        case .send: sent >= total && downloading == nil
        case .track: tracked >= total
        case .stats: hasStats && tracked >= total
        }
    }

    /// One plain line: what's happening right now.
    var headline: String {
        if let failed { return failed }
        if let d = downloading { return d > 0 ? "SCOPED Cloud is downloading the game · \(Int(d * 100))%" : "SCOPED Cloud is downloading the game…" }
        if needsCourt && tracked == 0 && sent > 0 { return "Set up the court and tracking starts right away" }
        if prepared < total { return "Getting \(unit) \(prepared + 1) of \(total) ready" + (sent > 0 ? " · \(sent) sent" : "") }
        if sent < total { return "Sending \(unit) \(sent + 1) of \(total)" + (tracked > 0 ? " · \(tracked) tracked" : "") }
        if tracked < total {
            if total == 1, let f = trackFraction, f > 0 { return "Tracking · \(Int(f * 100))%" }
            return "Tracking \(unit) \(tracked + 1) of \(total)" + (hasStats ? " · stats so far ready" : "")
        }
        return hasStats ? "Stats ready" : "Building stats…"
    }
}

extension FilmPipeline {
    /// From what the phone knows (an import) and what SCOPED Cloud says (the game).
    @MainActor
    static func make(job: ImportJob?, summary: SessionSummary?) -> FilmPipeline {
        let received = summary?.segments_received ?? 0
        let processed = summary?.segments_processed ?? 0
        let upload = (job?.sessionID ?? summary?.id).flatMap { UploadStatus.shared.games[$0] }
        let total = max(job?.pieceCount ?? 0, received, processed, 1)
        let prepared = job.map { $0.pieceCount == nil ? 0 : $0.prepared } ?? total
        let sentLocal = job != nil ? max(0, prepared - (upload?.piecesLeft ?? 0)) : total
        var p = FilmPipeline(total: total, prepared: prepared, sent: max(min(sentLocal, total), received),
                             tracked: min(processed, total))
        p.hasStats = summary?.has_report == true
        p.needsCourt = summary?.needsCourtSetup == true
        if summary?.state == "downloading" { p.downloading = summary?.progress ?? 0; p.prepared = 0; p.sent = 0 }
        if total == 1, processed == 0, ["processing", "waiting_for_segment"].contains(summary?.state ?? "") {
            p.trackFraction = summary?.progress
        }
        if summary?.state == "error", let e = summary?.error, !e.isEmpty { p.failed = e }
        if let job, case .failed(let m) = job.phase { p.failed = m }
        if let len = job?.pieceLength { p.unit = abs(len - 60) < 1 ? "minute" : "part" }
        else if let segs = summary?.segments, !segs.isEmpty {
            p.unit = segs.dropLast().allSatisfy { abs($0.duration - 60) < 3 } ? "minute" : "part"
        }
        return p
    }
}

/// The film strip plus the four steps, drawn for the Games list.
struct FilmPipelineView: View {
    let pipeline: FilmPipeline

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            steps
            strip
            Text(pipeline.headline)
                .font(SD.body(13).weight(.semibold))
                .foregroundStyle(headlineColor)
                .contentTransition(.numericText())
                .animation(.snappy, value: pipeline.headline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pipeline.headline)
    }

    private var headlineColor: Color {
        if pipeline.failed != nil { return Theme.stop }
        if pipeline.needsCourt && pipeline.tracked == 0 && pipeline.sent > 0 { return Theme.amber }
        return pipeline.current == .stats && pipeline.hasStats ? Theme.go : .secondary
    }

    private var steps: some View {
        HStack(spacing: 4) {
            ForEach(FilmPipeline.Step.allCases, id: \.self) { step in
                let done = pipeline.isDone(step)
                let now = !done && step == pipeline.current && pipeline.failed == nil
                HStack(spacing: 3) {
                    Image(systemName: done ? "checkmark.circle.fill" : (now ? "circle.dotted" : "circle"))
                        .symbolEffect(.rotate, isActive: now)
                    Text(step.title.uppercased()).tracking(0.8)
                }
                .font(SD.mono(11, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(done ? Theme.go : (now ? Theme.clock : Color.secondary.opacity(0.6)))
                if step != .stats {
                    Rectangle().fill(done ? Theme.go.opacity(0.6) : Theme.line2).frame(minWidth: 6, maxHeight: 1)
                }
            }
        }
    }

    /// One cell per piece, wrapping into rows; the piece being worked on pulses.
    private var strip: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { tl in
            Canvas { ctx, size in
                let n = pipeline.total
                if n <= 1 {
                    // one long piece (a link): a bar instead of cells
                    let f = pipeline.isDone(.track) ? 1 : (pipeline.trackFraction ?? pipeline.downloading ?? (pipeline.sent > 0 ? 0.04 : 0))
                    ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3), with: .color(Theme.line2))
                    let color = pipeline.downloading != nil ? Theme.away : Theme.go
                    ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width * f, height: size.height), cornerRadius: 3),
                             with: .color(color))
                    return
                }
                let perRow = min(n, 45)
                let rows = Int((Double(n) / Double(perRow)).rounded(.up))
                let gap: CGFloat = 2
                let w = (size.width - gap * CGFloat(perRow - 1)) / CGFloat(perRow)
                let h = (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
                let pulse = 0.55 + 0.45 * (0.5 + 0.5 * sin(tl.date.timeIntervalSinceReferenceDate * 5))
                let active = activeIndex
                for i in 0..<n {
                    let r = CGRect(x: CGFloat(i % perRow) * (w + gap), y: CGFloat(i / perRow) * (h + gap), width: w, height: h)
                    var color: Color = switch pipeline.cell(i) {
                    case .waiting: Theme.line2
                    case .ready: Theme.amber.opacity(0.75)
                    case .sent: Theme.away
                    case .tracked: Theme.go
                    }
                    if i == active { color = Theme.clock.opacity(pulse) }
                    ctx.fill(Path(roundedRect: r, cornerRadius: min(2, w / 3)), with: .color(color))
                }
            }
        }
        .frame(height: pipeline.total > 45 ? 22 : 10)
        .animation(.snappy, value: pipeline)
    }

    /// The piece being worked on right now (pulses), if any.
    private var activeIndex: Int? {
        guard pipeline.failed == nil else { return nil }
        switch pipeline.current {
        case .ready: return pipeline.prepared
        case .send: return pipeline.downloading == nil ? pipeline.sent : nil
        case .track: return pipeline.needsCourt && pipeline.tracked == 0 ? nil : pipeline.tracked
        case .stats: return nil
        }
    }
}

#Preview {
    List {
        FilmPipelineView(pipeline: FilmPipeline(total: 92, prepared: 40, sent: 31, tracked: 18, hasStats: true))
        FilmPipelineView(pipeline: FilmPipeline(total: 92, prepared: 92, sent: 92, tracked: 0, needsCourt: true))
        FilmPipelineView(pipeline: FilmPipeline(total: 1, prepared: 1, sent: 1, tracked: 0, trackFraction: 0.35))
        FilmPipelineView(pipeline: FilmPipeline(total: 34, prepared: 34, sent: 34, tracked: 34, hasStats: true))
    }
    .preferredColorScheme(.dark)
}
