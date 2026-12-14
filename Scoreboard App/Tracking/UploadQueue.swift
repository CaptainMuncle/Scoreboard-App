import Combine
import Foundation

/// A segment waiting to go to SCOPED Cloud. Persisted so nothing is lost if the
/// Wi-Fi drops or the app restarts -- uploads resume and the server re-orders them.
struct PendingUpload: Codable, Identifiable, Equatable {
    var id: String { "\(sessionID)-\(index)" }
    /// "offline-…" while the game was started with no server; swapped for the real id later.
    var sessionID: String
    let index: Int
    let startTime: Double
    let fileName: String
    var attempts: Int = 0
    var tier: String? = nil
    var probe: Bool? = nil
    /// "video" (default) or "detections" (on-device tracking data, JSON).
    var kind: String? = nil

    var isOffline: Bool { sessionID.hasPrefix("offline-") }
}

@MainActor
final class UploadQueue: ObservableObject {
    @Published private(set) var pending: [PendingUpload] = []
    @Published private(set) var uploadedCount = 0
    @Published private(set) var lastError: String?
    @Published private(set) var isUploading = false

    private let client: ServerClient
    private let settings: AppSettings
    private let store: URL
    let folder: URL
    private var worker: Task<Void, Never>?
    /// After each successful upload: the item, bytes sent, seconds it took, and the server's
    /// quality advice (auto quality listens to this).
    var onUploaded: ((PendingUpload, Int64, Double, QualityRecommendation?) -> Void)?
    /// Smoothed upload speed, sent to the server too.
    @Published private(set) var uploadMbps: Double?

    init(client: ServerClient, settings: AppSettings) {
        self.client = client
        self.settings = settings
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent("Segments", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = docs.appendingPathComponent("pending_uploads.json")
        if let d = try? Data(contentsOf: store), let p = try? JSONDecoder().decode([PendingUpload].self, from: d) {
            pending = p.filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.fileName).path) }
        }
        start()
    }

    var pendingSeconds: Double { Double(pending.count) * settings.segmentSeconds }

    func enqueue(_ item: PendingUpload) {
        pending.append(item)
        save()
        start()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(pending) { try? d.write(to: store, options: .atomic) }
    }

    func start() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.run()
        }
    }

    /// A game started offline now has a real id on the server.
    func reassign(from offlineID: String, to sessionID: String) {
        for i in pending.indices where pending[i].sessionID == offlineID { pending[i].sessionID = sessionID }
        save()
        start()
    }

    private func run() async {
        defer { worker = nil; isUploading = false }
        while let item = pending.first(where: { !$0.isOffline }) {
            guard settings.hasServer else { return }
            isUploading = true
            let url = folder.appendingPathComponent(item.fileName)
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            let started = Date()
            do {
                var advice: QualityRecommendation?
                if item.kind == "detections" {
                    try await client.postDetections(sessionID: item.sessionID, body: Data(contentsOf: url))
                } else {
                    advice = try await client.uploadSegment(sessionID: item.sessionID, index: item.index,
                                                            startTime: item.startTime, file: url,
                                                            tier: item.tier, probe: item.probe ?? false,
                                                            uploadMbps: uploadMbps)?.quality
                }
                let secs = Date().timeIntervalSince(started)
                if item.kind != "detections", secs > 0.05, bytes > 0 {
                    let mbps = Double(bytes) * 8 / secs / 1_000_000
                    uploadMbps = uploadMbps.map { 0.6 * $0 + 0.4 * mbps } ?? mbps
                }
                pending.removeAll { $0.id == item.id }
                uploadedCount += 1
                lastError = nil
                save()
                onUploaded?(item, bytes, secs, advice)
                if !settings.keepLocalCopies { try? FileManager.default.removeItem(at: url) }
            } catch {
                lastError = error.localizedDescription
                if let i = pending.firstIndex(where: { $0.id == item.id }) {
                    pending[i].attempts += 1
                    save()
                }
                // out of tracking time (402): stop retrying until the user does something
                if let se = error as? ServerError, case .badStatus(402, _) = se { return }
                // back off, then keep trying (the recording keeps going meanwhile)
                let attempts = pending.first(where: { $0.id == item.id })?.attempts ?? 1
                let wait = min(30.0, 2.0 * Double(min(attempts, 15)))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// The app is going to the background: give every waiting piece to iOS's background
    /// uploads, which keep sending while the app is closed. (The piece being sent right now
    /// finishes here, or is sent again when the app opens.)
    func handOffToBackground() {
        guard settings.hasServer else { return }
        let sending = isUploading ? pending.first(where: { !$0.isOffline })?.id : nil
        var handed: [String] = []
        for item in pending where !item.isOffline && item.id != sending {
            let url = folder.appendingPathComponent(item.fileName)
            let copy: URL
            if settings.keepLocalCopies {
                copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
                guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { continue }
            } else {
                copy = url
            }
            do {
                try BackgroundUploads.shared.send(file: copy, sessionID: item.sessionID, index: item.index,
                                                  startTime: item.startTime, kind: item.kind ?? "video", tier: item.tier)
                handed.append(item.id)
            } catch {
                continue
            }
        }
        guard !handed.isEmpty else { return }
        pending.removeAll { handed.contains($0.id) }
        uploadedCount += handed.count
        save()
    }

    func clearAll() {
        for p in pending { try? FileManager.default.removeItem(at: folder.appendingPathComponent(p.fileName)) }
        pending.removeAll()
        save()
    }
}
