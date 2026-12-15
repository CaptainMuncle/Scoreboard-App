import AVFoundation
import Observation
import SwiftUI
import Vision

/// One person's body joints, in the picture's unit square (0–1, top-left origin).
nonisolated struct BodySkeleton: Sendable, Equatable {
    var joints: [BodyJoint: CGPoint]
}

nonisolated enum BodyJoint: Int, CaseIterable, Sendable {
    case nose, neck, leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist,
         root, leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

    var vision: VNHumanBodyPoseObservation.JointName {
        switch self {
        case .nose: .nose
        case .neck: .neck
        case .leftShoulder: .leftShoulder
        case .rightShoulder: .rightShoulder
        case .leftElbow: .leftElbow
        case .rightElbow: .rightElbow
        case .leftWrist: .leftWrist
        case .rightWrist: .rightWrist
        case .root: .root
        case .leftHip: .leftHip
        case .rightHip: .rightHip
        case .leftKnee: .leftKnee
        case .rightKnee: .rightKnee
        case .leftAnkle: .leftAnkle
        case .rightAnkle: .rightAnkle
        }
    }
}

/// Bones to draw: (from, to, side). Side 0 = spine/head (white), 1 = left (blue), 2 = right (orange).
nonisolated let bodyBones: [(BodyJoint, BodyJoint, Int)] = [
    (.nose, .neck, 0), (.neck, .root, 0),
    (.neck, .leftShoulder, 1), (.leftShoulder, .leftElbow, 1), (.leftElbow, .leftWrist, 1),
    (.neck, .rightShoulder, 2), (.rightShoulder, .rightElbow, 2), (.rightElbow, .rightWrist, 2),
    (.root, .leftHip, 1), (.leftHip, .leftKnee, 1), (.leftKnee, .leftAnkle, 1),
    (.root, .rightHip, 2), (.rightHip, .rightKnee, 2), (.rightKnee, .rightAnkle, 2),
]

/// Finds bodies in one picture with Apple Vision (on the device). Players far away are small, so a wide
/// picture is also checked in two overlapping halves, which finds about twice as many of them.
nonisolated enum BodyPoseFinder {
    static func find(in pb: CVPixelBuffer) -> [BodySkeleton] {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        // a wide picture: two overlapping halves (they cover everything, and find small far players the
        // whole picture misses); both run at the same time
        let regions = w > h
            ? [CGRect(x: 0, y: 0, width: 0.55, height: 1), CGRect(x: 0.45, y: 0, width: 0.55, height: 1)]
            : [CGRect(x: 0, y: 0, width: 1, height: 1)]
        var perRegion = [[VNHumanBodyPoseObservation]](repeating: [], count: regions.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: regions.count) { i in
            let req = VNDetectHumanBodyPoseRequest()
            req.regionOfInterest = regions[i]
            try? VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up).perform([req])
            lock.lock(); perRegion[i] = req.results ?? []; lock.unlock()
        }
        var out: [BodySkeleton] = []
        for (roi, results) in zip(regions, perRegion) {
            for obs in results {
                guard let pts = try? obs.recognizedPoints(.all) else { continue }
                var joints: [BodyJoint: CGPoint] = [:]
                for j in BodyJoint.allCases {
                    guard let p = pts[j.vision], p.confidence > 0.3 else { continue }
                    // points are relative to the region (lower-left origin)
                    let x = roi.minX + p.location.x * roi.width
                    let y = roi.minY + p.location.y * roi.height
                    joints[j] = CGPoint(x: x, y: 1 - y)
                }
                if joints.count >= 5 { out.append(BodySkeleton(joints: joints)) }
            }
        }
        return dedupe(out)
    }

    /// The same person found in the whole picture and in a half: keep the one with more joints.
    static func dedupe(_ list: [BodySkeleton]) -> [BodySkeleton] {
        var kept: [BodySkeleton] = []
        for s in list.sorted(by: { $0.joints.count > $1.joints.count }) {
            guard let c = center(s) else { continue }
            if !kept.contains(where: { k in center(k).map { hypot($0.x - c.x, $0.y - c.y) < 0.03 } ?? false }) {
                kept.append(s)
            }
        }
        return kept
    }

    static func center(_ s: BodySkeleton) -> CGPoint? {
        s.joints[.root] ?? s.joints[.neck] ?? s.joints.values.first
    }
}

/// Live skeletons for the camera screen: takes camera frames, keeps the latest bodies (about 10 a second).
@MainActor @Observable
final class LiveBodyPose {
    var bodies: [BodySkeleton] = []
    @ObservationIgnored private let queue = DispatchQueue(label: "scoped.bodypose", qos: .userInitiated)
    @ObservationIgnored nonisolated(unsafe) private var busy = false
    @ObservationIgnored nonisolated(unsafe) private var last = 0.0
    @ObservationIgnored nonisolated(unsafe) private var count = 0

