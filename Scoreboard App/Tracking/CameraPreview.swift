import AVFoundation
import SwiftUI

/// Live camera picture with optional framing guides.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var coordinator: AVCaptureDevice.RotationCoordinator?
        var observation: NSKeyValueObservation?

        func attach(device: AVCaptureDevice?) {
            guard let device = device, coordinator?.device != device else { return }
            let rc = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            coordinator = rc
            apply()
            observation = rc.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.apply() }
            }
        }

        func apply() {
            guard let rc = coordinator, let conn = previewLayer.connection else { return }
            let a = rc.videoRotationAngleForHorizonLevelPreview
            if conn.isVideoRotationAngleSupported(a) { conn.videoRotationAngle = a }
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        v.attach(device: device)
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.attach(device: device)
    }
}

/// Thirds grid + horizon line to help frame the court.
struct FramingGuides: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                let w = g.size.width, h = g.size.height
                for i in 1..<3 {
                    p.move(to: CGPoint(x: w * CGFloat(i) / 3, y: 0)); p.addLine(to: CGPoint(x: w * CGFloat(i) / 3, y: h))
                    p.move(to: CGPoint(x: 0, y: h * CGFloat(i) / 3)); p.addLine(to: CGPoint(x: w, y: h * CGFloat(i) / 3))
                }
            }
            .stroke(Color.white.opacity(0.25), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}
