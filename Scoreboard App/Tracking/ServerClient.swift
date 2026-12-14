import Foundation
import UIKit

struct ServerHealth: Decodable {
    let ok: Bool
    let version: String
    let device: String
    let token_required: Bool
    var mode: String? = nil              // "cloud"
    var sign_in_required: Bool? = nil
    var features: [String]? = nil
    var public_url: String? = nil        // home computer's internet address (serve --anywhere)
}

/// Reply from automatic court setup (server autocal.py).
struct AutoSetupReply: Decodable {
    let ok: Bool
    let confidence: Double
    var calibration: CourtCalibration?
    var hoops_found: Int = 0
    var hoops_expected: Int = 0
    var reasons: [String] = []
    /// Saved on the game (the court finder was sure).
    var applied: Bool? = nil
    /// Not sure: the court finder's best guess, for "Looks right?".
    var guess: CourtCalibration? = nil
    /// How much of the guessed court sits on painted lines (0–1).
    var guess_on_lines: Double? = nil
}

struct SessionSummary: Decodable, Identifiable {
    let id: String
    let name: String
    let calibrated: Bool?
    let state: String?
    let segments_received: Int?
    let segments_processed: Int?
    let seconds_received: Double?
    let seconds_processed: Double?
    // Added for the Games screens (all optional so older servers still decode).
    var created: Double? = nil
    var court: String? = nil
    var team_names: [String]? = nil
    var recording: Bool? = nil
    var progress: Double? = nil
    var error: String? = nil
    var has_report: Bool? = nil
    var segments: [SegmentInfo]? = nil
    /// An example game from openly licensed film (everyone can watch it, nobody can change it).
    var example: Bool? = nil
    /// Where an example's film came from (shown with it).
    var credit: String? = nil
    /// The court finder wasn't sure and its best guess was used, so the stats may be off.
    var court_guessed: Bool? = nil
}

/// One stored piece of a game's video and where it sits in the game timeline.
struct SegmentInfo: Decodable, Hashable {
    let index: Int
    let t0: Double
    let duration: Double
}

struct LiveTeam: Decodable { let id: Int; let name: String }

struct LiveEvent: Decodable, Identifiable {
    var id: String { "\(t)-\(type)-\(player_label ?? "")" }
    let type: String
    let t: Double
    let team: Int?
    let player_label: String?
    let other_label: String?
    let detail: [String: JSONValue]?
}

struct LiveResponse: Decodable {
    let session: SessionSummary
    let score: [Int]
    let teams: [LiveTeam]?
    let events: [LiveEvent]
}

extension LiveEvent {
    /// "3PT ✓", "PICK", "STEAL"… for small live panels.
    var shortName: String {
        switch type {
        case "shot":
            let made = detail?["made"]?.bool ?? false
            let v = Int(detail?["value"]?.number ?? 2)
            return (v == 1 ? "FT" : "\(v)PT") + (made ? " ✓" : " ✗")
        case "ball_screen": return "PICK"
        case "off_ball_screen": return "SCREEN"
        default: return type.replacingOccurrences(of: "_", with: " ").uppercased()
        }
    }

    /// Who did it: "#12 → #3", "#5 for #22"…
    var shortText: String {
        let p = player_label ?? "", o = other_label ?? ""
        switch type {
        case "pass", "handoff": return "\(p) → \(o)"
        case "ball_screen", "off_ball_screen": return "\(p) for \(o)"
        case "steal": return "\(p) from \(o)"
        default: return p
        }
    }
}

/// Minimal JSON value so we can decode the free-form "detail" dictionaries.
nonisolated enum JSONValue: Decodable, Sendable {
    case string(String), number(Double), bool(Bool), null, other

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else { self = .other }
    }

    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var number: Double? { if case .number(let d) = self { return d }; return nil }
    var string: String? { if case .string(let s) = self { return s }; return nil }
}