    /// For CameraController.setPoseTap. Called on the camera's frame queue.
    nonisolated var tap: (CMSampleBuffer) -> Void {
        { [weak self] sb in
            guard let self, !self.busy, let pb = CMSampleBufferGetImageBuffer(sb) else { return }
            let now = CACurrentMediaTime()
            guard now - self.last > 0.066 else { return }      // up to ~15 looks a second
            self.busy = true
            self.last = now
            self.queue.async {
                let t0 = CACurrentMediaTime()
                let found = BodyPoseFinder.find(in: pb)
                self.count += 1
                if self.count % 60 == 0 {
                    print("[SCOPED] body pose: \(Int((CACurrentMediaTime() - t0) * 1000)) ms, \(found.count) bodies")
                }
                self.busy = false
                Task { @MainActor in self.bodies = found }
            }
        }
    }
}

/// Skeletons for film that's playing: reads the frame on screen from the player and finds the bodies.
@MainActor @Observable
final class PlaybackBodyPose {
    var bodies: [BodySkeleton] = []
    @ObservationIgnored private var output: AVPlayerItemVideoOutput?
    @ObservationIgnored private weak var item: AVPlayerItem?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var lastTime = -1.0
    @ObservationIgnored private let queue = DispatchQueue(label: "scoped.bodypose.film", qos: .userInitiated)

    /// Call on every redraw; looks again about 8 times a second of film (or once when paused on a new spot).
    func update(player: AVPlayer) {
        guard let current = player.currentItem else { return }
        if current !== item {
            let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            current.add(o)
            output = o
            item = current
            bodies = []
        }
        let t = current.currentTime()
        guard !busy, abs(t.seconds - lastTime) > 0.12 || (player.rate == 0 && t.seconds != lastTime),
              let output, output.hasNewPixelBuffer(forItemTime: t) || player.rate == 0,
              let pb = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return }
        busy = true
        lastTime = t.seconds
        nonisolated(unsafe) let buffer = pb
        queue.async { [weak self] in
            let found = BodyPoseFinder.find(in: buffer)
            Task { @MainActor in
                self?.bodies = found
                self?.busy = false
            }
        }
    }
}

/// Draws the skeletons: soft glow under bright bones, left side blue, right side orange, spine white.
nonisolated enum SkeletonDrawing {
    static let left = Color(red: 120.0 / 255, green: 167.0 / 255, blue: 1.0)   // water on ink #78A7FF (literal: this enum is nonisolated)
    static let right = Color(red: 1.0, green: 138.0 / 255, blue: 43.0 / 255)  // ball on ink #FF8A2B

    /// rect: where the picture sits in the view (aspect fit).
    static func draw(_ ctx: GraphicsContext, bodies: [BodySkeleton], in rect: CGRect) {
        func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height) }
        for body in bodies {
            // line width follows the body's size on screen (far players get thinner lines)
            let ys = body.joints.values.map(\.y)
            let height = ((ys.max() ?? 0) - (ys.min() ?? 0)) * rect.height
            let lw = max(1.5, min(5, height / 40))
            for (a, b, side) in bodyBones {
                guard let pa = body.joints[a], let pb = body.joints[b] else { continue }
                var path = Path()
                path.move(to: pt(pa))
                path.addLine(to: pt(pb))
                let color = side == 1 ? left : side == 2 ? right : Color.white
                ctx.stroke(path, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: lw * 3.2, lineCap: .round))
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }
            for (j, p) in body.joints where j != .nose {
                let r = lw * 0.9
                let c = pt(p)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            }
            if let head = body.joints[.nose] {
                let r = lw * 2.2
                let c = pt(head)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(.white.opacity(0.9)), lineWidth: max(1, lw * 0.7))
            }
        }
    }

    /// The aspect-fit rectangle of a picture of `picture` size inside `view`.
    static func fitRect(picture: CGSize, in view: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return CGRect(origin: .zero, size: view) }
        let s = min(view.width / picture.width, view.height / picture.height)
        let w = picture.width * s, h = picture.height * s
        return CGRect(x: (view.width - w) / 2, y: (view.height - h) / 2, width: w, height: h)
    }
}

/// Live skeletons over the camera preview (the preview is aspect fit).
struct LiveSkeletonOverlay: View {
    let pose: LiveBodyPose
    let frameSize: CGSize

    var body: some View {
        Canvas { ctx, size in
            SkeletonDrawing.draw(ctx, bodies: pose.bodies, in: SkeletonDrawing.fitRect(picture: frameSize, in: size))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
