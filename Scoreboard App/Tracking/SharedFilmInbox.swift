import Foundation

/// Videos shared to SCOPED from other apps (Photos, Files, screen recordings, AirDropped
/// Hudl/Veo/NFHS downloads). The share extension saves each one with its game details in the
/// App Group folder; here the app picks them up and imports them like a video picked in the app
/// (shrink to 720p, 1-minute pieces, background upload). Same format as SendToScoped/SharedInbox.
@MainActor
enum SharedFilmInbox {
    static let group = "group.com.scoped.myapp"

    struct Item: Codable {
        let file: String
        let name: String
        let home: String
        let away: String
        let cameraMoves: Bool
    }

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    static var hasWaiting: Bool {
        guard let folder else { return false }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.contains { $0.hasSuffix(".json") }
    }

    /// Starts importing every waiting video. Needs a sign-in; without one they wait.
    static func take(library: GamesLibrary, client: ServerClient, signedIn: Bool) {
        guard signedIn, let folder else { return }
        let fm = FileManager.default
        let notes = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        for note in notes {
            guard let data = try? Data(contentsOf: note), let item = try? JSONDecoder().decode(Item.self, from: data) else {
                try? fm.removeItem(at: note)
                continue
            }
            let shared = folder.appendingPathComponent(item.file)
            // Move it into the app's own space first; the library owns (and deletes) it from here.
            let mine = fm.temporaryDirectory.appendingPathComponent(item.file)
            try? fm.removeItem(at: mine)
            do { try fm.moveItem(at: shared, to: mine) } catch {
                try? fm.removeItem(at: note)
                continue
            }
            try? fm.removeItem(at: note)
            Task {
                await library.importFile(mine, name: item.name, home: item.home, away: item.away,
                                         copyCalibrationFrom: nil, movingCamera: item.cameraMoves, client: client)
            }
        }
        // Videos whose details never got saved (the share was cancelled mid-copy): clear them after a day.
        for f in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where f.pathExtension != "json" {
            let made = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            let hasNote = fm.fileExists(atPath: f.path + ".json")
            if !hasNote, made < Date().addingTimeInterval(-86_400) { try? fm.removeItem(at: f) }
        }
    }
}
