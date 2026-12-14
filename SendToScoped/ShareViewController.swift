import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "SCOPED" in the share sheet.
///  • A link (YouTube, Hudl, Vimeo, an MP4…): SCOPED Cloud downloads the game right away. No upload from the phone.
///  • A video file (Photos, Files, a screen recording, an AirDropped Hudl/Veo/NFHS download): it's saved to
///    SCOPED's inbox; the app shrinks it and uploads it in the background the next time it opens.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.loadLink() }
    }
}

@MainActor @Observable
final class ShareModel {
    enum Step: Equatable { case loading, ready, sending, sent, saved, problem(String) }

    private let context: NSExtensionContext?
    var step: Step = .loading
    var link = ""
    /// A shared video file (copied out of the sharing app, since its copy goes away).
    var file: URL?
    var isFile: Bool { file != nil }
    var gameName = ""
    var home = UserDefaults.standard.string(forKey: "home") ?? "Home"
    var away = UserDefaults.standard.string(forKey: "away") ?? "Away"
    var court = UserDefaults.standard.string(forKey: "court") ?? "highschool"
    var cameraMoves = UserDefaults.standard.object(forKey: "cameraMoves") as? Bool ?? true

    var signedIn: Bool { !(SharedKeychain.token() ?? "").isEmpty }

    init(context: NSExtensionContext?) { self.context = context }

    /// Finds the link in what was shared (YouTube shares a URL; some apps share text with a link in it).
    func loadLink() async {
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        if let title = items.first?.attributedContentText?.string, !title.isEmpty, !title.hasPrefix("http") {
            gameName = title
        }
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                file = await Self.copyMovie(provider)
                if file != nil { break }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL,
               url.scheme?.hasPrefix("http") == true {
                link = url.absoluteString
                break
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
               let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let found = Self.firstLink(in: text) {
                link = found
                break
            }
        }
        if gameName.isEmpty { gameName = link.contains("youtu") ? "Film from YouTube" : "Shared film" }
        step = link.isEmpty && file == nil
            ? .problem("There's no video or link in what you shared. Share a video, or a link like one from YouTube.")
            : .ready
    }

    /// Copies the shared video into SCOPED's shared folder (the sharing app deletes its copy right after).
    private static func copyMovie(_ provider: NSItemProvider) async -> URL? {
        guard let inbox = SharedInbox.folder() else { return nil }
        return await withCheckedContinuation { done in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                guard let url else { done.resume(returning: nil); return }
                let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                let dest = inbox.appendingPathComponent("\(UUID().uuidString).\(ext)")
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    done.resume(returning: dest)
                } catch {
                    done.resume(returning: nil)
                }
            }
        }
    }

    /// The video stays in the inbox with the game's details; the app sends it when it opens.
    func save() {
        guard let file else { return }
        let defaults = UserDefaults.standard
        defaults.set(home, forKey: "home"); defaults.set(away, forKey: "away")
        defaults.set(cameraMoves, forKey: "cameraMoves")
        let item = SharedInbox.Item(file: file.lastPathComponent,
                                    name: gameName.trimmingCharacters(in: .whitespaces).isEmpty ? "Shared film" : gameName,
                                    home: home, away: away, cameraMoves: cameraMoves)
        do {
            try SharedInbox.add(item)
            self.file = nil          // keep it: cancel no longer deletes it
            step = .saved
        } catch {
            step = .problem("Couldn't save the video for SCOPED. Check there's free space on your phone and try again.")
        }
    }

    private static func firstLink(in text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, range: range)?.url.map(\.absoluteString)
    }

    /// Makes the game on SCOPED Cloud and asks it to download the video.
    func send() async {
        guard let token = SharedKeychain.token(), !token.isEmpty else { return }
        step = .sending
        let defaults = UserDefaults.standard
        defaults.set(home, forKey: "home"); defaults.set(away, forKey: "away")
        defaults.set(court, forKey: "court"); defaults.set(cameraMoves, forKey: "cameraMoves")
        do {
            let created = try await post("/api/sessions", token: token, body: [
                "name": gameName.trimmingCharacters(in: .whitespaces).isEmpty ? "Shared film" : gameName,
                "court": court, "device": "Shared link",
                "team_names": [home, away],
                "camera": ["moving": cameraMoves],
            ])
            guard let id = created["id"] as? String else { throw ShareError.message("SCOPED Cloud didn't make the game. Try again.") }
            _ = try await post("/api/sessions/\(id)/import-url", token: token, body: ["url": link])
            step = .sent
        } catch {
            step = .problem((error as? ShareError)?.text ?? "Couldn't reach SCOPED Cloud. Check your connection and try again.")
        }
    }

    func close() {
        // Cancelled: don't leave the copied video behind.
        if let file { try? FileManager.default.removeItem(at: file) }
        context?.completeRequest(returningItems: nil)
    }

    private enum ShareError: Error {
        case message(String)
        var text: String { if case .message(let m) = self { m } else { "" } }
    }

    private func post(_ path: String, token: String, body: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: SharedKeychain.cloudAddress + path) else { throw ShareError.message("Bad address.") }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 60          // SCOPED Cloud may need a moment to wake up
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return json
        case 401: throw ShareError.message("Your sign-in expired. Open Scoreboard, go to Team → Settings, and sign in again.")
        default: throw ShareError.message((json["detail"] as? String) ?? "SCOPED Cloud couldn't take that link (error \(code)).")
        }
    }
}

