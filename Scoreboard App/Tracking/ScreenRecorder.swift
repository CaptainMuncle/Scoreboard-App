import ActivityKit
import AVFoundation
import CoreImage
import SwiftUI
#if canImport(ScreenCaptureKit)
import ScreenCaptureKit

/// Screen recording → SCOPED Cloud (iOS 27 ScreenCaptureKit).
/// The coach taps "Record screen", picks the full screen in Apple's sheet, then plays a game in Hudl, YouTube,
/// Instagram or any app. SCOPED keeps recording in the background, cuts the screen into upright 720p
/// 10-second clips and sends each one with the background uploader, like live camera pieces.
@MainActor @Observable
final class ScreenRecorder: NSObject {
    static let shared = ScreenRecorder()

    private(set) var isRecording = false
    private(set) var startedAt: Date?
    private(set) var clipsSent = 0
    private(set) var sessionName = ""
    var problem: String?

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var output: ScreenSegmenter?
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var waiting: [ScreenSegmenter.Clip] = []
    @ObservationIgnored private var activity: Activity<ScreenRecordAttributes>?
    @ObservationIgnored private var liveState = ScreenRecordAttributes.ContentState(clipsSent: 0)
    @ObservationIgnored private var poller: Task<Void, Never>?
    @ObservationIgnored private let samples = DispatchQueue(label: "scoped.screen.samples")

    /// Opens Apple's screen sharing sheet. Recording starts when the coach picks the screen.
    func start() {
        problem = nil
        let hub = TrackingHub.shared
        guard !hub.settings.cloudToken.isEmpty else {
            problem = "Sign in to SCOPED Cloud first, then tap Record screen again."
            return
        }
        let picker = SCContentSharingPicker.shared
        guard picker.isAvailable else {
            problem = "Screen recording isn't available right now. Check Screen Time limits, then try again."
            return
        }
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    /// The Control Center button leaves a note if it ran outside the app; start within a minute of it.
    static func startIfRequested() {
        let d = UserDefaults(suiteName: "group.com.scoped.myapp")
        guard let t = d?.object(forKey: "record.requested") as? Double else { return }
        d?.removeObject(forKey: "record.requested")
        if Date().timeIntervalSince1970 - t < 60, !shared.isRecording { shared.start() }
    }

    /// Stops recording; the last clip is marked so SCOPED Cloud finishes the stats.
    func stop() {
        guard isRecording else { return }
        isRecording = false
        let stream = self.stream, output = self.output
        self.stream = nil
        poller?.cancel()
        liveState.stopped = true
        let ending = activity
        activity = nil
        let final = liveState
        Task {
            await ending?.end(.init(state: final, staleDate: nil), dismissalPolicy: .after(.now + 15 * 60))
        }
        Task {
            try? await stream?.stopCapture()
            let sentLast = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                samples.async { done.resume(returning: output?.finish() ?? false) }
            }
            // no final clip to carry the "last" mark (the screen was still): tell SCOPED Cloud directly
            if !sentLast, let id = self.sessionID {
                try? await TrackingHub.shared.game.client.setRecording(sessionID: id, recording: false)
            }
            SCContentSharingPicker.shared.isActive = false
            SCContentSharingPicker.shared.remove(self)
        }
    }

    // MARK: Starting

    private func begin(_ filter: SCContentFilter) async {
        let config = SCStreamConfiguration()
        let px = CGFloat(filter.pointPixelScale)
        let rect = filter.contentRect.size
        let screen = rect.width > 0 ? ScreenSegmenter.fit(CGSize(width: rect.width * px, height: rect.height * px))
                                    : CGSize(width: 590, height: 1280)
        config.width = Int(screen.width)
        config.height = Int(screen.height)
        config.capturesAudio = false

        let segmenter = ScreenSegmenter { clip in
            Task { @MainActor in ScreenRecorder.shared.clipReady(clip) }
        }
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try s.addStreamOutput(segmenter, type: .screen, sampleHandlerQueue: samples)
            try await s.startCapture()
        } catch {
            problem = "Couldn't start the screen recording. Try again."
            return
        }
        stream = s
        output = segmenter
        isRecording = true
        startedAt = Date()
        clipsSent = 0
        sessionID = nil
        waiting = []
        startActivity()
        await makeGame()
    }

    private func makeGame() async {
        let hub = TrackingHub.shared
        let date = Date().formatted(.dateTime.month(.abbreviated).day().hour().minute())
        sessionName = "Screen recording \(date)"
        for attempt in 0..<5 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(Double(attempt) * 3)) }
            guard let s = try? await hub.game.client.createFilmSession(
                name: sessionName, homeName: hub.settings.homeName, awayName: hub.settings.awayName,
                copyCalibrationFrom: nil, movingCamera: true) else { continue }
            sessionID = s.id
            startPolling(s.id)
            let queued = waiting
            waiting = []
            queued.forEach(send)
            return
        }
        problem = "Couldn't reach SCOPED Cloud. The recording is kept and will send when you're back online."
    }

    private func clipReady(_ clip: ScreenSegmenter.Clip) {
        if sessionID == nil { waiting.append(clip) } else { send(clip) }
    }

    private func send(_ clip: ScreenSegmenter.Clip) {
        guard let id = sessionID else { return }
        do {
            try BackgroundUploads.shared.send(file: clip.file, sessionID: id, index: clip.index,
                                              startTime: clip.start, last: clip.last)
            clipsSent += 1
            liveState.clipsSent = clipsSent
            pushActivity()
        } catch {
            problem = "Couldn't save a clip to send. Free up some space on this iPhone."
        }
    }
}

