import Foundation
import Observation
import UIKit

/// A game you can open: the bundled demo, one on SCOPED Cloud, or one tracked on this device.
enum GameSource: Hashable, Identifiable {
    case demo
    case server(id: String, name: String)
    /// Tracked and analysed on this iPad.
    case local(id: String, name: String)

    var id: String {
        switch self {
        case .demo: "demo"
        case .server(let id, _): id
        case .local(let id, _): id
        }
    }

    var name: String {
        switch self {
        case .demo: "Demo game"
        case .server(_, let name): name
        case .local(_, let name): name
        }
    }
}

/// Finds the video for any moment of a game, which is stored as back-to-back pieces.
struct VideoLocator {
    var segments: [SegmentInfo]
    var url: (Int) -> URL?

    /// The piece of video that contains `t`, and how far into that piece it is.
    func locate(_ t: Double) -> (url: URL, offset: Double)? {
        let seg = segments.last { $0.t0 <= t } ?? segments.first
        guard let seg, let u = url(seg.index) else { return nil }
        return (u, max(0, t - seg.t0))
    }

    static let demo = VideoLocator(segments: [SegmentInfo(index: 0, t0: 0, duration: 108.1)]) { _ in
        Bundle.main.url(forResource: "DemoGame", withExtension: "mp4")
    }

    static func demoReport() throws -> GameReport {
        guard let url = Bundle.main.url(forResource: "DemoReport", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(GameReport.self, from: Data(contentsOf: url))
    }
}

/// Film being sent to SCOPED Cloud. Lives in the library so it keeps going after the
/// import sheet closes, and shows as a row on the Games screen.
@Observable
final class ImportJob: Identifiable {
    enum Phase: Equatable {
        case preparing
        /// Shrinking piece `done` of `count` on this phone (earlier pieces are already sending).
        case shrinking(done: Int, count: Int)
        case uploading(Double)
        case linkSent
        case done(sessionID: String)
        /// Stopped because the app was closed; carries on when it's opened again.
        case paused(done: Int, count: Int)
        case failed(String)
    }

    let id = UUID()
    let name: String
    var phase: Phase = .preparing
    /// The game on SCOPED Cloud, once it's made.
    var sessionID: String?
    /// How many pieces the film is cut into, and how many are ready (for the film strip).
    var pieceCount: Int?
    var prepared = 0
    var pieceLength: Double?

    init(name: String) { self.name = name }

    @MainActor var statusText: String {
        switch phase {
        case .preparing: return "Getting the video ready…"
        case .shrinking(let done, let count):
            let sending = sessionID.flatMap { UploadStatus.shared.isSending($0) ? " · sending as it goes" : nil } ?? ""
            return "Getting the video ready · part \(done + 1) of \(count)\(sending)"
        case .uploading(let p): return "Sending to SCOPED Cloud · \(Int(p * 100))%"
        case .linkSent: return "SCOPED Cloud is downloading it…"
        case .done(let sid): return UploadStatus.shared.text(for: sid) ?? "Sent. Tracking starts once the court is set up."
        case .paused(let done, let count): return "Paused at part \(done + 1) of \(count). Keep the app open to finish getting it ready."
        case .failed(let m): return m
        }
    }
}

/// The Games screen's data: every game on SCOPED Cloud plus film being imported.
@Observable
final class GamesLibrary {
    private(set) var sessions: [SessionSummary] = []
    private(set) var loading = false
    private(set) var loadError: String?
    var imports: [ImportJob] = []
    /// Games whose stats were built on this iPad.
    private(set) var localGames: [LocalGameSummary] = LocalGameStore.list()

    func refreshLocal() { localGames = LocalGameStore.list() }

    func deleteLocal(_ id: String) {
        LocalGameStore.delete(id)
        localGames.removeAll { $0.id == id }
    }

    /// True while any game is still being processed, so the list keeps refreshing.
    var anyBusy: Bool {
        sessions.contains { ["processing", "analyzing", "downloading", "live", "waiting_for_segment"].contains($0.state ?? "") }
            || imports.contains {
                switch $0.phase {
                case .preparing, .shrinking, .uploading: true
                case .done(let sid): UploadStatus.shared.isSending(sid)
                default: false
                }
            }
    }