struct ShareView: View {
    @Bindable var model: ShareModel
    private var signedIn: Bool { model.signedIn }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Send to SCOPED")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) { buttons }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .problem(let message):
            message_(message, systemImage: "exclamationmark.triangle.fill")
        case .sent:
            message_("SCOPED Cloud is downloading the game. Open Scoreboard to set up the court, and stats follow.",
                     systemImage: "checkmark.circle.fill")
        case .saved:
            message_("Saved. Open Scoreboard once and it gets the film ready and uploads it, even after you leave the app.",
                     systemImage: "checkmark.circle.fill")
        case .ready, .sending:
            if !signedIn {
                message_("Open Scoreboard and sign in with Apple (Team → Settings), then share the link again.",
                         systemImage: "person.crop.circle.badge.exclamationmark")
            } else {
                form
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                if model.isFile {
                    Label("Video from your phone", systemImage: "film").font(.footnote)
                } else {
                    Text(model.link).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            } footer: {
                Text(model.isFile
                     ? "Scoreboard shrinks it to what tracking needs and uploads it in the background. Only send film you have the rights to use."
                     : "SCOPED Cloud downloads the video itself, so nothing uploads from your phone. Only send film you have the rights to use.")
            }
            Section("Game") {
                TextField("Game name", text: $model.gameName)
                TextField("Home team", text: $model.home)
                TextField("Away team", text: $model.away)
                if !model.isFile {
                    Picker("Court", selection: $model.court) {
                        Text("High school").tag("highschool"); Text("College").tag("ncaa")
                        Text("NBA").tag("nba"); Text("FIBA").tag("fiba")
                    }
                }
                Toggle("Camera follows the play", isOn: $model.cameraMoves)
            }
        }
        .disabled(model.step == .sending)
    }

    private func message_(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage).font(.largeTitle)
            Text(text).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The way out bottom-left, the main action bottom-right.
    private var buttons: some View {
        HStack {
            Button(model.step == .sent || model.step == .saved ? "Done" : "Cancel") { model.close() }
                .frame(minWidth: 88, minHeight: 44)
            Spacer()
            if (model.step == .ready || model.step == .sending) && signedIn {
                Button {
                    if model.isFile { model.save() } else { Task { await model.send() } }
                } label: {
                    if model.step == .sending { ProgressView() } else { Text("Track this game").bold() }
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
                .disabled(model.step == .sending || (model.link.isEmpty && !model.isFile))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

/// The sign-in the Scoreboard app saved, shared through a keychain group.
enum SharedKeychain {
    static let cloudAddress = "https://captainmuncle--scoped-web.us-east.modal.run"

    static func token() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "com.scoped.tracking",
                                kSecAttrAccount as String: "cloudToken",
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}


/// Videos shared from other apps wait here (the App Group folder) until Scoreboard opens and sends them.
/// Scoreboard reads the same files: Tracking/SharedFilmInbox.swift.
enum SharedInbox {
    static let group = "group.com.scoped.myapp"

    struct Item: Codable {
        let file: String
        let name: String
        let home: String
        let away: String
        let cameraMoves: Bool
    }

    static func folder() -> URL? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        let dir = base.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func add(_ item: Item) throws {
        guard let dir = folder() else { throw CocoaError(.fileNoSuchFile) }
        let data = try JSONEncoder().encode(item)
        try data.write(to: dir.appendingPathComponent(item.file + ".json"), options: .atomic)
    }
}
