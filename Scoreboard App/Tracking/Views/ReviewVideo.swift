import AVFoundation
import SwiftUI

/// Makes the coach review into one MP4 you can send to the team, post, or AirDrop:
/// a title card, then for each strength and fix a card (what, the number, what to do)
/// and its clips with the rings, paths and coaching arrows burned into the film. The film
/// freezes at the key moment while the better play draws in, like a TV breakdown.
@MainActor
enum ReviewVideo {
    static let fps: Int32 = 30
    /// Clips per item in the video (the app shows them all).
    static let clipsPerItem = 2

    enum MakeError: LocalizedError {
        case noCourt, noFilm, writer(String)
        var errorDescription: String? {
            switch self {
            case .noCourt: "Set up the court for this game first, so the drawings land on the floor."
            case .noFilm: "The video for this game isn't available yet. Try again once it has uploaded."
            case .writer(let why): "Couldn't write the video: \(why)"
            }
        }
    }

    static func make(review: CoachReview, report: GameReport, source: GameSource, locator: VideoLocator,
                     progress: @escaping (Double) -> Void) async throws -> URL {
        guard let proj = await FilmOverlayData.projection(for: source) else { throw MakeError.noCourt }
        guard let motion = ReplayMotion(report: report) else { throw MakeError.noFilm }
        let teams = Dictionary(report.players.map { ($0.key, $0.team) }, uniquingKeysWith: { a, _ in a })

        // 1280 wide (or the film's own size if smaller), drawn at half size × 2 so text is big enough.
        let scale = min(1, 1280 / max(proj.size.width, 1))
        let outW = Int((proj.size.width * scale / 2).rounded()) * 2
        let outH = Int((proj.size.height * scale / 2).rounded()) * 2
        let logical = CGSize(width: CGFloat(outW) / 2, height: CGFloat(outH) / 2)

        let name = "SCOPED review \(Int(Date().timeIntervalSince1970)).mp4"
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let writer = try AVAssetWriter(url: out, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 5_000_000,
                AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2,
            ],
        ])
        guard writer.canAdd(input) else { throw MakeError.writer("unsupported size") }
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)

        var frame: Int64 = 0
        func emit(_ image: CGImage, times: Int = 1) async throws {
            for _ in 0..<times {
                try Task.checkCancellation()
                let pb = try pixelBuffer(image, width: outW, height: outH)
                try await receiver.append(CVReadOnlyPixelBuffer(unsafeBuffer: pb), with: CMTime(value: frame, timescale: fps))
                frame += 1
            }
        }
        func render<V: View>(_ view: V) -> CGImage? {
            let r = ImageRenderer(content: view.frame(width: logical.width, height: logical.height))
            r.scale = 2
            r.isOpaque = true
            return r.cgImage
        }

        let items = review.items
        let totalClips = max(1, items.reduce(0) { $0 + min(clipsPerItem, $1.clips.count) })
        var clipsDone = 0
        var tempFiles: [URL] = []
        defer { tempFiles.forEach { try? FileManager.default.removeItem(at: $0) } }

        if let card = render(TitleCard(review: review, report: report)) { try await emit(card, times: Int(fps) * 3) }

        for (i, item) in items.enumerated() {
            let number = i < review.strengths.count ? i + 1 : i - review.strengths.count + 1
            let count = item.isStrength ? review.strengths.count : review.fixes.count
            if let card = render(ItemCard(item: item, number: number, count: count)) {
                try await emit(card, times: Int(fps) * 4)
            }
            for clip in item.clips.prefix(clipsPerItem) {
                let (url, offset, temp) = try await filmFile(for: clip, source: source, locator: locator)
                if temp { tempFiles.append(url) }
                let drawings = item.draw.filter { $0.t >= clip.t0 - 0.5 && $0.t <= clip.t1 + 0.5 }
                let length = clip.t1 - clip.t0
                let n = max(1, Int(length * Double(fps)))
                let times = (0..<n).map { CMTime(seconds: offset + Double($0) / Double(fps), preferredTimescale: 600) }
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
                gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
                gen.maximumSize = CGSize(width: outW, height: outH)
                var k = 0
                var froze = drawings.isEmpty
                for await result in gen.images(for: times) {
                    guard let still = try? result.image else { k += 1; continue }
                    let t = clip.t0 + Double(k) / Double(fps)
                    k += 1
                    if !froze, t >= clip.t {
                        // freeze: the arrow grows in over the still frame
                        froze = true
                        let hold = Int(Double(fps) * 2.2)
                        for h in 0..<hold {
                            let f = FilmFrame(still: still, proj: proj, motion: motion, teams: teams, t: clip.t,
                                              selected: clip.playerKey, drawings: drawings,
                                              drawFrom: clip.t - Double(h) / Double(fps), item: item,
                                              number: number, count: count, note: clip.note, frozen: true)
                            if let img = render(f) { try await emit(img) }
                        }
                    }
                    let f = FilmFrame(still: still, proj: proj, motion: motion, teams: teams, t: t,
                                      selected: clip.playerKey, drawings: drawings,
                                      drawFrom: froze && !drawings.isEmpty ? clip.t - 1 : nil, item: item,
                                      number: number, count: count, note: clip.note, frozen: false)
                    if let img = render(f) { try await emit(img) }
                    progress((Double(clipsDone) + Double(k) / Double(n)) / Double(totalClips))
                }
                clipsDone += 1
            }
        }

        if let card = render(EndCard()) { try await emit(card, times: Int(fps) * 2) }

        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw MakeError.writer(writer.error?.localizedDescription ?? "unknown") }
        progress(1)
        return out
    }

    /// The film that holds a clip, and where the clip starts in it.
    private static func filmFile(for clip: ReviewClip, source: GameSource,
                                 locator: VideoLocator) async throws -> (URL, Double, Bool) {
        if case .server(let id, _) = source {
            // SCOPED Cloud cuts exactly this moment into one small file (time 0 = clip start).
            guard let url = TrackingHub.shared.game.client.clipURL(sessionID: id, t0: clip.t0, t1: clip.t1) else {
                throw MakeError.noFilm
            }
            let (tmp, resp) = try await URLSession.shared.download(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MakeError.noFilm }
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
            try FileManager.default.moveItem(at: tmp, to: dest)
            return (dest, 0, true)
        }
        guard let spot = locator.locate(clip.t0) else { throw MakeError.noFilm }
        return (spot.url, spot.offset, false)
    }

    private static func pixelBuffer(_ image: CGImage, width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                                    kCVPixelBufferCGImageCompatibilityKey as String: true,
                                    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let pb else { throw MakeError.writer("out of memory") }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw MakeError.writer("couldn't draw") }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pb
    }
}

