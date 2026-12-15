import AVFoundation
import SwiftUI

// The automatic coach review: 3 things to keep doing and up to 5 to fix, each proved with
// clips from the film. In the clips the player is ringed, the film freezes at the moment
// that matters, and the better play is drawn on the floor. Share makes one video of it all.

/// The Review page of a game.
struct ReviewPage: View {
    let report: GameReport
    let source: GameSource
    let locator: VideoLocator

    @State private var team = 0
    @State private var playerKey: Int?
    @State private var loaded: CoachReview?
    @State private var loading = false
    @State private var problem: String?
    @State private var watching: Int?
    @State private var export = ReviewExport()

    private var review: CoachReview? {
        if team == 0, playerKey == nil, loaded == nil { return report.review }
        return loaded
    }

    private var canPick: Bool { if case .server = source { true } else { false } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if canPick { picker }
                if let review, !review.isEmpty {
                    header(review)
                    section("Keep doing", review.strengths, offset: 0, color: Theme.go)
                    section("Fix next", review.fixes, offset: review.strengths.count, color: Theme.stop)
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    ContentUnavailableView(problem ?? "No review yet",
                                           systemImage: "film.stack",
                                           description: Text(problem == nil ? "The review is made once the game is analyzed." : ""))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .task(id: "\(team)-\(playerKey ?? -1)") { await load() }
        .fullScreenCover(item: Binding(get: { watching.map(StartAt.init) }, set: { watching = $0?.index })) { start in
            if let review {
                ReviewPlayerView(review: review, start: start.index, report: report, source: source,
                                 locator: locator, export: export)
            }
        }
    }

    private struct StartAt: Identifiable { let index: Int; var id: Int { index } }

    private var picker: some View {
        HStack(spacing: 8) {
            Menu {
                Button(report.teamName(0)) { team = 0; playerKey = nil }
                Button(report.teamName(1)) { team = 1; playerKey = nil }
                Divider()
                ForEach(report.players.filter { $0.team == 0 || $0.team == 1 }) { p in
                    Button("\(p.displayName) · \(report.teamName(p.team))") { team = p.team; playerKey = p.key }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(playerKey.flatMap { report.player($0)?.displayName } ?? report.teamName(team))
                        .font(SD.stat(14)).tracking(0.8)
                    Image(systemName: "chevron.down").font(SD.body(13).bold())
                }
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(Theme.surface, in: Capsule())
            }
            Spacer()
        }
    }

    private func header(_ review: CoachReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("COACH REVIEW").font(SD.mono(12, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.clock)
            Text(review.headline).font(SD.title(20)).fixedSize(horizontal: false, vertical: true)
            Text("\(review.strengths.count) to keep doing, \(review.fixes.count) to fix, each with the clips that show it.")
                .font(SD.body(15)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                shareButton(review)
                Spacer()
                Button { watching = 0 } label: {
                    Label("Watch", systemImage: "play.fill").font(SD.stat(15)).tracking(0.8)
                        .padding(.horizontal, 20).frame(minHeight: 44)
                        .background(Theme.clock, in: Capsule()).foregroundStyle(SD.ink)
                }
            }
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private func shareButton(_ review: CoachReview) -> some View {
        ReviewShareButton(export: export, review: review, report: report, source: source, locator: locator)
    }

    private func section(_ title: String, _ items: [ReviewItem], offset: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(SD.mono(13, weight: .semibold)).tracking(1.4).foregroundStyle(color)
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                Button { watching = offset + i } label: { row(item, number: i + 1, color: color) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func row(_ item: ReviewItem, number: Int, color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(SD.stat(18)).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(SD.body(17, weight: .semibold))
                Text(item.why).font(SD.body(15)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.stat.value).font(SD.stat(18))
                Text(item.stat.label.uppercased()).font(SD.mono(11, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
            }
            Image(systemName: "play.circle.fill").font(SD.title(24)).foregroundStyle(color)
        }
        .padding(12)
        .frame(minHeight: 44)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3).padding(.vertical, 8) }
    }

    private func load() async {
        export = ReviewExport()
        guard team != 0 || playerKey != nil else { loaded = nil; problem = nil; return }
        guard case .server(let id, _) = source else { return }
        loading = true
        defer { loading = false }
        do {
            loaded = try await TrackingHub.shared.game.client.review(sessionID: id, team: team, player: playerKey)
            problem = nil
        } catch {
            loaded = nil
            problem = "Couldn't load this review. Check your connection and try again."
        }
    }
}

/// Plays the review: sideways through the items, each item's clips in a loop with the overlay.
struct ReviewPlayerView: View {
    let review: CoachReview
    let start: Int
    let report: GameReport
    let source: GameSource
    let locator: VideoLocator
    let export: ReviewExport

    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var clipIndex = 0
    @State private var player = AVPlayer()
    @State private var currentURL: URL?
    @State private var zeroTime = 0.0
    @State private var freezeStart: Date?
    @State private var frozenDone = false
    @State private var projection: FilmProjection?
    @State private var motion: ReplayMotion?
    @State private var problem: String?

    private var items: [ReviewItem] { review.items }
    private var item: ReviewItem? { items.indices.contains(index) ? items[index] : nil }
    private var clip: ReviewClip? {
        guard let item, item.clips.indices.contains(clipIndex) else { return nil }
        return item.clips[clipIndex]
    }
    private var teams: [Int: Int] { Dictionary(report.players.map { ($0.key, $0.team) }, uniquingKeysWith: { a, _ in a }) }

    var body: some View {
        VStack(spacing: 0) {
            film
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    ReviewCard(item: item, number: number(i), count: count(i), clip: i == index ? clip : nil,
                               clipIndex: clipIndex)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            bottomBar
        }
        .background(Theme.background)
        .task {
            index = start
            motion = ReplayMotion(report: report)
            projection = await FilmOverlayData.projection(for: source)
        }
        .task(id: index) { await playItem() }
        .onDisappear { player.pause() }
    }

    private func number(_ i: Int) -> Int { i < review.strengths.count ? i + 1 : i - review.strengths.count + 1 }
    private func count(_ i: Int) -> Int { i < review.strengths.count ? review.strengths.count : review.fixes.count }

    private var film: some View {
        ZStack(alignment: .topLeading) {
            PlayerLayerView(player: player)
            if let motion, let projection, let clip, let item {
                let drawings = item.draw.filter { $0.t >= clip.t0 - 0.5 && $0.t <= clip.t1 + 0.5 }
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in
                        let t = zeroTime + player.currentTime().seconds
                        FilmOverlay.draw(ctx, size: size, t: t, motion: motion, teams: teams, proj: projection,
                                         selected: clip.playerKey, options: .init(), drawings: drawings,
                                         drawFrom: drawFrom(clip, now: tl.date))
                    }
                }
                .allowsHitTesting(false)
            }
            if let item {
                ReviewBadge(item: item, number: number(index), count: count(index)).padding(10)
            }
            if let problem {
                Text(problem).font(SD.body(15)).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
    }

    /// While frozen the arrow grows; after, it stays drawn.
    private func drawFrom(_ clip: ReviewClip, now: Date) -> Double? {
        if frozenDone { return clip.t - 1 }
        if let freezeStart { return clip.t - now.timeIntervalSince(freezeStart) }
        return nil
    }

    private var bottomBar: some View {
        HStack {
            Button("Close") { dismiss() }.frame(minWidth: 64, minHeight: 44)
            Spacer()
            HStack(spacing: 5) {
                ForEach(items.indices, id: \.self) { i in
                    Capsule().fill(i == index ? (items[i].isStrength ? Theme.go : Theme.stop) : Theme.line2)
                        .frame(width: i == index ? 16 : 6, height: 6)
                }
            }
            Spacer()
            ReviewShareButton(export: export, review: review, report: report, source: source, locator: locator)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }

    /// Loops the item's clips: plays each, freezes at the key moment if there's a drawing, moves on.
    private func playItem() async {
        guard let item, !item.clips.isEmpty else { return }
        var i = 0
        while !Task.isCancelled {
            let c = item.clips[i % item.clips.count]
            clipIndex = i % item.clips.count
            freezeStart = nil
            frozenDone = false
            guard let spot = locator.locate(c.t0) else {
                problem = "The video for this game isn't available. It may still be uploading."
                return
            }
            problem = nil
            if currentURL != spot.url {
                player.replaceCurrentItem(with: AVPlayerItem(url: spot.url))
                currentURL = spot.url
            }
            zeroTime = c.t0 - spot.offset
            await player.seek(to: CMTime(seconds: spot.offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            let freezes = item.draw.contains { $0.t >= c.t0 && $0.t <= c.t1 }
            var stalled = 0.0
            var last = -1.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                let t = zeroTime + player.currentTime().seconds
                if freezes, freezeStart == nil, t >= c.t {
                    player.pause()
                    freezeStart = .now
                    try? await Task.sleep(for: .seconds(2.2))
                    frozenDone = true
                    player.play()
                }
                if t >= c.t1 { break }
                // the piece of video ended (or never started): go on
                stalled = abs(t - last) < 0.001 ? stalled + 0.05 : 0
                last = t
                if stalled > 2 { break }
            }
            i += 1
        }
    }
}

/// "FIX 2/5" in the corner of the film.
struct ReviewBadge: View {
    let item: ReviewItem
    let number: Int
    let count: Int

    var body: some View {
        Text("\(item.isStrength ? "KEEP DOING" : "FIX") \(number)/\(count)")
            .font(SD.mono(12, weight: .semibold)).tracking(1.2)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(item.isStrength ? Theme.go : Theme.stop, in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(SD.ink)
    }
}

/// The words under the film: what happened, the number, and what to do.
struct ReviewCard: View {
    let item: ReviewItem
    let number: Int
    let count: Int
    let clip: ReviewClip?
    let clipIndex: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).font(SD.title(22)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(item.stat.value).font(SD.title(26)).foregroundStyle(item.isStrength ? Theme.go : Theme.stop)
                    Text(item.stat.label.uppercased()).font(SD.mono(11, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
                }
            }
            Text(item.why).font(SD.body(15)).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: item.isStrength ? "checkmark.circle.fill" : "arrow.turn.up.right")
                    .foregroundStyle(item.isStrength ? Theme.go : Theme.clock)
                Text(item.teach).font(SD.body(15).weight(.semibold))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
            if let clip {
                HStack(spacing: 6) {
                    Text("CLIP \(clipIndex + 1)/\(item.clips.count)").font(SD.mono(11, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.clock)
                    if let note = clip.note { Text(note).font(SD.body(13)).foregroundStyle(.secondary).lineLimit(2) }
                }
            }
            Spacer(minLength: 0)
            Text("Swipe for the next one").font(SD.body(11)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
        }
        .padding(16)
    }
}

// MARK: - Share

/// Makes the review video once and keeps it for sharing.
@MainActor @Observable
final class ReviewExport {
    var progress: Double?
    var file: URL?
    var problem: String?
    private var task: Task<Void, Never>?

    func start(review: CoachReview, report: GameReport, source: GameSource, locator: VideoLocator) {
        guard task == nil else { return }
        problem = nil
        progress = 0
        task = Task {
            do {
                file = try await ReviewVideo.make(review: review, report: report, source: source, locator: locator) { p in
                    self.progress = p
                }
            } catch is CancellationError {
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't make the video. Try again."
            }
            progress = nil
            task = nil
        }
    }
}

struct ReviewShareButton: View {
    let export: ReviewExport
    let review: CoachReview
    let report: GameReport
    let source: GameSource
    let locator: VideoLocator

    var body: some View {
        Group {
            if let file = export.file {
                ShareLink(item: file, preview: SharePreview(review.headline, image: Image(systemName: "film"))) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else if let p = export.progress {
                HStack(spacing: 8) {
                    ProgressView(value: p).frame(width: 60).tint(Theme.clock)
                    Text("Making video").font(SD.body(13))
                }
            } else {
                Button {
                    export.start(review: review, report: report, source: source, locator: locator)
                } label: {
                    Label("Make video", systemImage: "film")
                }
            }
        }
        .font(SD.stat(14)).tracking(0.6)
        .frame(minHeight: 44)
        .alert("Couldn't make the video", isPresented: Binding(get: { export.problem != nil }, set: { if !$0 { export.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(export.problem ?? "")
        }
    }
}

#Preview("Review page") {
    if let report = try? VideoLocator.demoReport() {
        ReviewPage(report: report, source: .demo, locator: .demo)
            .background(Theme.background)
            .preferredColorScheme(.dark)
    }
}

#Preview("Review player") {
    if let report = try? VideoLocator.demoReport(), let review = report.review {
        ReviewPlayerView(review: review, start: 4, report: report, source: .demo, locator: .demo, export: ReviewExport())
            .preferredColorScheme(.dark)
    }
}