    func refresh(_ client: ServerClient, hasServer: Bool) async {
        refreshLocal()
        guard hasServer else {
            sessions = []
            loadError = nil
            return
        }
        loading = true
        defer { loading = false }
        do {
            let list: [SessionSummary]
            do {
                list = try await client.sessions()
            } catch {
                // SCOPED Cloud may have been asleep: one more try once it's awake
                try await client.connect()
                list = try await client.sessions()
            }
            sessions = list.sorted { ($0.created ?? 0) > ($1.created ?? 0) }
            loadError = nil
            // film that's fully sent now shows as its game row
            imports.removeAll {
                if case .done(let sid) = $0.phase { !UploadStatus.shared.isSending(sid) } else { false }
            }
        } catch {
            loadError = AccountManager.plain(error)
        }
    }

    func delete(_ id: String, client: ServerClient) async {
        BackgroundUploads.shared.cancel(sessionID: id)
        FilmPrepStore.remove(sessionID: id)
        try? await client.deleteSession(id)
        sessions.removeAll { $0.id == id }
    }

    /// Creates a game on SCOPED Cloud and sends a video file to it: shrunk to 720p/30 fps in
    /// 1-minute pieces, each handed to iOS background uploads as soon as it's ready, so
    /// SCOPED Cloud starts tracking while the rest is still being prepared and sent.
    func importFile(_ file: URL, name: String, home: String, away: String,
                    copyCalibrationFrom: String?, movingCamera: Bool = false, client: ServerClient) async {
        let job = ImportJob(name: name)
        imports.insert(job, at: 0)
        do {
            let s = try await client.createFilmSession(name: name, homeName: home, awayName: away,
                                                       copyCalibrationFrom: copyCalibrationFrom, movingCamera: movingCamera)
            job.sessionID = s.id
            let duration = try await FilmPrep.duration(of: file)
            let prep = try FilmPrepStore.add(file: file, sessionID: s.id, name: name,
                                             count: FilmPrep.pieceCount(duration: duration))
            await refresh(client, hasServer: true)
            await runPrep(prep, job: job, client: client)
        } catch {
            try? FileManager.default.removeItem(at: file)
            job.phase = .failed("Couldn't send it. " + AccountManager.plain(error))
        }
    }

    /// Film whose pieces were still being prepared when the app was closed: carry on.
    func resumePrep(client: ServerClient) {
        for prep in FilmPrepStore.all() where !preparing.contains(prep.sessionID) {
            let job = imports.first { $0.sessionID == prep.sessionID } ?? {
                let j = ImportJob(name: prep.name)
                j.sessionID = prep.sessionID
                imports.insert(j, at: 0)
                return j
            }()
            Task { await runPrep(prep, job: job, client: client) }
        }
    }

    /// Games whose pieces are being prepared right now (so a resume doesn't start a second run).
    private var preparing: Set<String> = []

    private func runPrep(_ start: FilmPrepStore.Prep, job: ImportJob, client: ServerClient) async {
        guard !preparing.contains(start.sessionID) else { return }
        preparing.insert(start.sessionID)
        defer { preparing.remove(start.sessionID) }
        var prep = start
        // a little extra time to finish the piece in hand if the app is closed mid-piece
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Prepare film")
        defer { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) } }
        job.pieceCount = prep.count
        job.pieceLength = prep.pieceLength
        while prep.next < prep.count {
            job.prepared = prep.next
            job.phase = .shrinking(done: prep.next, count: prep.count)
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(prep.sessionID)-\(prep.next).mp4")
            do {
                _ = try await FilmPrep.writePiece(from: prep.sourceURL, index: prep.next, to: out, pieceLength: prep.pieceLength)
                try BackgroundUploads.shared.send(file: out, sessionID: prep.sessionID, index: prep.next,
                                                  startTime: Double(prep.next) * prep.pieceLength,
                                                  last: prep.next == prep.count - 1)
                prep.next += 1
                FilmPrepStore.save(prep)
            } catch {
                try? FileManager.default.removeItem(at: out)
                if UIApplication.shared.applicationState != .active {
                    // iOS stops video encoding in the background; pick up here when the app opens
                    job.phase = .paused(done: prep.next, count: prep.count)
                    return
                }
                job.phase = .failed("Couldn't get the video ready. " + AccountManager.plain(error))
                FilmPrepStore.remove(sessionID: prep.sessionID)
                return
            }
        }
        FilmPrepStore.remove(sessionID: prep.sessionID)
        job.prepared = prep.count
        job.phase = .done(sessionID: prep.sessionID)
    }

    /// Creates a game and asks SCOPED Cloud to fetch the video from a link.
    func importLink(_ link: String, name: String, home: String, away: String,
                    copyCalibrationFrom: String?, movingCamera: Bool = false, client: ServerClient) async {
        let job = ImportJob(name: name)
        imports.insert(job, at: 0)
        do {
            let s = try await client.createFilmSession(name: name, homeName: home, awayName: away,
                                                       copyCalibrationFrom: copyCalibrationFrom, movingCamera: movingCamera)
            try await client.importLink(sessionID: s.id, url: link)
            job.phase = .linkSent
            await refresh(client, hasServer: true)
            imports.removeAll { $0.id == job.id }
        } catch {
            job.phase = .failed(AccountManager.plain(error))
        }
    }

    func dismissImport(_ job: ImportJob) {
        imports.removeAll { $0.id == job.id }
    }
}

