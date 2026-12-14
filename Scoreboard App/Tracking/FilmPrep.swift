import AVFoundation
import CoreMedia

/// Gets imported film ready to send to SCOPED Cloud: 720p, 30 frames a second, no sound,
/// in 1-minute pieces.
///
/// Why: the tracker looks at frames 1280 pixels across and 30 times a second, so a 4K/60
/// phone video is 6–15× more data than it can use. Pieces let SCOPED Cloud start tracking the
/// first minute while the rest is still being shrunk and uploaded (one GPU job keeps running
/// between pieces, so small pieces cost nothing extra).
nonisolated enum FilmPrep {
    static let pieceSeconds: Double = 60
    /// Pieces from before the change to 1 minute (film still being prepared from an older version).
    static let oldPieceSeconds: Double = 300
    static let maxLongSide: CGFloat = 1280
    static let fps: Double = 30
    /// H.264 at 4 Mbps: about 30 MB a minute, the same codec live games use.
    static let bitrate = 4_000_000

    enum PrepError: LocalizedError {
        case noVideo, unreadable, writeFailed(String)
        var errorDescription: String? {
            switch self {
            case .noVideo: "That file has no video in it."
            case .unreadable: "That video couldn't be read. Try exporting it again from Photos."
            case .writeFailed(let why): "Couldn't get the video ready: \(why)"
            }
        }
    }

    /// Length of the video in seconds.
    @concurrent static func duration(of url: URL) async throws -> Double {
        let d = try await AVURLAsset(url: url).load(.duration).seconds
        guard d.isFinite, d > 0 else { throw PrepError.unreadable }
        return d
    }

    static func pieceCount(duration: Double) -> Int {
        max(1, Int((duration / pieceSeconds - 0.01).rounded(.up)))
    }

    /// Writes piece `index` (starting at `index × pieceLength`) to `out`, shrunk to 720p at 30 fps.
    /// Returns the piece's length in seconds. Runs off the main thread.
    @concurrent static func writePiece(from url: URL, index: Int, to out: URL,
                                       pieceLength: Double = pieceSeconds) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw PrepError.noVideo }
        let (natural, transform, sourceRate) = try await track.load(.naturalSize, .preferredTransform, .estimatedDataRate)
        let total = try await asset.load(.duration).seconds
        let start = Double(index) * pieceLength
        let length = min(pieceLength, total - start)
        guard length > 0.05, natural.width > 0, natural.height > 0 else { throw PrepError.unreadable }

        // Short film that's already small (≤ 1280 px, ≤ 30 fps, low bitrate): send it as it is.
        let sourceFPS = try await track.load(.nominalFrameRate)
        if index == 0, total <= pieceLength, max(natural.width, natural.height) <= maxLongSide,
           sourceFPS <= Float(fps) + 1, sourceRate > 0, Int(sourceRate) <= bitrate {
            try? FileManager.default.removeItem(at: out)
            try FileManager.default.copyItem(at: url, to: out)
            return total
        }

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: length, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        guard reader.canAdd(output) else { throw PrepError.unreadable }
        let frames = reader.outputProvider(for: output)

        // Shrink so the long side is at most 1280 (never enlarge); sizes must be even.
        let scale = min(1, maxLongSide / max(natural.width, natural.height))
        let w = Int((natural.width * scale / 2).rounded()) * 2
        let h = Int((natural.height * scale / 2).rounded()) * 2
        // Never bigger than the original: small, already-compressed film keeps its own rate.
        let rate = sourceRate > 0 ? min(bitrate, max(250_000, Int(Double(sourceRate) * 1.1))) : bitrate

        try? FileManager.default.removeItem(at: out)
        let writer = try AVAssetWriter(url: out, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: rate,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
                AVVideoMaxKeyFrameIntervalKey: Int(fps * 2),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        input.transform = transform        // keep portrait film upright
        guard writer.canAdd(input) else { throw PrepError.writeFailed("unsupported size \(w)×\(h)") }
        let receiver = writer.inputReceiver(for: input)

        try reader.start()
        try writer.start()
        writer.startSession(atSourceTime: reader.timeRange.start)

        // Keep a frame only if it's at least ~1/30 s after the last one kept
        // (60 fps keeps every other frame; 30 or 29.97 fps keeps them all).
        let gap = 1.0 / fps - 0.003
        var next = -Double.infinity
        while let sample = try await frames.next() {
            try Task.checkCancellation()
            let t = sample.presentationTimeStamp.seconds
            if t < next { continue }
            next = t + gap
            try await receiver.append(sample)
        }
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? PrepError.writeFailed("couldn't finish") }
        return length
    }
}
