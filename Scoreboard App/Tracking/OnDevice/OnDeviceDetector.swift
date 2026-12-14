import CoreImage
import CoreML
import Vision

/// Finds players and the ball in a camera frame, on the iPhone/iPad itself.
///
/// Uses the bundled `ScopedDetector` Core ML model (YOLO11n, COCO "person" + "sports ball")
/// when it's in the app. Without it, it falls back to Apple's built-in person detector,
/// which finds players but not the ball. Wrists come from Apple's body-pose request, and
/// each player's jersey colour is averaged from the torso so teams can be told apart.
nonisolated final class OnDeviceDetector {
    struct Detection: Sendable {
        var rect: CGRect               // image pixels, origin top-left
        var confidence: Float
        var isBall: Bool
        var lab: (Double, Double, Double)? = nil        // torso colour, OpenCV-style 0...255 Lab
        var wrists: [(CGPoint, Float)] = []             // image pixels
    }

    private var yolo: VNCoreMLRequest?
    private let people = VNDetectHumanRectanglesRequest()
    private let pose = VNDetectHumanBodyPoseRequest()
    private let ci = CIContext(options: [.workingColorSpace: NSNull()])
    var hasBallModel: Bool { yolo != nil }
    var personThreshold: Float = 0.3
    var ballThreshold: Float = 0.15

    init() {
        people.upperBodyOnly = false
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        if let url = Bundle.main.url(forResource: "ScopedDetector", withExtension: "mlmodelc"),
           let ml = try? MLModel(contentsOf: url, configuration: cfg),
           let vm = try? VNCoreMLModel(for: ml) {
            let r = VNCoreMLRequest(model: vm)
            r.imageCropAndScaleOption = .scaleFit
            yolo = r
        }
    }

    func detect(_ pb: CVPixelBuffer, withPose: Bool = true, withColors: Bool = true) -> [Detection] {
        let W = CGFloat(CVPixelBufferGetWidth(pb)), H = CGFloat(CVPixelBufferGetHeight(pb))
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up)
        var reqs: [VNRequest] = []
        if let yolo { reqs.append(yolo) } else { reqs.append(people) }
        if withPose { reqs.append(pose) }
        try? handler.perform(reqs)

        var dets: [Detection] = []
        if let yolo, let obs = yolo.results?.first as? VNCoreMLFeatureValueObservation,
           let arr = obs.featureValue.multiArrayValue {
            dets = decodeYOLO(arr, W: W, H: H)
        } else if let res = people.results {
            dets = res.map { o in
                Detection(rect: toPixels(o.boundingBox, W, H), confidence: o.confidence, isBall: false)
            }.filter { $0.confidence >= personThreshold }
        }
        if withPose, let poses = pose.results { attachWrists(poses, to: &dets, W: W, H: H) }
        if withColors {
            let image = CIImage(cvPixelBuffer: pb)
            for i in dets.indices where !dets[i].isBall { dets[i].lab = torsoLab(image, dets[i].rect, H: H) }
        }
        return dets
    }

    // MARK: YOLO output  [1, 84, 8400]: cx, cy, w, h, then 80 class scores (input 640x640)

    private func decodeYOLO(_ arr: MLMultiArray, W: CGFloat, H: CGFloat) -> [Detection] {
        guard arr.shape.count == 3, arr.dataType == .float32 else { return [] }
        let n = arr.shape[2].intValue
        let s1 = arr.strides[1].intValue, s2 = arr.strides[2].intValue
        let p = arr.dataPointer.bindMemory(to: Float32.self, capacity: arr.count)
        let input: CGFloat = 640
        let scale = min(input / W, input / H)
        let padX = (input - W * scale) / 2, padY = (input - H * scale) / 2
        var persons: [Detection] = [], balls: [Detection] = []
        for i in 0..<n {
            let ps = p[(4 + 0) * s1 + i * s2]
            let bs = p[(4 + 32) * s1 + i * s2]
            guard ps >= personThreshold || bs >= ballThreshold else { continue }
            let cx = CGFloat(p[0 * s1 + i * s2]), cy = CGFloat(p[1 * s1 + i * s2])
            let w = CGFloat(p[2 * s1 + i * s2]), h = CGFloat(p[3 * s1 + i * s2])
            let r = CGRect(x: (cx - w / 2 - padX) / scale, y: (cy - h / 2 - padY) / scale, width: w / scale, height: h / scale)
            if ps >= personThreshold { persons.append(Detection(rect: r, confidence: ps, isBall: false)) }
            if bs >= ballThreshold { balls.append(Detection(rect: r, confidence: bs, isBall: true)) }
        }
        return nms(persons, 0.5) + nms(balls, 0.4).prefix(3)
    }

    private func nms(_ d: [Detection], _ thr: CGFloat) -> [Detection] {
        var keep: [Detection] = []
        for x in d.sorted(by: { $0.confidence > $1.confidence }).prefix(300) {
            if keep.allSatisfy({ iou($0.rect, x.rect) < thr }) { keep.append(x) }
        }
        return keep
    }

    private func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let inter = i.width * i.height
        return inter / (a.width * a.height + b.width * b.height - inter)
    }

    // MARK: helpers

    /// Vision rects are normalised with the origin at the bottom-left.
    private func toPixels(_ r: CGRect, _ W: CGFloat, _ H: CGFloat) -> CGRect {
        CGRect(x: r.minX * W, y: (1 - r.maxY) * H, width: r.width * W, height: r.height * H)
    }

    private func attachWrists(_ poses: [VNHumanBodyPoseObservation], to dets: inout [Detection], W: CGFloat, H: CGFloat) {
        for o in poses {
            var pts: [(CGPoint, Float)] = []
            for j in [VNHumanBodyPoseObservation.JointName.leftWrist, .rightWrist] {
                if let rp = try? o.recognizedPoint(j), rp.confidence > 0.2 {
                    pts.append((CGPoint(x: rp.location.x * W, y: (1 - rp.location.y) * H), rp.confidence))
                }
            }
            guard !pts.isEmpty else { continue }
            // give the wrists to the player box that contains them
            if let i = dets.indices.filter({ !dets[$0].isBall })
                .first(where: { k in pts.allSatisfy { dets[k].rect.insetBy(dx: -dets[k].rect.width * 0.3, dy: -10).contains($0.0) } }) {
                dets[i].wrists = pts
            }
        }
    }

    private func torsoLab(_ image: CIImage, _ r: CGRect, H: CGFloat) -> (Double, Double, Double)? {
        let t = CGRect(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.2, width: r.width * 0.5, height: r.height * 0.3)
        guard t.width >= 2, t.height >= 2 else { return nil }
        let ciRect = CGRect(x: t.minX, y: H - t.maxY, width: t.width, height: t.height)   // CI origin bottom-left
        guard let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: ciRect)]),
              let out = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        ci.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: out.extent.minX, y: out.extent.minY, width: 1, height: 1),
                  format: .RGBA8, colorSpace: nil)
        return Self.lab(r: Double(px[0]) / 255, g: Double(px[1]) / 255, b: Double(px[2]) / 255)
    }

    /// sRGB -> CIE Lab, scaled like OpenCV's 8-bit Lab (L*255/100, a+128, b+128).
    static func lab(r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let R = lin(r), G = lin(g), B = lin(b)
        let X = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.95047
        let Y = 0.2126 * R + 0.7152 * G + 0.0722 * B
        let Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116 }
        let L = 116 * f(Y) - 16, a = 500 * (f(X) - f(Y)), bb = 200 * (f(Y) - f(Z))
        return (L * 255 / 100, a + 128, bb + 128)
    }
}
