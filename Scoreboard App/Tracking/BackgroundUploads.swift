import Foundation
import Observation

/// Sends video pieces to SCOPED Cloud with an iOS *background* upload session, so they keep
/// going when the app is closed or the phone is locked (iOS does the sending, and wakes the
/// app briefly when each piece is done). Up to 3 pieces go up at once.
///
/// Used for imported film (all of it) and for live-game pieces still waiting when you leave
/// the app. Each piece says "X-Ordered", so SCOPED Cloud tracks them in order even when a
/// later piece lands first.
nonisolated final class BackgroundUploads: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = BackgroundUploads()
    static let identifier = "com.scoped.myapp.uploads"

    struct Item: Codable, Sendable {
        var id: String { "\(sessionID)-\(kind)-\(index)" }
        let sessionID: String
        let index: Int
        let startTime: Double
        let fileName: String
        /// "video" or "detections" (on-device tracking data, JSON).
        var kind: String = "video"
        /// The last piece of imported film: SCOPED Cloud knows the game is complete.
        var last: Bool = false
        var tier: String? = nil
        var bytes: Int64 = 0
        var attempts: Int = 0
        /// Waiting for the person (signed out, or out of tracking time); tried again on next open.
        var paused: Bool = false
    }

    /// Folder the pieces wait in (outside Documents so they don't show in Files).
    let folder: URL
    private let store: URL
    private let lock = NSLock()
    private var items: [String: Item] = [:]
    private var replies: [Int: Data] = [:]
    private var sent: [Int: Int64] = [:]          // task id -> bytes sent so far
    private var lastStatusPush = Date.distantPast
    /// iOS's "you can sleep again" call, kept while the app was woken for upload events.
    private var finishEvents: (() -> Void)?

    private var session: URLSession!

    private override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = support.appendingPathComponent("Uploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = folder.appendingPathComponent("queue.json")
        super.init()
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        cfg.isDiscretionary = false           // send now, not "when convenient"
        cfg.sessionSendsLaunchEvents = true
        cfg.httpMaximumConnectionsPerHost = 3
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: q)
        if let d = try? Data(contentsOf: store), let list = try? JSONDecoder().decode([Item].self, from: d) {
            for i in list where FileManager.default.fileExists(atPath: folder.appendingPathComponent(i.fileName).path) {
                items[i.id] = i
            }
        }
        pushStatus(force: true)
    }

    // MARK: Sending

    /// Hands a finished piece to iOS to send. The file is moved into the uploads folder.
    func send(file: URL, sessionID: String, index: Int, startTime: Double,
              kind: String = "video", last: Bool = false, tier: String? = nil) throws {
        let name = "\(sessionID)-\(kind)-\(index).\(file.pathExtension.isEmpty ? "mp4" : file.pathExtension)"
        let dest = folder.appendingPathComponent(name)
        if file.standardizedFileURL != dest.standardizedFileURL {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: file, to: dest)
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? 0
        let item = Item(sessionID: sessionID, index: index, startTime: startTime, fileName: name,
                        kind: kind, last: last, tier: tier, bytes: bytes)
        lock.withLock {
            items[item.id] = item
            saveLocked()
        }
        start(item)
        pushStatus(force: true)
    }

    /// Call when the app opens: reconnects to iOS's uploads and restarts any that stopped
    /// (including ones paused for sign-in or tracking time).
    func resume() {
        session.getAllTasks { [weak self] tasks in
            guard let self else { return }
            let running = Set(tasks.compactMap(\.taskDescription))
            let toStart: [Item] = self.lock.withLock {
                for (id, var i) in self.items where i.paused {
                    i.paused = false
                    self.items[id] = i
                }
                self.saveLocked()
                return self.items.values.filter { !running.contains($0.id) }.sorted { $0.index < $1.index }
            }
            for item in toStart { self.start(item) }
            self.pushStatus(force: true)
        }
    }

    /// Called by the app delegate when iOS wakes the app for upload events.
    func handleEvents(_ completion: @escaping () -> Void) {
        lock.withLock { finishEvents = completion }
        _ = session                                  // reconnect so the events are delivered
    }

    /// Stops and forgets every piece of one game (it was deleted).
    func cancel(sessionID: String) {
        session.getAllTasks { tasks in
            tasks.filter { $0.taskDescription?.hasPrefix(sessionID + "-") == true }.forEach { $0.cancel() }
        }
        lock.withLock {
            for (id, i) in items where i.sessionID == sessionID {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(i.fileName))
                items[id] = nil
            }
            saveLocked()
        }
        pushStatus(force: true)
    }

    private func start(_ item: Item, after delay: TimeInterval = 0) {
        let base = AppSettings.cloudAddress
        let path = item.kind == "detections"
            ? "/api/sessions/\(item.sessionID)/detections"
            : "/api/sessions/\(item.sessionID)/segments/\(item.index)"
        guard let url = URL(string: base + path) else { return }
        var r = URLRequest(url: url)
        r.httpMethod = item.kind == "detections" ? "POST" : "PUT"
        if let token = Keychain.get("cloudToken"), !token.isEmpty {
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        r.setValue(item.kind == "detections" ? "application/json" : "video/mp4", forHTTPHeaderField: "Content-Type")
        r.setValue(String(format: "%.3f", item.startTime), forHTTPHeaderField: "X-Start-Time")
        r.setValue("1", forHTTPHeaderField: "X-Ordered")
        if item.last { r.setValue("1", forHTTPHeaderField: "X-Last") }
        if let tier = item.tier { r.setValue(tier, forHTTPHeaderField: "X-Tier") }
        let task = session.uploadTask(with: r, fromFile: folder.appendingPathComponent(item.fileName))
        task.taskDescription = item.id
        task.countOfBytesClientExpectsToSend = item.bytes + 1024
        task.countOfBytesClientExpectsToReceive = 4096
        if delay > 0 { task.earliestBeginDate = Date().addingTimeInterval(delay) }
        task.resume()
    }

    private func saveLocked() {
        if let d = try? JSONEncoder().encode(Array(items.values)) { try? d.write(to: store, options: .atomic) }
    }

    // MARK: URLSession delegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { replies[dataTask.taskIdentifier, default: Data()].append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        lock.withLock { sent[task.taskIdentifier] = totalBytesSent }
        pushStatus()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        var retry: (Item, TimeInterval)?
        var problem: String?
        lock.withLock {
            let reply = replies.removeValue(forKey: task.taskIdentifier) ?? Data()
            sent[task.taskIdentifier] = nil
            guard var item = items[id] else { return }
            if (error as? URLError)?.code == .cancelled { return }
            if error == nil, (200..<300).contains(code) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(item.fileName))
                items[id] = nil
                problem = nil
            } else if [400, 404, 410].contains(code) {
                // the game is gone or the file is bad: trying again won't help
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(item.fileName))
                items[id] = nil
                problem = Self.detail(reply) ?? "A piece of video couldn't be used and was skipped."
            } else if [401, 402, 403].contains(code) {
                item.paused = true            // needs sign-in or next month's tracking time
                items[id] = item
                problem = code == 402
                    ? (Self.detail(reply) ?? "Out of tracking time this month.")
                    : "Sign in again in Settings to finish sending your video."
            } else {
                item.attempts += 1
                items[id] = item
                retry = (item, min(120, pow(2, Double(min(item.attempts, 7)))))
            }
            saveLocked()
        }
        if let (item, delay) = retry { start(item, after: delay) }
        pushStatus(force: true, problem: problem)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let done = lock.withLock { () -> (() -> Void)? in
            defer { finishEvents = nil }
            return finishEvents
        }
        DispatchQueue.main.async { done?() }
    }

    private static func detail(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String
    }

    // MARK: Status for the screen

    private func pushStatus(force: Bool = false, problem: String? = nil) {
        let snapshot: [String: UploadStatus.Game]? = lock.withLock {
            guard force || Date().timeIntervalSince(lastStatusPush) > 0.5 else { return nil }
            lastStatusPush = Date()
            var games: [String: UploadStatus.Game] = [:]
            for i in items.values {
                var g = games[i.sessionID] ?? UploadStatus.Game()
                g.piecesLeft += 1
                g.bytesLeft += i.bytes
                g.paused = g.paused || i.paused
                games[i.sessionID] = g
            }
            return games
        }
        // bytes sent so far on running pieces don't map to a game cheaply; count them as a total
        let inFlight = lock.withLock { sent.values.reduce(0, +) }
        guard let snapshot else { return }
        Task { @MainActor in
            UploadStatus.shared.update(snapshot, inFlightBytes: inFlight, problem: problem)
        }
    }
}

