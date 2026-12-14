import Foundation

/// Games list, reports, film import and video links.
extension ServerClient {
    func sessions() async throws -> [SessionSummary] {
        let (d, r) = try await session.data(for: try request("/api/sessions"))
        try checkStatus(d, r)
        return try JSONDecoder().decode([SessionSummary].self, from: d)
    }

    func summary(sessionID: String) async throws -> SessionSummary {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)"))
        try checkStatus(d, r)
        return try JSONDecoder().decode(SessionSummary.self, from: d)
    }

    func report(sessionID: String) async throws -> GameReport {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/report"))
        try checkStatus(d, r)
        return try await Task.detached { try JSONDecoder().decode(GameReport.self, from: d) }.value
    }

    func deleteSession(_ sessionID: String) async throws {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)", method: "DELETE"))
        try checkStatus(d, r)
    }

    func renameTeams(sessionID: String, names: [String]) async throws {
        var r = try request("/api/sessions/\(sessionID)", method: "PATCH")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["team_names": names])
        let (d, resp) = try await session.data(for: r)
        try checkStatus(d, resp)
    }

    /// A new game for film you already have (not recorded live).
    func createFilmSession(name: String, homeName: String, awayName: String,
                           copyCalibrationFrom: String?, movingCamera: Bool = false) async throws -> SessionSummary {
        var r = try request("/api/sessions", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "name": name, "court": settings.court, "device": "Imported film",
            "team_names": [homeName, awayName],
            // the server follows a panning / zooming camera (Hudl, Veo, someone filming)
            "camera": ["moving": movingCamera],
        ]
        if let copyCalibrationFrom { body["copy_calibration_from"] = copyCalibrationFrom }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: r)
        try checkStatus(d, resp)
        return try JSONDecoder().decode(SessionSummary.self, from: d)
    }

    /// Sends a whole video file in 50 MB pieces, resuming after a dropped connection.
    /// (Hosting proxies such as RunPod's refuse single uploads over ~100 MB.)
    /// Falls back to one big upload on servers that predate piece uploads.
    func uploadVideo(sessionID: String, file: URL,
                     progress: @escaping @Sendable (Double) -> Void) async throws {
        let statusPath = "/api/sessions/\(sessionID)/upload-chunk"
        let (_, probe) = try await session.data(for: try request(statusPath))
        if (probe as? HTTPURLResponse)?.statusCode == 404 {
            try await uploadVideoWhole(sessionID: sessionID, file: file, progress: progress)
            return
        }
        let total = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        let pieceSize: Int64 = 50 * 1024 * 1024
        let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "video.mp4"
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 600
        cfg.timeoutIntervalForResource = 60 * 60
        let uploader = URLSession(configuration: cfg)
        defer { uploader.finishTasksAndInvalidate() }

        var offset: Int64 = 0
        var failures = 0
        while offset < total {
            let start = offset
            let piece = try await Task.detached { () throws -> Data in
                let h = try FileHandle(forReadingFrom: file)
                defer { try? h.close() }
                try h.seek(toOffset: UInt64(start))
                return try h.read(upToCount: Int(min(pieceSize, total - start))) ?? Data()
            }.value
            guard !piece.isEmpty else { break }
            var r = try request("\(statusPath)?name=\(name)&offset=\(start)&total=\(total)", method: "PUT")
            r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            r.timeoutInterval = 600
            let count = Double(piece.count)
            do {
                let (d, resp) = try await uploader.upload(for: r, from: piece, delegate: UploadProgress { p in
                    progress((Double(start) + p * count) / Double(max(total, 1)))
                })
                try checkStatus(d, resp)
                offset += Int64(piece.count)
                failures = 0
            } catch {
                // plan limit or bad request: stop; anything else: wait, ask where to carry on, retry
                if case ServerError.badStatus(let code, _)? = error as? ServerError, [400, 401, 402, 404].contains(code) { throw error }
                failures += 1
                if failures > 5 { throw error }
                try await Task.sleep(for: .seconds(Double(2 * failures)))
                if let (d, _) = try? await session.data(for: try request(statusPath)),
                   let got = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["received"] as? Int {
                    offset = Int64(got)
                }
            }
        }
    }

    private func uploadVideoWhole(sessionID: String, file: URL,
                                  progress: @escaping @Sendable (Double) -> Void) async throws {
        var r = try request("/api/sessions/\(sessionID)/upload", method: "POST")
        let boundary = "scoped-\(UUID().uuidString)"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 600
        // Build the multipart body on disk so a long game never has to fit in memory.
        let body = try await Task.detached {
            try Self.writeMultipart(file: file, boundary: boundary)
        }.value
        defer { try? FileManager.default.removeItem(at: body) }

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 600
        cfg.timeoutIntervalForResource = 6 * 60 * 60
        let uploader = URLSession(configuration: cfg)
        defer { uploader.finishTasksAndInvalidate() }
        let (d, resp) = try await uploader.upload(for: r, fromFile: body, delegate: UploadProgress(progress))
        try checkStatus(d, resp)
    }

    /// Asks the home computer to fetch a video from a link.
    func importLink(sessionID: String, url: String) async throws {
        var r = try request("/api/sessions/\(sessionID)/import-url", method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["url": url])
        let (d, resp) = try await session.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode == 404 {
            throw ServerError.badStatus(404, "SCOPED Cloud is updating. Try again in a few minutes.")
        }
        try checkStatus(d, resp)
    }

    /// Streamable URL for one stored piece of a game's video.
    func videoURL(sessionID: String, segment: Int) -> URL? {
        guard let base = settings.baseURL else { return nil }
        var c = URLComponents(url: base.appendingPathComponent("api/sessions/\(sessionID)/segments/\(segment)/video"),
                              resolvingAgainstBaseURL: false)
        let tok = settings.cloudToken
        if !tok.isEmpty { c?.queryItems = [URLQueryItem(name: "token", value: tok)] }
        return c?.url
    }

    /// A still from the game's video, for setting up the court in the app.
    func frameJPEG(sessionID: String) async throws -> Data {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/frame.jpg"))
        try checkStatus(d, r)
        return d
    }

    // MARK: helpers

    func checkStatus(_ data: Data, _ resp: URLResponse) throws {
        guard let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) else { return }
        // FastAPI errors look like {"detail": "..."}; show just the message.
        let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String
        throw ServerError.badStatus(h.statusCode, message ?? String(data: data, encoding: .utf8) ?? "")
    }

    nonisolated private static func writeMultipart(file: URL, boundary: String) throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).bin")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let w = try FileHandle(forWritingTo: out)
        defer { try? w.close() }
        let name = file.lastPathComponent.replacingOccurrences(of: "\"", with: "")
        let head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\n"
            + "Content-Type: application/octet-stream\r\n\r\n"
        try w.write(contentsOf: Data(head.utf8))
        let r = try FileHandle(forReadingFrom: file)
        defer { try? r.close() }
        while let chunk = try r.read(upToCount: 4 << 20), !chunk.isEmpty {
            try w.write(contentsOf: chunk)
        }
        try w.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        return out
    }
}

/// Reports upload progress for one request.
nonisolated final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let onProgress: @Sendable (Double) -> Void

    init(_ onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
