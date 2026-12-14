import Combine
import AVFoundation
import CoreImage
import ImageIO
import UIKit

/// Owns the capture session. The iPad should sit on a tripod, high up, seeing the
/// whole court (or half court). Stabilisation is turned OFF on purpose: digital
/// stabilisation shifts the picture around, which breaks the court calibration.
nonisolated final class CameraController: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    @Published var authorized = false
    @Published var isRecording = false
    @Published var lensName = ""
    @Published var formatDescription = ""
    @Published var locked = false
    @Published var droppedFrames = 0
    @Published var thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    @Published var errorMessage: String?

    private let output = AVCaptureVideoDataOutput()
    private let frameQueue = DispatchQueue(label: "scoped.camera.frames", qos: .userInitiated)
    private let sessionQueue = DispatchQueue(label: "scoped.camera.session")
    private(set) var device: AVCaptureDevice?
    private var writer: SegmentWriter?                 // only touched on frameQueue
    private var snapshotRequest: ((Data?) -> Void)?    // only touched on frameQueue
    private var snapshotToken: UUID?                   // only touched on frameQueue
    private let ciContext = CIContext()
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var thermalObserver: NSObjectProtocol?
    /// Every camera frame is also handed here (on the capture queue) for on-device tracking.
    private var frameTap: ((CMSampleBuffer) -> Void)?
    /// Body skeletons on the camera screen (LiveBodyPose); separate from on-device tracking.
    private var poseTap: ((CMSampleBuffer) -> Void)?
    /// Size of the frames the camera is delivering right now.
    @Published var frameSize: CGSize = .zero
    private var droppedSinceAsk = 0

    override init() {
        super.init()
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thermal = ProcessInfo.processInfo.thermalState
        }
    }

    // MARK: setup

    @MainActor func requestAccessAndConfigure(settings: AppSettings) {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            DispatchQueue.main.async {
                self?.authorized = ok
                if ok { self?.configure(settings: settings) }
                else { self?.errorMessage = "Camera access is off. Turn it on in Settings > Privacy > Camera." }
            }
        }
    }

    @MainActor func configure(settings: AppSettings) {
        let lens = settings.lens
        let size = settings.videoSize
        let fps = settings.fps
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let s = self.session
            s.beginConfiguration()
            s.sessionPreset = .inputPriority
            for i in s.inputs { s.removeInput(i) }
            for o in s.outputs { s.removeOutput(o) }

            let wanted: AVCaptureDevice.DeviceType = lens == "ultrawide" ? .builtInUltraWideCamera : .builtInWideAngleCamera
            guard let dev = AVCaptureDevice.default(wanted, for: .video, position: .back)
                    ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: dev), s.canAddInput(input) else {
                s.commitConfiguration()
                DispatchQueue.main.async { self.errorMessage = "No back camera found." }
                return
            }
            s.addInput(input)
            self.device = dev

            let desc = self.applyFormat(dev, width: size.width, height: size.height, fps: fps)
            do {
                try dev.lockForConfiguration()
                if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
                if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                if dev.isGeometricDistortionCorrectionSupported { dev.isGeometricDistortionCorrectionEnabled = true }
                dev.unlockForConfiguration()
            } catch {
                DispatchQueue.main.async { self.errorMessage = "Camera setup failed: \(error.localizedDescription)" }
            }

            self.output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            self.output.alwaysDiscardsLateVideoFrames = true
            self.output.setSampleBufferDelegate(self, queue: self.frameQueue)
            if s.canAddOutput(self.output) { s.addOutput(self.output) }
            if let conn = self.output.connection(with: .video), conn.isVideoStabilizationSupported {
                conn.preferredVideoStabilizationMode = .off
            }
            s.commitConfiguration()
            if !s.isRunning { s.startRunning() }

            let name = dev.deviceType == .builtInUltraWideCamera ? "Ultra wide (0.5×)" : "Wide (1×)"
            DispatchQueue.main.async {
                self.lensName = name
                self.formatDescription = desc
                self.locked = false
                self.setupRotation(device: dev)
            }
        }
    }

    /// Switch the camera to a size / frame rate (falls back to 1080p30). Returns a label.
    @discardableResult
    private func applyFormat(_ dev: AVCaptureDevice, width: Int, height: Int, fps: Int) -> String {
        let format = bestFormat(dev, width: width, height: height, fps: fps)
            ?? bestFormat(dev, width: width, height: height, fps: 30)
            ?? bestFormat(dev, width: 1920, height: 1080, fps: 30)
        guard let f = format, (try? dev.lockForConfiguration()) != nil else { return "" }
        defer { dev.unlockForConfiguration() }
        // keep focus/exposure locks across a format change
        let focus = dev.focusMode, exposure = dev.exposureMode
        dev.activeFormat = f
        let maxFps = f.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30
        let useFps = Int32(min(Double(fps), maxFps))
        dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: useFps)
        dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: useFps)
        if dev.isFocusModeSupported(focus) { dev.focusMode = focus }
        if dev.isExposureModeSupported(exposure) { dev.exposureMode = exposure }
        let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        return "\(d.width)x\(d.height) @ \(useFps) fps"
    }

    /// Auto quality: record the next segment at `tier`. Changing picture size or frame rate
    /// reconfigures the camera (the current segment ends there); bitrate-only changes don't.
    @MainActor func setNextSegment(_ tier: QualityTier, probe: Bool, segmentSeconds: Double, reshape: Bool) {
        let opts = SegmentWriter.Options(width: tier.width, height: tier.height, fps: tier.fps,
                                         bitrate: tier.bitrate, segmentSeconds: segmentSeconds,
                                         tier: tier.name, probe: probe)
        frameQueue.async { self.writer?.setNext(opts) }
        guard reshape, let dev = device else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let desc = self.applyFormat(dev, width: tier.width, height: tier.height, fps: tier.fps)
            DispatchQueue.main.async { if !desc.isEmpty { self.formatDescription = desc } }
        }
    }

    /// Frames dropped since the last time this was asked (auto quality watches it).
    @MainActor func takeDroppedCount() -> Int {
        let n = droppedSinceAsk
        droppedSinceAsk = 0
        return n
    }

    /// Hand every frame to the body skeleton overlay (nil to stop). It drops frames it can't keep up with.
    func setPoseTap(_ tap: ((CMSampleBuffer) -> Void)?) {
        frameQueue.async { self.poseTap = tap }
    }

    /// Hand every frame to on-device tracking (nil to stop).
    func setFrameTap(_ tap: ((CMSampleBuffer) -> Void)?) {
        frameQueue.async { self.frameTap = tap }
    }

    private func bestFormat(_ dev: AVCaptureDevice, width: Int, height: Int, fps: Int) -> AVCaptureDevice.Format? {
        let candidates = dev.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return Int(d.width) == width && Int(d.height) == height &&
                f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Double(fps) }
        }
        // prefer full-range 4:2:0 formats, which is what we capture
        return candidates.first {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        } ?? candidates.first
    }

    /// Keep the recorded video level with the horizon in either landscape orientation.
    private func setupRotation(device: AVCaptureDevice) {
        let rc = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotationCoordinator = rc
        applyCaptureRotation()
        rotationObservation = rc.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyCaptureRotation() }
        }
    }

    private func applyCaptureRotation() {
        guard !isRecording, let rc = rotationCoordinator else { return }   // never rotate mid-game
        let angle = rc.videoRotationAngleForHorizonLevelCapture
        sessionQueue.async { [weak self] in
            if let conn = self?.output.connection(with: .video), conn.isVideoRotationAngleSupported(angle) {
                conn.videoRotationAngle = angle
            }
        }
    }

    // MARK: focus / exposure

    /// Lock focus, exposure and white balance so the picture doesn't pulse during the game.
    @MainActor func toggleLock() {
        guard let dev = device else { return }
        let lock = !locked
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                try dev.lockForConfiguration()
                if lock {
                    if dev.isFocusModeSupported(.locked) { dev.focusMode = .locked }
                    if dev.isExposureModeSupported(.locked) { dev.exposureMode = .locked }
                    if dev.isWhiteBalanceModeSupported(.locked) { dev.whiteBalanceMode = .locked }
                } else {
                    if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
                    if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                    if dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { dev.whiteBalanceMode = .continuousAutoWhiteBalance }
                }
                dev.unlockForConfiguration()
                DispatchQueue.main.async { self.locked = lock }
            } catch {}
        }
    }

    /// Turns the camera off when leaving the tracking screen (not while recording).
    @MainActor func stopPreview() {
        guard !isRecording else { return }
        sessionQueue.async { [weak self] in
            guard let s = self?.session, s.isRunning else { return }
            s.stopRunning()
        }
    }

    // MARK: recording

    @MainActor func startRecording(prefix: String, folder: URL, tier: QualityTier, probe: Bool,
                                   segmentSeconds: Double,
                                   onSegment: @escaping (SegmentWriter.Finished) -> Void) {
        let opts = SegmentWriter.Options(width: tier.width, height: tier.height, fps: tier.fps,
                                         bitrate: tier.bitrate, segmentSeconds: segmentSeconds,
                                         tier: tier.name, probe: probe)
        if let dev = device {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                let desc = self.applyFormat(dev, width: tier.width, height: tier.height, fps: tier.fps)
                DispatchQueue.main.async { if !desc.isEmpty { self.formatDescription = desc } }
            }
        }
        let w = SegmentWriter(options: opts, folder: folder, prefix: prefix)
        w.onSegment = onSegment
        frameQueue.async { self.writer = w }
        isRecording = true
        droppedFrames = 0
        UIApplication.shared.isIdleTimerDisabled = true
    }

    @MainActor func stopRecording(completion: @escaping () -> Void) {
        frameQueue.async {
            guard let w = self.writer else { DispatchQueue.main.async(execute: completion); return }
            self.writer = nil
            w.stop {
                Task { @MainActor in
                    self.isRecording = false
                    // Hand screen-sleep back to the scoreboard's own "Keep Awake" setting.
                    UIApplication.shared.isIdleTimerDisabled = UserDefaults.standard.object(forKey: "keepAwake") as? Bool ?? true
                    completion()
                }
            }
        }
    }

    /// One still frame as an image (court setup on the iPad).
    func snapshotImage() async -> UIImage? {
        guard let d = await snapshotJPEG() else { return nil }
        return UIImage(data: d)
    }

    /// One still frame (JPEG) for calibrating the court on the computer.
    /// Returns nil if no camera frame arrives within `timeout` (camera off or not allowed).
    /// Horizontal field of view of the lens in use (degrees). Automatic court setup uses it
    /// to work out where the camera is.
    var horizontalFOV: Double? {
        guard let f = device?.activeFormat.videoFieldOfView, f > 1 else { return nil }
        return Double(f)
    }

    func snapshotJPEG(timeout: TimeInterval = 3) async -> Data? {
        await withCheckedContinuation { cont in
            frameQueue.async {
                // Only one request at a time: release an older one instead of leaving it waiting.
                self.snapshotRequest?(nil)
                let token = UUID()
                self.snapshotToken = token
                self.snapshotRequest = { cont.resume(returning: $0) }
                self.frameQueue.asyncAfter(deadline: .now() + timeout) {
                    guard self.snapshotToken == token, let req = self.snapshotRequest else { return }
                    self.snapshotRequest = nil
                    req(nil)
                }
            }
        }
    }

    // MARK: AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let req = snapshotRequest, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            snapshotRequest = nil
            let img = CIImage(cvPixelBuffer: pb)
            let data = ciContext.jpegRepresentation(of: img, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
            req(data)
        }
        writer?.append(sampleBuffer)
        frameTap?(sampleBuffer)
        poseTap?(sampleBuffer)
        if let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let sz = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
            if sz != lastSize {
                lastSize = sz
                DispatchQueue.main.async { self.frameSize = sz }
            }
        }
    }
    private var lastSize: CGSize = .zero   // only touched on frameQueue

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard writer != nil else { return }
        DispatchQueue.main.async { self.droppedFrames += 1; self.droppedSinceAsk += 1 }
    }
}
