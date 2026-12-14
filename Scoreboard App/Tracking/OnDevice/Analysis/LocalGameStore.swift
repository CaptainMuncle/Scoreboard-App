import CoreGraphics
import Foundation

/// A game tracked and analysed entirely on this iPad (no computer, no server).
nonisolated struct LocalGameSummary: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var created: Double
    var durationS: Double
    var homeName: String
    var awayName: String
    var homePts: Int
    var awayPts: Int
    var players: Int

    var createdDate: Date { Date(timeIntervalSince1970: created) }
}

/// Saves on-device games in Documents/LocalGames/<id>/ as summary.json, report.json,
/// gamelog.json and calibration.json (the same files the server keeps, so a game can be
/// sent to a computer later and re-analysed there).
nonisolated enum LocalGameStore {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let f = docs.appendingPathComponent("LocalGames", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    static func dir(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }

    static func list() -> [LocalGameSummary] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return ids.compactMap { id in
            guard let d = try? Data(contentsOf: dir(id).appendingPathComponent("summary.json")) else { return nil }
            return try? JSONDecoder().decode(LocalGameSummary.self, from: d)
        }
        .sorted { $0.created > $1.created }
    }

    static func report(_ id: String) throws -> GameReport {
        try JSONDecoder().decode(GameReport.self, from: Data(contentsOf: dir(id).appendingPathComponent("report.json")))
    }

    static func delete(_ id: String) { try? FileManager.default.removeItem(at: dir(id)) }

    /// Runs the full analysis (call off the main thread) and saves the game. Returns its summary.
    static func analyseAndSave(log: SVGameLog, calib: SVCalibration, name: String,
                               homeName: String, awayName: String) throws -> LocalGameSummary {
        var cfg = SVConfig()
        cfg.teamNames = [homeName, awayName]
        cfg.processFPS = log.fps > 1 ? log.fps : cfg.processFPS     // the rate this device actually managed
        let report = SVReport.run(log: log, calib: calib, cfg: cfg)

        let id = "local-" + String(Int(Date().timeIntervalSince1970)) + "-" + UUID().uuidString.prefix(4).lowercased()
        let d = dir(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try SVReport.data(report).write(to: d.appendingPathComponent("report.json"))
        let enc = JSONEncoder()
        try? enc.encode(log).write(to: d.appendingPathComponent("gamelog.json"))
        try? enc.encode(calib).write(to: d.appendingPathComponent("calibration.json"))

        let ts = report["team_stats"] as? [String: Any] ?? [:]
        func pts(_ t: String) -> Int { ((ts[t] as? [String: Any])?["pts"] as? Int) ?? 0 }
        let meta = report["meta"] as? [String: Any] ?? [:]
        let summary = LocalGameSummary(
            id: id, name: name.isEmpty ? "Game" : name, created: Date().timeIntervalSince1970,
            durationS: meta["duration_s"] as? Double ?? 0, homeName: homeName, awayName: awayName,
            homePts: pts("0"), awayPts: pts("1"),
            players: ((report["players"] as? [[String: Any]]) ?? []).filter { ($0["team"] as? Int).map { $0 < 2 } ?? false }.count)
        try enc.encode(summary).write(to: d.appendingPathComponent("summary.json"))
        return summary
    }
}

extension CourtCalibration {
    /// The analysis's copy of this court setup (same JSON as calibration.json).
    nonisolated var analysisCalibration: SVCalibration? {
        guard ready, let d = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(SVCalibration.self, from: d)
    }
}

extension OnDeviceDetector.Detection {
    /// In court-setup pixels (the detector works on the camera frame, which can be a different size).
    nonisolated func analysisDetection(sx: Double, sy: Double) -> SVDetection {
        var d = SVDetection(x1: Double(rect.minX) * sx, y1: Double(rect.minY) * sy,
                            x2: Double(rect.maxX) * sx, y2: Double(rect.maxY) * sy,
                            conf: Double(confidence), isBall: isBall)
        if let lab { d.feat = SVDetection.feature(lab: lab) }
        if wrists.count == 2 {
            d.wrists = wrists.map { (Double($0.0.x) * sx, Double($0.0.y) * sy, Double($0.1)) }
        }
        return d
    }
}
