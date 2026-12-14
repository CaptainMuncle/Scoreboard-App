import AVFoundation
import Combine
import CoreGraphics
import Foundation

/// Runs tracking on the iPhone/iPad during a game.
///  - Live makes and misses right on the screen (no server needed).
///  - In "On this device" mode it also packages what it detected every few seconds and sends
///    that to the server instead of video (much smaller uploads; the server still builds the
///    full box score and plays from it).
/// Frames come from the camera; when the detector is still busy the frame is skipped, so it
/// runs as fast as this device allows without slowing the recording.
@MainActor
final class OnDeviceSession: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var makes = 0
    @Published private(set) var attempts = 0
    @Published private(set) var shots: [OnDeviceShotTracker.Shot] = []
    @Published private(set) var analysedFPS: Double = 0
    @Published private(set) var playersSeen = 0
    @Published private(set) var ballSeenPercent: Double = 0
    @Published private(set) var hasBallModel = false
    @Published private(set) var hasRims = false
    /// True while a game tracked on this device is being turned into stats.
    @Published private(set) var savingLocalGame = false

    /// Called when a game tracked on this device has been analysed and saved (or why not).
    var onLocalGame: ((LocalGameSummary?, String?) -> Void)?
    private var localNames: (game: String, home: String, away: String)?

    /// Called with each new shot (the game uses it to update the scoreboard).
    var onShot: ((OnDeviceShotTracker.Shot) -> Void)?
    /// Called with a finished batch of detections (JSON body for POST /detections).
    var onBatch: ((Int, Double, Data) -> Void)?

    private let engine = Engine()

    /// `localGame`: also build the full stats on this device (no computer needed).
    func start(calibration: CourtCalibration?, collectDetections: Bool, batchSeconds: Double,
               localGame: Bool = false, gameName: String = "", homeName: String = "Home", awayName: String = "Away") {
        localNames = localGame ? (gameName, homeName, awayName) : nil
        makes = 0
        attempts = 0
        shots = []
        running = true
        hasBallModel = engine.detector.hasBallModel
        engine.configure(calibration: calibration, collect: collectDetections, batchSeconds: batchSeconds, local: localGame)
        engine.onShot = { [weak self] shot in
            Task { @MainActor in
                guard let self else { return }
                self.attempts += 1
                if shot.made { self.makes += 1 }
                self.shots.append(shot)
                self.onShot?(shot)
            }
        }
        engine.onStats = { [weak self] fps, players, ballPct, rims in
            Task { @MainActor in
                self?.analysedFPS = fps
                self?.playersSeen = players
                self?.ballSeenPercent = ballPct
                self?.hasRims = rims
            }
        }
        engine.onBatch = { [weak self] idx, t0, data in
            Task { @MainActor in self?.onBatch?(idx, t0, data) }
        }
    }

    func updateCalibration(_ cal: CourtCalibration?) { engine.setCalibration(cal) }

    func stop() {
        running = false
        engine.flush()
        guard let names = localNames else { return }
        localNames = nil
        savingLocalGame = true
        engine.finishLocal { [weak self] log, calib in
            // runs on the engine's queue, off the main thread
            var summary: LocalGameSummary?
            var problem: String?
            if let log, let calib, log.times.count > 30, !log.players.isEmpty {
                do {
                    summary = try LocalGameStore.analyseAndSave(log: log, calib: calib, name: names.game,
                                                                homeName: names.home, awayName: names.away)
                } catch {
                    problem = "Couldn't save this game's stats: \(error.localizedDescription)"
                }
            } else {
                problem = "No stats for this game: set up the court before recording so this iPad can track it."
            }
            let s = summary, p = problem
            Task { @MainActor in
                self?.savingLocalGame = false
                self?.onLocalGame?(s, p)
            }
        }
    }

    /// The full stats so far, for the practice camera coach (nil unless this device is
    /// building the stats itself). Runs off the main thread.
    func liveReport() async -> GameReport? {
        await withCheckedContinuation { (cont: CheckedContinuation<GameReport?, Never>) in
            engine.snapshot { data in
                cont.resume(returning: data.flatMap { try? JSONDecoder().decode(GameReport.self, from: $0) })
            }
        }
    }

    /// Give this to `CameraController.setFrameTap` (it is called on the camera's queue).
    nonisolated var frameTap: (CMSampleBuffer) -> Void {
        let e = engine
        return { e.submit($0) }
    }

    /// The part that runs off the main thread.
    nonisolated final class Engine: @unchecked Sendable {
        let detector = OnDeviceDetector()
        private let tracker = OnDeviceShotTracker()
        private let queue = DispatchQueue(label: "scoped.ondevice", qos: .userInitiated)
        private let lock = NSLock()
        private var busy = false
        private var startPTS: CMTime = .invalid
        private var calibration: CourtCalibration?
        private var collect = false
        private var batchSeconds = 10.0
        private var frames: [[String: Any]] = []
        private var batchStart: Double?
        private var batchIndex = 0
        private var frameSize: CGSize = .zero
        private var rimsFor: CGSize = .zero
        private var times: [Double] = []
        private var ballHits: [Bool] = []
        // full on-device stats
        private var local = false
        private var recorder: SVRecorder?
        private var recorderCal: SVCalibration?

        var onShot: ((OnDeviceShotTracker.Shot) -> Void)?
        var onStats: ((Double, Int, Double, Bool) -> Void)?
        var onBatch: ((Int, Double, Data) -> Void)?

        func configure(calibration: CourtCalibration?, collect: Bool, batchSeconds: Double, local: Bool = false) {
            queue.async {
                self.calibration = calibration
                self.local = local
                self.recorder = nil
                self.makeRecorderIfReady()
                self.collect = collect
                self.batchSeconds = batchSeconds
                self.frames = []
                self.batchStart = nil
                self.batchIndex = 0
                self.startPTS = .invalid
                self.rimsFor = .zero
                self.tracker.reset()
                self.tracker.onShot = { [weak self] s in self?.onShot?(s) }
            }
        }

        func setCalibration(_ cal: CourtCalibration?) {
            queue.async {
                self.calibration = cal
                self.rimsFor = .zero
                if self.recorder == nil { self.makeRecorderIfReady() }
            }
        }

        /// Starts recording the game log once the court is set up (stats need court positions).
        private func makeRecorderIfReady() {
            guard local, let sv = calibration?.analysisCalibration else { return }
            recorderCal = sv
            recorder = SVRecorder(calib: sv, cfg: SVConfig())
        }

        /// A copy of the game so far, analysed on a background queue (tracking keeps going).
        func snapshot(_ done: @escaping @Sendable (Data?) -> Void) {
            queue.async {
                guard let rec = self.recorder, let cal = self.recorderCal else { done(nil); return }
                rec.syncFeats()
                let log = rec.log
                DispatchQueue.global(qos: .utility).async {
                    var cfg = SVConfig()
                    if log.fps > 1 { cfg.processFPS = log.fps }
                    done(try? SVReport.data(SVReport.run(log: log, calib: cal, cfg: cfg)))
                }
            }
        }

        /// Hands over what was recorded and stops recording.
        func finishLocal(_ done: @escaping (SVGameLog?, SVCalibration?) -> Void) {
            queue.async {
                let rec = self.recorder, cal = self.recorderCal
                self.recorder = nil
                self.local = false
                rec?.syncFeats()
                done(rec?.log, cal)
            }
        }

        func submit(_ sb: CMSampleBuffer) {
            lock.lock()
            if busy { lock.unlock(); return }      // still working on the last frame: skip this one
            busy = true
            lock.unlock()
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { done(); return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sb)
            queue.async {
                defer { self.done() }
                if !self.startPTS.isValid { self.startPTS = pts }
                let t = CMTimeGetSeconds(CMTimeSubtract(pts, self.startPTS))
                self.process(pb, t: t)
            }
        }

        private func done() {
            lock.lock(); busy = false; lock.unlock()
        }

        private func process(_ pb: CVPixelBuffer, t: Double) {
            let size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
            if size != rimsFor {
                tracker.setRims(calibration, frameSize: size)
                rimsFor = size
            }
            frameSize = size
            let dets = detector.detect(pb, withPose: collect || local, withColors: collect || local)
            if let rec = recorder, let cal = recorderCal, size.width > 0, size.height > 0 {
                let sx = Double(cal.image_size[0]) / Double(size.width)
                let sy = Double(cal.image_size[1]) / Double(size.height)
                rec.process(dets.map { $0.analysisDetection(sx: sx, sy: sy) }, t: t)
            }
            let ball = dets.filter(\.isBall).max { $0.confidence < $1.confidence }
            tracker.update(t: t, ball: ball.map { CGPoint(x: $0.rect.midX, y: $0.rect.midY) })

            // stats for the screen (last 3 s)
            times.append(t)
            ballHits.append(ball != nil)
            while let f = times.first, t - f > 3 { times.removeFirst(); ballHits.removeFirst() }
            if times.count % 5 == 0 {
                let fps = times.count > 1 ? Double(times.count - 1) / max(0.01, t - times[0]) : 0
                let pct = 100 * Double(ballHits.filter { $0 }.count) / Double(max(1, ballHits.count))
                onStats?(fps, dets.filter { !$0.isBall }.count, pct, tracker.hasRims)
            }

            guard collect else { return }
            if batchStart == nil { batchStart = t }
            var row: [String: Any] = ["t": (t * 1000).rounded() / 1000]
            row["p"] = dets.filter { !$0.isBall }.map { d -> [Double] in
                var v = [d.rect.minX, d.rect.minY, d.rect.maxX, d.rect.maxY].map { (Double($0) * 10).rounded() / 10 }
                v.append(Double(d.confidence))
                if let lab = d.lab { v += [lab.0, lab.1, lab.2].map { $0.rounded() } } else { v += [0, 0, 0] }
                if d.wrists.count == 2 {
                    for (p, c) in d.wrists { v += [Double(p.x).rounded(), Double(p.y).rounded(), Double(c)] }
                }
                return v
            }
            if let b = ball {
                row["b"] = [b.rect.minX, b.rect.minY, b.rect.maxX, b.rect.maxY].map { (Double($0) * 10).rounded() / 10 }
                    + [Double(b.confidence)]
            }
            frames.append(row)
            if let s = batchStart, t - s >= batchSeconds { emit() }
        }

        func flush() { queue.async { self.emit() } }

        private func emit() {
            guard collect, !frames.isEmpty, let s = batchStart else { return }
            let fps = frames.count > 1 ? Double(frames.count - 1) / max(0.01, ((frames.last?["t"] as? Double) ?? s) - s) : 15
            let body: [String: Any] = ["index": batchIndex, "t0": s, "fps": fps,
                                       "image_size": [Int(frameSize.width), Int(frameSize.height)], "frames": frames]
            if let d = try? JSONSerialization.data(withJSONObject: body) { onBatch?(batchIndex, s, d) }
            batchIndex += 1
            frames = []
            batchStart = nil
        }
    }
}
