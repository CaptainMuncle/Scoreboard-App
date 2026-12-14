import CoreGraphics
import Foundation

// The automatic coach review (server: review.py) and the court -> picture mapping used to
// draw on the real film (server: projection.py). Court points are in feet, like the replay.

/// 3 things a team (or player) did well and up to 5 to fix, each with the clips that prove it.
nonisolated struct CoachReview: Decodable, Sendable {
    let team: Int
    let playerKey: Int?
    let headline: String
    let strengths: [ReviewItem]
    let fixes: [ReviewItem]

    enum CodingKeys: String, CodingKey {
        case team, headline, strengths, fixes
        case playerKey = "player_key"
    }

    var items: [ReviewItem] { strengths + fixes }
    var isEmpty: Bool { strengths.isEmpty && fixes.isEmpty }
}

nonisolated struct ReviewItem: Decodable, Sendable, Identifiable {
    let id: String
    /// "strength" or "fix".
    let kind: String
    let topic: String
    let title: String
    /// What happened, with the numbers.
    let why: String
    /// What to keep doing, or what to do instead.
    let teach: String
    let stat: ReviewStat
    let clips: [ReviewClip]
    let draw: [ReviewDraw]

    var isStrength: Bool { kind == "strength" }
}

nonisolated struct ReviewStat: Decodable, Sendable {
    let label: String
    let value: String
}

nonisolated struct ReviewClip: Decodable, Sendable, Hashable {
    /// Game time the clip starts and ends, and the moment that matters.
    let t0: Double
    let t1: Double
    let t: Double
    let playerKey: Int?
    let otherKey: Int?
    let event: String?
    let note: String?

    enum CodingKeys: String, CodingKey {
        case t0, t1, t, event, note
        case playerKey = "player_key"
        case otherKey = "other_key"
    }
}

/// A ring or an arrow on the floor: "good" = do this, "fix" = this was wrong, "them" = the other player.
nonisolated struct ReviewDraw: Decodable, Sendable, Hashable {
    let t: Double
    let type: String
    let from: [Double]
    let to: [Double]?
    let style: String
    let label: String?
    let playerKey: Int?

    enum CodingKeys: String, CodingKey {
        case t, type, from, to, style, label
        case playerKey = "player_key"
    }
}

/// Where a court point is in the film picture, moment by moment.
nonisolated struct FilmProjection: Decodable, Sendable {
    let imageSize: [Double]
    let courtToImage: [Double]
    let moving: Bool
    let t: [Double]
    let h: [[Double]]

    enum CodingKeys: String, CodingKey {
        case moving, t, h
        case imageSize = "image_size"
        case courtToImage = "court_to_image"
    }

    var size: CGSize { CGSize(width: imageSize.first ?? 1920, height: imageSize.count > 1 ? imageSize[1] : 1080) }

    /// The 3×3 matrix (row-major) for game time `time`.
    func matrix(at time: Double) -> [Double] {
        guard moving, !t.isEmpty else { return courtToImage }
        var lo = 0, hi = t.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if t[mid] < time { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(t[lo - 1] - time) < abs(t[lo] - time) { lo -= 1 }
        return h[lo].count == 9 ? h[lo] : courtToImage
    }

    /// Picture pixel of court point (x, y), or nil if it's behind the camera.
    static func apply(_ m: [Double], _ x: Double, _ y: Double) -> CGPoint? {
        let w = m[6] * x + m[7] * y + m[8]
        guard w > 1e-6 else { return nil }
        return CGPoint(x: (m[0] * x + m[1] * y + m[2]) / w, y: (m[3] * x + m[4] * y + m[5]) / w)
    }

    static func demo() -> FilmProjection? {
        guard let url = Bundle.main.url(forResource: "DemoProjection", withExtension: "json"),
              let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FilmProjection.self, from: d)
    }
}

extension ServerClient {
    func projection(sessionID: String) async throws -> FilmProjection {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/projection"))
        try checkStatus(d, r)
        return try JSONDecoder().decode(FilmProjection.self, from: d)
    }

    /// The review for your team (team 0), the other team (1) or one player.
    func review(sessionID: String, team: Int = 0, player: Int? = nil) async throws -> CoachReview {
        var path = "/api/sessions/\(sessionID)/review?team=\(team)"
        if let player { path += "&player=\(player)" }
        let (d, r) = try await session.data(for: try request(path))
        try checkStatus(d, r)
        return try JSONDecoder().decode(CoachReview.self, from: d)
    }

    /// One exact piece of film (game time t0..t1) as a single MP4; plays from 0 = t0.
    func clipURL(sessionID: String, t0: Double, t1: Double) -> URL? {
        guard let base = settings.baseURL else { return nil }
        var c = URLComponents(url: base.appendingPathComponent("api/sessions/\(sessionID)/clip.mp4"),
                              resolvingAgainstBaseURL: false)
        var q = [URLQueryItem(name: "t0", value: String(format: "%.2f", t0)),
                 URLQueryItem(name: "t1", value: String(format: "%.2f", t1))]
        if !settings.cloudToken.isEmpty { q.append(URLQueryItem(name: "token", value: settings.cloudToken)) }
        c?.queryItems = q
        return c?.url
    }
}