// MARK: - What each frame of the video looks like

private struct FilmFrame: View {
    let still: CGImage
    let proj: FilmProjection
    let motion: ReplayMotion
    let teams: [Int: Int]
    let t: Double
    let selected: Int?
    let drawings: [ReviewDraw]
    let drawFrom: Double?
    let item: ReviewItem
    let number: Int
    let count: Int
    let note: String?
    let frozen: Bool

    var body: some View {
        ZStack {
            Color.black
            Image(decorative: still, scale: 1).resizable().scaledToFit()
            Canvas { ctx, size in
                FilmOverlay.draw(ctx, size: size, t: t, motion: motion, teams: teams, proj: proj, selected: selected,
                                 options: .init(), drawings: drawings, drawFrom: drawFrom)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    ReviewBadge(item: item, number: number, count: count)
                    Text(item.title.uppercased()).font(SD.mono(12, weight: .semibold)).tracking(1)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                    Spacer()
                    if frozen {
                        Image(systemName: "pause.fill").font(.system(size: 11, weight: .heavy))
                            .padding(6).background(Theme.clock, in: Circle()).foregroundStyle(SD.ink)
                    }
                }
                Spacer()
                HStack(alignment: .bottom) {
                    Text(frozen ? item.teach : (note ?? item.why))
                        .font(SD.body(13, weight: .semibold))
                        .lineLimit(2)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    Spacer()
                    Watermark()
                }
            }
            .foregroundStyle(SD.paper)
            .padding(10)
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct Watermark: View {
    var body: some View {
        Text("SCOPED").font(SD.mono(11, weight: .semibold)).tracking(2).foregroundStyle(Theme.clock)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
    }
}

private struct TitleCard: View {
    let review: CoachReview
    let report: GameReport

    var body: some View {
        ZStack {
            Theme.background
            VStack(spacing: 12) {
                Text("COACH REVIEW").font(SD.stat(14)).tracking(3).foregroundStyle(Theme.clock)
                Text(review.headline).font(SD.title(26)).multilineTextAlignment(.center)
                HStack(spacing: 18) {
                    Label("\(review.strengths.count) to keep doing", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.go)
                    Label("\(review.fixes.count) to fix", systemImage: "arrow.turn.up.right").foregroundStyle(Theme.stop)
                }
                .font(SD.stat(14))
            }
            .padding(30)
            VStack { Spacer(); HStack { Spacer(); Watermark() } }.padding(10)
        }
        .foregroundStyle(SD.paper)
        .environment(\.colorScheme, .dark)
    }
}

private struct ItemCard: View {
    let item: ReviewItem
    let number: Int
    let count: Int

    var body: some View {
        let color = item.isStrength ? Theme.go : Theme.stop
        ZStack {
            Theme.background
            HStack(alignment: .center, spacing: 22) {
                VStack(spacing: 2) {
                    Text(item.stat.value).font(SD.title(44)).foregroundStyle(color)
                    Text(item.stat.label.uppercased()).font(SD.mono(11, weight: .semibold)).tracking(1.4).foregroundStyle(.secondary)
                }
                .frame(width: 120)
                VStack(alignment: .leading, spacing: 8) {
                    ReviewBadge(item: item, number: number, count: count)
                    Text(item.title).font(SD.title(24)).fixedSize(horizontal: false, vertical: true)
                    Text(item.why).font(SD.body(13)).foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: item.isStrength ? "checkmark.circle.fill" : "arrow.turn.up.right")
                            .foregroundStyle(item.isStrength ? Theme.go : Theme.clock)
                        Text(item.teach).font(SD.body(13, weight: .semibold))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 30)
            Rectangle().fill(color).frame(width: 5).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(SD.paper)
        .environment(\.colorScheme, .dark)
    }
}

private struct EndCard: View {
    var body: some View {
        ZStack {
            Theme.background
            VStack(spacing: 8) {
                Text("SCOPED").font(SD.title(34)).tracking(6).foregroundStyle(Theme.clock)
                Text("Film breakdown made automatically from game video").font(SD.body(13)).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(SD.paper)
        .environment(\.colorScheme, .dark)
    }
}
