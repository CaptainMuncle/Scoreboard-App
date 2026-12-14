import Foundation

/// One step of the recording-quality ladder. The server (quality.py) uses the same ladder,
/// so the names must match.
nonisolated struct QualityTier: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var width: Int
    var height: Int
    var fps: Int
    var bitrate_mbps: Double
    var rank: Int
    var premium: Bool? = false

    var id: String { name }
    var bitrate: Int { Int(bitrate_mbps * 1_000_000) }
    var resolutionText: String { height >= 2160 ? "4K" : "\(height)p" }
    var label: String { "\(resolutionText)\(fps) · \(bitrate_mbps.formatted(.number.precision(.fractionLength(0...1)))) Mbps" }
    var title: String {
        switch name {
        case "economy": "Saver"
        case "standard": "Standard"
        case "high": "High"
        case "max": "Max"
        default: name.capitalized
        }
    }

    /// Same picture size and frame rate (only the bitrate differs) -> no camera change needed.
    func sameShape(as other: QualityTier) -> Bool { width == other.width && height == other.height && fps == other.fps }

    func withBitrate(_ mbps: Double) -> QualityTier {
        var t = self
        t.bitrate_mbps = mbps
        return t
    }

    static let economy = QualityTier(name: "economy", width: 1280, height: 720, fps: 30, bitrate_mbps: 3, rank: 0)
    static let standard = QualityTier(name: "standard", width: 1920, height: 1080, fps: 30, bitrate_mbps: 6, rank: 1)
    static let high = QualityTier(name: "high", width: 1920, height: 1080, fps: 60, bitrate_mbps: 10, rank: 2)
    static let max = QualityTier(name: "max", width: 3840, height: 2160, fps: 60, bitrate_mbps: 25, rank: 3, premium: true)
    static let ladder: [QualityTier] = [.economy, .standard, .high, .max]

    static func named(_ name: String?) -> QualityTier? { ladder.first { $0.name == name } }
    static func rank(_ r: Int) -> QualityTier { ladder[Swift.max(0, Swift.min(ladder.count - 1, r))] }
}

/// What the server thinks the next segments should be recorded at (GET /quality, or the
/// reply to every segment upload).
nonisolated struct QualityRecommendation: Decodable, Sendable {
    var tier: QualityTier
    var probe_wanted: Bool
    var probe_tier: QualityTier?
    var max_tier: String?
    var plan: String?
    var reasons: [String]?
}

/// The reply to a segment upload.
nonisolated struct SegmentUploadReply: Decodable, Sendable {
    var ok: Bool?
    var quality: QualityRecommendation?
}
