import AVFoundation

/// Plays a classic gym buzzer, synthesized in code so no sound file is needed.
/// Uses the playback audio category so it sounds even with the silent switch on.
///
/// All audio work (session setup, creating the player, playing) happens on a private
/// background queue, because those calls can block and would otherwise freeze the screen.
nonisolated final class HornPlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "scoreboard.horn", qos: .userInitiated)
    // Only touched on `queue`.
    private var player: AVAudioPlayer?

    init() {
        queue.async { self.prepare() }
    }

    func play() {
        queue.async {
            if self.player == nil { self.prepare() }
            self.player?.currentTime = 0
            if self.player?.play() != true {
                // The session may have been interrupted (e.g. a phone call); reactivate, then retry.
                self.activateSession()
                self.player?.play()
            }
        }
    }

    private func prepare() {
        activateSession()
        player = try? AVAudioPlayer(data: Self.makeBuzzer(duration: 1.2))
        player?.prepareToPlay()
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    /// Builds a 16-bit mono WAV of two detuned square-ish waves (the harsh scoreboard horn sound).
    private static func makeBuzzer(duration: Double) -> Data {
        let sampleRate = 44_100
        let count = Int(Double(sampleRate) * duration)
        var samples = [Int16]()
        samples.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            let a = sin(2 * .pi * 220 * t) > 0 ? 1.0 : -1.0
            let b = sin(2 * .pi * 277 * t) > 0 ? 1.0 : -1.0
            // Short fade in/out avoids clicks.
            let envelope = min(1, t / 0.02, (duration - t) / 0.05)
            samples.append(Int16((a + b) * 0.22 * envelope * Double(Int16.max)))
        }

        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2))
        append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        for sample in samples { append(sample) }
        return data
    }
}