enum ServerError: LocalizedError {
    case noServer, badStatus(Int, String)
    var errorDescription: String? {
        switch self {
        case .noServer: return "Sign in with Apple in Settings to use SCOPED Cloud."
        case .badStatus(let c, let m): return "Server error \(c): \(m)"
        }
    }
}

/// Talks to SCOPED Cloud (scoped-vision-server running on Modal).
final class ServerClient {
    let settings: AppSettings
    let session: URLSession

    init(settings: AppSettings) {
        self.settings = settings
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 600
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    func request(_ path: String, method: String = "GET") throws -> URLRequest {
        guard let base = settings.baseURL, let url = URL(string: base.absoluteString + path) else { throw ServerError.noServer }
        var r = URLRequest(url: url)
        r.httpMethod = method
        if !settings.cloudToken.isEmpty { r.setValue("Bearer \(settings.cloudToken)", forHTTPHeaderField: "Authorization") }
        return r
    }

    private func check(_ data: Data, _ resp: URLResponse) throws {
        guard let h = resp as? HTTPURLResponse else { return }
        if !(200..<300).contains(h.statusCode) {
            throw ServerError.badStatus(h.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Checks SCOPED Cloud answers. Returns the health reply, or throws.
    @discardableResult
    func connect() async throws -> ServerHealth {
        try await health()
    }

    func health() async throws -> ServerHealth {
        let (d, r) = try await session.data(for: try request("/api/health"))
        try check(d, r)
        return try JSONDecoder().decode(ServerHealth.self, from: d)
    }

    func createSession(name: String, camera: [String: Any]) async throws -> SessionSummary {
        var r = try request("/api/sessions", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "name": name, "court": settings.court, "device": "iPad",
            "team_names": [settings.homeName, settings.awayName], "camera": camera,
        ]
        if settings.reuseCalibration && !settings.lastSessionID.isEmpty {
            body["copy_calibration_from"] = settings.lastSessionID
        }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
        return try JSONDecoder().decode(SessionSummary.self, from: d)
    }

    func setRecording(sessionID: String, recording: Bool) async throws {
        var r = try request("/api/sessions/\(sessionID)", method: "PATCH")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["recording": recording])
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
    }

    func sendCalibrationPhoto(sessionID: String, jpeg: Data) async throws {
        var r = try request("/api/sessions/\(sessionID)/frame.jpg", method: "POST")
        r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        let (d, resp) = try await session.upload(for: r, from: jpeg)
        try check(d, resp)
    }

    /// Sends one video segment. The reply says what quality to record next (auto quality).
    @discardableResult
    func uploadSegment(sessionID: String, index: Int, startTime: Double, file: URL,
                       tier: String? = nil, probe: Bool = false, uploadMbps: Double? = nil) async throws -> SegmentUploadReply? {
        var r = try request("/api/sessions/\(sessionID)/segments/\(index)", method: "PUT")
        r.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
        r.setValue(String(format: "%.3f", startTime), forHTTPHeaderField: "X-Start-Time")
        if let tier, !tier.isEmpty { r.setValue(tier, forHTTPHeaderField: "X-Tier") }
        if probe { r.setValue("1", forHTTPHeaderField: "X-Probe") }
        if let uploadMbps { r.setValue(String(format: "%.1f", uploadMbps), forHTTPHeaderField: "X-Upload-Mbps") }
        r.timeoutInterval = 300
        let (d, resp) = try await session.upload(for: r, fromFile: file)
        try check(d, resp)
        return try? JSONDecoder().decode(SegmentUploadReply.self, from: d)
    }

    func quality(sessionID: String) async throws -> QualityRecommendation {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/quality"))
        try check(d, r)
        return try JSONDecoder().decode(QualityRecommendation.self, from: d)
    }

    /// Court setup done on the iPad.
    func putCalibration(sessionID: String, _ calibration: CourtCalibration) async throws {
        var r = try request("/api/sessions/\(sessionID)/calibration", method: "PUT")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(calibration)
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
    }

    // MARK: learning the court (review + shared court setups)

    struct ReviewNext: Decodable {
        let item: String?
        let done: Int
        let total: Int
        var credit: String? = nil
    }

    func reviewNext() async throws -> ReviewNext {
        let (d, resp) = try await session.data(for: try request("/api/review/next"))
        try check(d, resp)
        return try JSONDecoder().decode(ReviewNext.self, from: d)
    }

    func reviewImage(_ item: String) async throws -> Data {
        let (d, resp) = try await session.data(for: try request("/api/review/\(item).jpg"))
        try check(d, resp)
        return d
    }

    func reviewAnswer(_ item: String, answer: String) async throws {
        var r = try request("/api/review/\(item)", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["answer": answer])
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
    }

    /// A finished court setup and its picture, to train the court finder (only with the setting on).
    func sendCourtLabel(jpeg: Data, calibration: CourtCalibration, how: String) async throws {
        var r = try request("/api/labels", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let cal = try JSONSerialization.jsonObject(with: JSONEncoder().encode(calibration))
        r.httpBody = try JSONSerialization.data(withJSONObject: ["jpeg": jpeg.base64EncodedString(),
                                                                 "calibration": cal, "how": how])
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
    }

    /// Automatic court setup: send a camera still, get the court lines and hoops back.
    func autoSetup(jpeg: Data, court: String, hfov: Double?) async throws -> AutoSetupReply {
        var path = "/api/autocal?court=\(court)"
        if let hfov { path += "&hfov=\(hfov)" }
        var r = try request(path, method: "POST")
        r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 90
        let (d, resp) = try await session.upload(for: r, from: jpeg)
        if (resp as? HTTPURLResponse)?.statusCode == 404 {
            throw ServerError.badStatus(404, "Automatic court setup isn't available right now. Tap Set up court to mark it yourself.")
        }
        try check(d, resp)
        return try JSONDecoder().decode(AutoSetupReply.self, from: d)
    }

    /// Automatic court setup for a game, from a still of its video. Saves the setup when sure;
    /// otherwise the reply carries a best guess to confirm or adjust.
    func courtGuess(sessionID: String) async throws -> AutoSetupReply {
        var r = try request("/api/sessions/\(sessionID)/autocal?apply=1", method: "POST")
        r.timeoutInterval = 90
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
        return try JSONDecoder().decode(AutoSetupReply.self, from: d)
    }

    /// On-device mode: what this iPhone/iPad detected, instead of video.
    func postDetections(sessionID: String, body: Data) async throws {
        var r = try request("/api/sessions/\(sessionID)/detections", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (d, resp) = try await session.upload(for: r, from: body)
        try check(d, resp)
    }

    // MARK: accounts (SCOPED Cloud)

    struct AuthReply: Decodable {
        struct User: Decodable { let id: String; let name: String?; let email: String?; let plan: String? }
        let token: String
        let user: User
    }

    struct MeReply: Decodable {
        struct User: Decodable { let id: String; let name: String?; let email: String?; let plan: String? }
        let user: User
        let plan: String
        let max_tier: String
        let seconds_used_this_month: Double?
        let seconds_allowed_per_month: Double?
    }

    func signInWithApple(identityToken: String, name: String?) async throws -> AuthReply {
        var r = try request("/api/auth/apple", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["identity_token": identityToken, "device": UIDevice.current.model]
        if let name, !name.isEmpty { body["name"] = name }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: r)
        try check(d, resp)
        return try JSONDecoder().decode(AuthReply.self, from: d)
    }

    func me() async throws -> MeReply {
        let (d, r) = try await session.data(for: try request("/api/me"))
        try check(d, r)
        return try JSONDecoder().decode(MeReply.self, from: d)
    }

    func deleteAccount() async throws {
        let (d, r) = try await session.data(for: try request("/api/me", method: "DELETE"))
        try check(d, r)
    }

    func live(sessionID: String) async throws -> LiveResponse {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/live"))
        try check(d, r)
        return try JSONDecoder().decode(LiveResponse.self, from: d)
    }
}
