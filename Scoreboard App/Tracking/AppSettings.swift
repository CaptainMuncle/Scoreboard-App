import Combine
import Foundation
import SwiftUI

/// User settings, saved in UserDefaults.
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var segmentSeconds: Double { didSet { d.set(segmentSeconds, forKey: "segmentSeconds") } }
    @Published var resolution: String { didSet { d.set(resolution, forKey: "resolution") } }      // "1080p" | "4k"
    @Published var fps: Int { didSet { d.set(fps, forKey: "fps") } }                              // 30 | 60
    @Published var lens: String { didSet { d.set(lens, forKey: "lens") } }                        // "ultrawide" | "wide"
    @Published var bitrateMbps: Double { didSet { d.set(bitrateMbps, forKey: "bitrateMbps") } }
    @Published var court: String { didSet { d.set(court, forKey: "court") } }
    @Published var homeName: String { didSet { d.set(homeName, forKey: "homeName") } }
    @Published var awayName: String { didSet { d.set(awayName, forKey: "awayName") } }
    @Published var keepLocalCopies: Bool { didSet { d.set(keepLocalCopies, forKey: "keepLocalCopies") } }
    @Published var lastSessionID: String { didSet { d.set(lastSessionID, forKey: "lastSessionID") } }
    @Published var reuseCalibration: Bool { didSet { d.set(reuseCalibration, forKey: "reuseCalibration") } }
    /// Send each finished court setup (picture + dots) to train SCOPED's court finder. Off unless turned on.
    @Published var shareCourtPictures: Bool { didSet { d.set(shareCourtPictures, forKey: "shareCourtPictures") } }

    /// Signed-in token for the hosted server (kept in the Keychain, not UserDefaults).
    @Published var cloudToken: String { didSet { Keychain.set(cloudToken, for: "cloudToken") } }
    /// "auto" picks bitrate / frame rate / resolution itself; "manual" uses the advanced settings.
    @Published var qualityMode: String { didSet { d.set(qualityMode, forKey: "qualityMode") } }
    /// "server" (video to the server), "device" (track on this iPhone/iPad), "both".
    @Published var processingMode: String { didSet { d.set(processingMode, forKey: "processingMode") } }
    /// Highest quality tier the account's plan allows (from the server).
    @Published var maxTierName: String { didSet { d.set(maxTierName, forKey: "maxTierName") } }

    init() {
        let d = UserDefaults.standard
        segmentSeconds = d.object(forKey: "segmentSeconds") as? Double ?? 10
        resolution = d.string(forKey: "resolution") ?? "1080p"
        fps = d.object(forKey: "fps") as? Int ?? 30
        lens = d.string(forKey: "lens") ?? "ultrawide"
        bitrateMbps = d.object(forKey: "bitrateMbps") as? Double ?? 10
        court = d.string(forKey: "court") ?? "ncaa"
        homeName = d.string(forKey: "homeName") ?? "Home"
        awayName = d.string(forKey: "awayName") ?? "Away"
        keepLocalCopies = d.object(forKey: "keepLocalCopies") as? Bool ?? false
        lastSessionID = d.string(forKey: "lastSessionID") ?? ""
        reuseCalibration = d.object(forKey: "reuseCalibration") as? Bool ?? true
        shareCourtPictures = d.object(forKey: "shareCourtPictures") as? Bool ?? false
        let savedToken = Keychain.get("cloudToken") ?? ""
        // older installs saved the sign-in only for this app; save it again so the share extension sees it
        if !savedToken.isEmpty { Keychain.set(savedToken, for: "cloudToken") }
        cloudToken = savedToken
        qualityMode = d.string(forKey: "qualityMode") ?? "auto"
        processingMode = d.string(forKey: "processingMode") ?? "both"
        maxTierName = d.string(forKey: "maxTierName") ?? "max"
    }

    /// SCOPED Cloud: the server every copy of the app uses (Modal; the address never changes).
    /// Update it with `cloud/deploy.sh` in scoped-vision-server (see HOSTING.md there).
    nonisolated static let cloudAddress = "https://captainmuncle--scoped-web.us-east.modal.run"

    /// True when the coach is signed in, so video can go to SCOPED Cloud.
    var hasServer: Bool { !cloudToken.isEmpty }

    var baseURL: URL? { URL(string: Self.cloudAddress) }

    var videoSize: (width: Int, height: Int) {
        switch resolution {
        case "4k": return (3840, 2160)
        case "720p": return (1280, 720)
        default: return (1920, 1080)
        }
    }
}