extension SessionSummary {
    /// Plain-words status for the games list.
    var statusText: String {
        if let error, !error.isEmpty, state == "error" { return error }
        switch state ?? "" {
        case "downloading": return "Downloading the video…"
        case "live": return "Recording live"
        case "waiting_for_calibration": return "Needs court setup"
        case "processing", "waiting_for_segment":
            let p = Int(((progress ?? 0) * 100).rounded())
            return p > 0 ? "Analyzing · \(p)%" : "Analyzing…"
        case "analyzing": return "Building stats…"
        default:
            if has_report == true { return "Ready" }
            if (segments_received ?? 0) == 0 { return "No video yet" }
            return calibrated == true ? "Waiting to analyze" : "Needs court setup"
        }
    }

    var needsCourtSetup: Bool {
        calibrated != true && (segments_received ?? 0) > 0
    }

    var createdDate: Date? { created.map { Date(timeIntervalSince1970: $0) } }
}

/// Imported film waiting to be cut into pieces, kept on disk so closing the app doesn't lose it.
enum FilmPrepStore {
    struct Prep: Codable {
        let sessionID: String
        let name: String
        let fileName: String
        let count: Int
        var next: Int = 0
        /// Length of each piece; missing for film started before pieces became 1 minute.
        var pieceSeconds: Double?

        var pieceLength: Double { pieceSeconds ?? FilmPrep.oldPieceSeconds }

        var sourceURL: URL { FilmPrepStore.folder.appendingPathComponent(fileName) }
    }

    static let folder: URL = {
        let f = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FilmPrep", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()

    private static var store: URL { folder.appendingPathComponent("jobs.json") }

    static func all() -> [Prep] {
        guard let d = try? Data(contentsOf: store), let list = try? JSONDecoder().decode([Prep].self, from: d) else { return [] }
        return list.filter { FileManager.default.fileExists(atPath: $0.sourceURL.path) }
    }

    /// Moves the picked file into the app's own folder and remembers the job.
    static func add(file: URL, sessionID: String, name: String, count: Int) throws -> Prep {
        let fileName = "\(sessionID).\(file.pathExtension.isEmpty ? "mov" : file.pathExtension)"
        let dest = folder.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: file, to: dest)
        let prep = Prep(sessionID: sessionID, name: name, fileName: fileName, count: count,
                        pieceSeconds: FilmPrep.pieceSeconds)
        save(prep)
        return prep
    }

    static func save(_ prep: Prep) {
        var list = all().filter { $0.sessionID != prep.sessionID }
        list.append(prep)
        write(list)
    }

    /// Done (or the game was deleted): forget it and delete the original video.
    static func remove(sessionID: String) {
        let list = all()
        for p in list where p.sessionID == sessionID { try? FileManager.default.removeItem(at: p.sourceURL) }
        write(list.filter { $0.sessionID != sessionID })
    }

    private static func write(_ list: [Prep]) {
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: store, options: .atomic) }
    }
}