// MARK: - Live Activity (Lock Screen and Dynamic Island)

extension ScreenRecorder {
    private func startActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let settings = TrackingHub.shared.settings
        liveState = .init(clipsSent: 0)
        let attrs = ScreenRecordAttributes(startedAt: startedAt ?? Date(),
                                           homeName: settings.homeName, awayName: settings.awayName)
        activity = try? Activity.request(attributes: attrs, content: .init(state: liveState, staleDate: nil))
    }

    private func pushActivity() {
        guard let activity else { return }
        let state = liveState
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    /// Score and last play from SCOPED Cloud while recording (stats run a little behind the screen).
    private func startPolling(_ id: String) {
        poller?.cancel()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, self.isRecording,
                      let live = try? await TrackingHub.shared.game.client.live(sessionID: id) else { continue }
                if live.score.contains(where: { $0 > 0 }) || !live.events.isEmpty {
                    self.liveState.score = live.score
                }
                if let e = live.events.last {
                    self.liveState.lastPlay = [e.shortName, e.shortText].filter { !$0.isEmpty }.joined(separator: " ")
                }
                self.pushActivity()
            }
        }
    }
}

extension ScreenRecorder: SCContentSharingPickerObserver, SCStreamDelegate {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard !self.isRecording else { return }
            await self.begin(filter)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            if !self.isRecording {
                picker.isActive = false
                picker.remove(self)
            }
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor in self.problem = "Couldn't start the screen recording. Try again." }
    }

    /// Stopped from the status bar or Control Center.
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.stop() }
    }
}

// MARK: - Clips

/// Turns screen frames into upright 720p, ~30 fps, 10-second MP4 clips.
/// Runs on one serial sample queue, so it needs no locking.
nonisolated final class ScreenSegmenter: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Clip: Sendable {
        let index: Int
        let start: Double
        let file: URL
        let last: Bool
    }

    static let segmentSeconds = 10.0
    static let longSide = 1280.0
    static let fps = 30.0

    private let onClip: @Sendable (Clip) -> Void
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var size = CGSize.zero
    private var firstPTS: CMTime?
    private var segmentStart = CMTime.invalid
    private var lastFrame = CMTime.invalid
    private var index = 0

    init(onClip: @escaping @Sendable (Clip) -> Void) {
        self.onClip = onClip
    }

    /// Long side 1280, even numbers (H.264 needs them).
    static func fit(_ s: CGSize) -> CGSize {
        let k = min(1, longSide / max(s.width, s.height, 1))
        func even(_ v: Double) -> Double { max(2, (v * k / 2).rounded() * 2) }
        return CGSize(width: even(s.width), height: even(s.height))
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        if let raw = info?[.status] as? Int, SCFrameStatus(rawValue: raw) != .complete { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        if firstPTS == nil { firstPTS = pts }
        // ~30 fps is plenty for tracking.
        if lastFrame.isValid, (pts - lastFrame).seconds < 1 / Self.fps - 0.004 { return }

        var image = CIImage(cvPixelBuffer: pixels)
        if let raw = info?[.videoOrientation] as? UInt32, let o = CGImagePropertyOrientation(rawValue: raw) {
            image = image.oriented(o)   // turn it the way the app on screen shows it
        }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let target = Self.fit(image.extent.size)

        if writer == nil || target != size || (pts - segmentStart).seconds >= Self.segmentSeconds {
            closeSegment(last: false)
            openSegment(size: target, at: pts)
        }
        guard let input, input.isReadyForMoreMediaData, let adaptor, let pool = adaptor.pixelBufferPool else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        let scale = target.width / image.extent.width
        ci.render(image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)), to: out)
        if adaptor.append(out, withPresentationTime: pts) { lastFrame = pts }
    }

    /// Writes the last clip and marks it as the end of the game. False when there was no clip open.
    @discardableResult
    func finish() -> Bool { closeSegment(last: true, wait: true) }

    private func openSegment(size: CGSize, at pts: CMTime) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("screen-\(UUID().uuidString).mp4")
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 2_500_000,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        i.expectsMediaDataInRealTime = true
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard w.canAdd(i) else { return }
        w.add(i)
        guard w.startWriting() else { return }
        w.startSession(atSourceTime: pts)
        writer = w; input = i; adaptor = a
        self.size = size
        segmentStart = pts
    }

    @discardableResult
    private func closeSegment(last: Bool, wait: Bool = false) -> Bool {
        guard let w = writer, let input else { return false }
        writer = nil; self.input = nil; adaptor = nil
        let clipIndex = index
        let start = (segmentStart - (firstPTS ?? segmentStart)).seconds
        index += 1
        guard w.status == .writing else { try? FileManager.default.removeItem(at: w.outputURL); return false }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        let onClip = self.onClip
        w.finishWriting {
            if w.status == .completed {
                onClip(Clip(index: clipIndex, start: start, file: w.outputURL, last: last))
            } else {
                try? FileManager.default.removeItem(at: w.outputURL)
            }
            done.signal()
        }
        if wait { _ = done.wait(timeout: .now() + 5) }
        return true
    }
}
#else

/// Simulator: there's no screen capture, so the tile explains that instead.
@MainActor @Observable
final class ScreenRecorder {
    static let shared = ScreenRecorder()
    private(set) var isRecording = false
    private(set) var startedAt: Date?
    private(set) var clipsSent = 0
    private(set) var sessionName = ""
    var problem: String?

    func start() { problem = "Screen recording works on a real iPhone, not in the simulator." }
    func stop() {}
    static func startIfRequested() {}
}
#endif
