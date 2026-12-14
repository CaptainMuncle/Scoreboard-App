import AVFoundation
import CoreMedia

/// Writes camera frames into back-to-back MP4 files of `segmentSeconds` each.
/// Every finished file is handed to `onSegment`, so the server can start processing while
/// the game is still going. Quality can change from one segment to the next (auto quality):
/// call `setNext(_:)` and the next segment uses the new bitrate; if the camera's picture size
/// changes, the current segment ends at once and a new one starts at the new size.
nonisolated final class SegmentWriter {
    struct Options {
        var width: Int
        var height: Int
        var fps: Int
        var bitrate: Int          // bits per second
        var segmentSeconds: Double
        var tier: String = ""
        var probe: Bool = false
    }

    struct Finished {
        let index: Int
        let t0: Double
        let url: URL
        let tier: String
        let probe: Bool
    }

    var onSegment: ((Finished) -> Void)?

    private var options: Options
    private var pending: Options?
    private let folder: URL
    private let prefix: String
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var segmentStart: CMTime = .invalid
    private var recordingStart: CMTime = .invalid
    private var index = 0
    private var currentURL: URL?
    private var currentT0: Double = 0
    private var currentSize = (0, 0)
    private var currentTier = ""
    private var currentProbe = false
    private var stopped = false

    init(options: Options, folder: URL, prefix: String) {
        self.options = options
        self.folder = folder
        self.prefix = prefix
    }

    /// Use these settings from the next segment on. Call on the capture queue.
    func setNext(_ o: Options) { pending = o }

    /// Call on the capture output queue for every video sample buffer.
    func append(_ sample: CMSampleBuffer) {
        guard !stopped, CMSampleBufferDataIsReady(sample) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        if !recordingStart.isValid { recordingStart = pts }
        var size = currentSize
        if let pb = CMSampleBufferGetImageBuffer(sample) {
            size = (CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb))
        }
        if writer == nil {
            startSegment(at: pts, size: size)
        } else if size != currentSize
                    || CMTimeGetSeconds(CMTimeSubtract(pts, segmentStart)) >= options.segmentSeconds {
            finishSegment()
            startSegment(at: pts, size: size)
        }
        guard let input = input, input.isReadyForMoreMediaData else { return }   // drop frame if encoder is busy
        input.append(sample)
    }

    /// Finish the last segment. Calls `completion` when the file is closed.
    func stop(completion: @escaping () -> Void) {
        stopped = true
        finishSegment(completion: completion)
    }

    private func startSegment(at pts: CMTime, size: (Int, Int)) {
        if let p = pending {
            options = p
            pending = nil
        }
        let (width, height) = size.0 > 0 ? size : (options.width, options.height)
        let url = folder.appendingPathComponent(String(format: "%@_%06d.mp4", prefix, index))
        try? FileManager.default.removeItem(at: url)
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: options.bitrate,
                AVVideoExpectedSourceFrameRateKey: options.fps,
                AVVideoMaxKeyFrameIntervalKey: options.fps,             // keyframe every second
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let inp = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        inp.expectsMediaDataInRealTime = true
        guard w.canAdd(inp) else { return }
        w.add(inp)
        w.shouldOptimizeForNetworkUse = true
        guard w.startWriting() else { return }
        w.startSession(atSourceTime: pts)
        writer = w
        input = inp
        segmentStart = pts
        currentURL = url
        currentSize = (width, height)
        currentTier = options.tier
        currentProbe = options.probe
        currentT0 = CMTimeGetSeconds(CMTimeSubtract(pts, recordingStart))
    }

    private func finishSegment(completion: (() -> Void)? = nil) {
        guard let w = writer, let inp = input, let url = currentURL else { completion?(); return }
        let done = Finished(index: index, t0: currentT0, url: url, tier: currentTier, probe: currentProbe)
        writer = nil
        input = nil
        index += 1
        inp.markAsFinished()
        w.finishWriting { [weak self] in
            if w.status == .completed {
                self?.onSegment?(done)
            }
            completion?()
        }
    }
}
