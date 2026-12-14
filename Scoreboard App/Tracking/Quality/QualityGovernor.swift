import Combine
import Foundation
import UIKit

/// Picks the recording quality for every next video segment.
///
/// Auto mode combines:
///  - the server's live test of this camera spot (what the tracker actually needs: it scores
///    cheaper settings against a short "probe" recorded at high quality),
///  - how fast uploads are really going (never record more than the network can send),
///  - the iPad's heat, battery and dropped frames.
/// It steps down right away when something is struggling, and steps up only after a
/// steady minute so the picture doesn't flip back and forth. Manual mode just uses the
/// settings the user picked (the "advanced" options).
@MainActor
final class QualityGovernor: ObservableObject {
    @Published private(set) var current: QualityTier = .standard
    @Published private(set) var currentIsProbe = false
    @Published private(set) var reason = "Starting with a quick quality test"
    @Published private(set) var uploadMbps: Double?
    @Published private(set) var serverRecommendation: QualityRecommendation?

    let settings: AppSettings
    private var lastShapeChange = Date.distantPast
    private var probesSent = 0

    init(settings: AppSettings) {
        self.settings = settings
        current = settings.qualityMode == "manual" ? manualTier : .standard
    }

    var isAuto: Bool { settings.qualityMode != "manual" }

    /// The highest tier the user's plan (or this device) allows.
    var maxAllowed: QualityTier {
        let plan = QualityTier.named(settings.maxTierName) ?? .max
        // 4K60 needs a recent iPad; the camera falls back if the format doesn't exist
        return plan
    }

    /// What the user picked in the advanced settings.
    var manualTier: QualityTier {
        let w = settings.resolution == "4k" ? 3840 : (settings.resolution == "720p" ? 1280 : 1920)
        let h = settings.resolution == "4k" ? 2160 : (settings.resolution == "720p" ? 720 : 1080)
        let base = QualityTier.ladder.first { $0.width == w && $0.fps == settings.fps } ?? .standard
        return QualityTier(name: base.name, width: w, height: h, fps: settings.fps,
                           bitrate_mbps: settings.bitrateMbps, rank: base.rank, premium: base.premium)
    }

    /// Settings for the first segment of a game.
    func startOfGame() -> (tier: QualityTier, probe: Bool) {
        lastShapeChange = Date()
        guard isAuto else {
            current = manualTier
            currentIsProbe = false
            reason = "Manual quality"
            return (current, false)
        }
        // Record the first segment high so the server can test what this spot needs.
        let start = QualityTier.rank(min(QualityTier.high.rank, maxAllowed.rank))
        current = start
        currentIsProbe = true
        probesSent = 1
        reason = "Testing this camera spot"
        return (start, true)
    }

    func noteUpload(bytes: Int64, seconds: Double) {
        guard seconds > 0.05, bytes > 0 else { return }
        let mbps = Double(bytes) * 8 / seconds / 1_000_000
        // smooth it; a single slow upload shouldn't crash the quality
        uploadMbps = uploadMbps.map { 0.6 * $0 + 0.4 * mbps } ?? mbps
    }

    func noteServer(_ rec: QualityRecommendation?) {
        guard let rec else { return }
        serverRecommendation = rec
        if let maxName = rec.max_tier, maxName != settings.maxTierName { settings.maxTierName = maxName }
    }

    /// Decide the settings for the next segment.
    func next(thermal: ProcessInfo.ThermalState, droppedFrames: Int, backlog: Int) -> (tier: QualityTier, probe: Bool) {
        guard isAuto else {
            current = manualTier
            currentIsProbe = false
            reason = "Manual quality"
            return (current, false)
        }
        var why: [String] = []
        var target = serverRecommendation?.tier ?? current
        var probe = false
        let healthy = backlog <= 2 && thermal.rawValue <= ProcessInfo.ThermalState.fair.rawValue

        if let rec = serverRecommendation {
            why.append(rec.reasons?.first ?? "Tracker recommendation")
            if rec.probe_wanted && healthy && probesSent < 30 {
                target = rec.probe_tier ?? maxAllowed
                probe = true
                why = ["Re-testing quality"]
            }
        }
        // caps
        var cap = maxAllowed.rank
        if thermal == .critical { cap = 0; why.append("iPad is very hot") }
        else if thermal == .serious { cap = min(cap, 1); why.append("iPad is hot") }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = UIDevice.current.batteryLevel
        let state = UIDevice.current.batteryState
        let charging = state == .charging || state == .full
        if battery >= 0, battery < 0.15, !charging { cap = min(cap, 1); why.append("battery low") }
        if backlog > 3 { cap = min(cap, max(0, current.rank - 1)); why.append("uploads are falling behind") }
        if target.rank > cap {
            target = QualityTier.rank(cap)
            probe = false
        }
        // dropped frames: the iPad can't keep up at 60 fps
        if droppedFrames > 20 && target.fps > 30 {
            target = QualityTier.ladder.last { $0.fps == 30 && $0.rank <= target.rank } ?? .standard
            why.append("dropping frames at 60 fps")
        }
        // never record more than the network can carry (25% headroom)
        if let up = uploadMbps, !probe {
            if target.bitrate_mbps * 1.25 > up {
                let fits = QualityTier.ladder.last { $0.rank <= target.rank && $0.bitrate_mbps * 1.25 <= up }
                if let fits { target = fits } else { target = QualityTier.economy.withBitrate(max(1.5, up * 0.7)) }
                why.append("upload is \(Int(up)) Mbps")
            }
        }
        // steady: only change size/frame rate upward after a calm minute; downward right away
        if !target.sameShape(as: current) && target.rank > current.rank && !probe
            && Date().timeIntervalSince(lastShapeChange) < 60 {
            target = current.withBitrate(min(current.bitrate_mbps, target.bitrate_mbps))
        }
        if !target.sameShape(as: current) { lastShapeChange = Date() }
        if probe { probesSent += 1 }
        current = target
        currentIsProbe = probe
        reason = why.first ?? "Tracking well"
        return (target, probe)
    }
}