/// What the Games screen shows about background uploads.
@MainActor @Observable
final class UploadStatus {
    static let shared = UploadStatus()

    nonisolated struct Game: Sendable {
        var piecesLeft = 0
        var bytesLeft: Int64 = 0
        var paused = false
    }

    private(set) var games: [String: Game] = [:]
    /// Bytes each game had waiting when it was first seen, for a percentage.
    private var startBytes: [String: Int64] = [:]
    private var inFlightBytes: Int64 = 0
    private(set) var problem: String?

    func update(_ games: [String: Game], inFlightBytes: Int64, problem: String?) {
        for (sid, g) in games where startBytes[sid] == nil || g.bytesLeft > startBytes[sid]! {
            startBytes[sid] = g.bytesLeft
        }
        for sid in startBytes.keys where games[sid] == nil { startBytes[sid] = nil }
        self.games = games
        self.inFlightBytes = inFlightBytes
        if let problem { self.problem = problem }
    }

    /// Notes that a game's film is about to be added, so the percentage counts all of it.
    func expect(sessionID: String, bytes: Int64) {
        startBytes[sessionID, default: 0] += bytes
    }

    func isSending(_ sessionID: String) -> Bool { games[sessionID] != nil }

    /// "Sending · 40% · 3 pieces left", or nil when nothing is waiting for this game.
    func text(for sessionID: String) -> String? {
        guard let g = games[sessionID] else { return nil }
        if g.paused { return problem ?? "Sending paused. Open Settings to sign in." }
        let total = Double(max(startBytes[sessionID] ?? g.bytesLeft, 1))
        let done = max(0, total - Double(g.bytesLeft) + Double(games.count == 1 ? inFlightBytes : 0))
        let pct = Int((min(1, done / total) * 100).rounded())
        let pieces = g.piecesLeft == 1 ? "1 piece left" : "\(g.piecesLeft) pieces left"
        return "Sending to SCOPED Cloud · \(pct)% · \(pieces)"
    }

    func clearProblem() { problem = nil }
}
