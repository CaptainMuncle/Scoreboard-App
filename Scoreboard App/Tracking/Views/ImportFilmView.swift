import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video picked from Photos, copied to a temporary file the app owns.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

/// Send past film to SCOPED Cloud for analysis: from Photos, Files, or a link.
struct ImportFilmView: View {
    private let hub = TrackingHub.shared
    @Environment(\.dismiss) private var dismiss

    enum Source: String, CaseIterable, Identifiable {
        case link = "Link", photos = "Photos", files = "Files"
        var id: String { rawValue }
    }

    @State private var source = Source.link
    @State private var photoItem: PhotosPickerItem?
    @State private var showingFiles = false
    @State private var pickedFile: URL?
    @State private var pickedLabel = ""
    @State private var link = ""
    @State private var gameName = ""
    @State private var home = ""
    @State private var away = ""
    @State private var court = "ncaa"
    @State private var sameSpotAs: String?
    @State private var cameraMoves = false
    @State private var preparing = false
    @State private var problem: String?

    private var library: GamesLibrary { hub.library }
    private var calibratedGames: [SessionSummary] { library.sessions.filter { $0.calibrated == true } }

    private var ready: Bool {
        guard hub.settings.hasServer, !preparing else { return false }
        switch source {
        case .photos, .files: return pickedFile != nil
        case .link: return link.hasPrefix("http://") || link.hasPrefix("https://")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !hub.settings.hasServer {
                    Section {
                        Label("Sign in with Apple in Settings first. Film is analyzed on SCOPED Cloud.", systemImage: "icloud.and.arrow.up")
                            .foregroundStyle(Theme.amber)
                    }
                }

                Section {
                    Picker("From", selection: $source) {
                        ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())

                    switch source {
                    case .photos:
                        PhotosPicker(selection: $photoItem, matching: .videos) {
                            pickRow(title: "Choose a video from Photos", systemImage: "photo.on.rectangle")
                        }
                    case .files:
                        Button { showingFiles = true } label: {
                            pickRow(title: "Choose a video file", systemImage: "folder")
                        }
                    case .link:
                        HStack {
                            TextField("https://…", text: $link)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            PasteButton(payloadType: URL.self) { urls in
                                if let u = urls.first { link = u.absoluteString }
                            }
                            .labelStyle(.iconOnly)
                            .buttonBorderShape(.capsule)
                        }
                    }
                    NavigationLink {
                        FilmSourcesGuide()
                    } label: {
                        Label("Film on Hudl, Veo, NFHS, Instagram…", systemImage: "questionmark.circle")
                            .frame(minHeight: 44)
                    }
                } footer: {
                    Text(sourceFooter)
                }

                Section("Game") {
                    TextField("Game name", text: $gameName)
                    TextField("Your team", text: $home)
                    TextField("Opponent", text: $away)
                    Picker("Court", selection: $court) {
                        Text("College").tag("ncaa")
                        Text("High school").tag("highschool")
                        Text("NBA").tag("nba")
                        Text("FIBA").tag("fiba")
                    }
                }

                Section {
                    Toggle("The camera moves", isOn: $cameraMoves)
                } footer: {
                    Text("Turn on for film where the camera pans or zooms to follow play: Hudl or Veo, a gym's top-of-the-bleachers camera, or someone filming. Set up the court on the first frame; it follows the camera from there.")
                }

                Section {
                    Picker("Camera spot", selection: $sameSpotAs) {
                        Text("New spot (set up the court)").tag(String?.none)
                        ForEach(calibratedGames) { Text("Same as \($0.name)").tag(String?.some($0.id)) }
                    }
                } footer: {
                    Text("Pick a past game only if the camera was in exactly the same place. Otherwise you'll mark the court lines once when the game opens.")
                }

                if let problem {
                    Section { Text(problem).foregroundStyle(Theme.stop) }
                }
            }
            .navigationTitle("Import film")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cleanUp(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Analyze") { start() }
                        .disabled(!ready)
                }
            }
            .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.movie, .video]) { result in
                pickFile(result)
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await loadPhoto(item) }
            }
            .onAppear {
                home = hub.settings.homeName
                away = hub.settings.awayName
                court = hub.settings.court
                gameName = "Film " + Date().formatted(date: .abbreviated, time: .omitted)
            }
        }
    }

    private var sourceFooter: String {
        switch source {
        case .photos, .files:
            if preparing { return "Getting the video ready…" }
            if !pickedLabel.isEmpty { return "Picked: \(pickedLabel)" }
            return "Your phone shrinks the video and sends it in pieces, even with the app closed. Tracking starts on the first piece. Tip: in Photos, tap Share → SCOPED."
        case .link:
            return "Fastest: SCOPED Cloud downloads the video itself, so nothing uploads from your phone. Tip: in YouTube, tap Share → More → SCOPED. Only use video you filmed or have the rights to."
        }
    }

    private func pickRow(title: String, systemImage: String) -> some View {
        HStack {
            Label(pickedLabel.isEmpty ? title : pickedLabel, systemImage: systemImage)
            Spacer()
            if preparing { ProgressView() }
            else if pickedFile != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.go) }
        }
        .frame(minHeight: 44)
    }

    // MARK: Picking

    private func loadPhoto(_ item: PhotosPickerItem) async {
        preparing = true
        problem = nil
        defer { preparing = false }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                problem = "That video couldn't be opened. Try another, or use Files."
                return
            }
            setPicked(movie.url, label: "Video from Photos")
        } catch {
            problem = "That video couldn't be copied: \(error.localizedDescription). If it's in iCloud, wait for it to download and try again."
        }
    }

    private func pickFile(_ result: Result<URL, Error>) {
        problem = nil
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mp4" : url.pathExtension)")
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                setPicked(dest, label: url.lastPathComponent)
                if gameName.hasPrefix("Film ") { gameName = url.deletingPathExtension().lastPathComponent }
            } catch {
                problem = "That file couldn't be opened: \(error.localizedDescription)"
            }
        case .failure(let error):
            problem = error.localizedDescription
        }
    }

    private func setPicked(_ url: URL, label: String) {
        if let old = pickedFile { try? FileManager.default.removeItem(at: old) }
        pickedFile = url
        pickedLabel = label
    }

    private func cleanUp() {
        if let pickedFile { try? FileManager.default.removeItem(at: pickedFile) }
    }

    // MARK: Start

    private func start() {
        let name = gameName.trimmingCharacters(in: .whitespaces).isEmpty ? "Imported film" : gameName
        let client = hub.game.client
        let library = hub.library
        // The court type comes from tracking settings when the game is created.
        hub.settings.court = court
        let (h, a, spot) = (home, away, sameSpotAs)
        switch source {
        case .photos, .files:
            guard let file = pickedFile else { return }
            pickedFile = nil   // the library owns (and deletes) it now
            Task { await library.importFile(file, name: name, home: h, away: a, copyCalibrationFrom: spot, movingCamera: cameraMoves, client: client) }
        case .link:
            let l = link.trimmingCharacters(in: .whitespaces)
            Task { await library.importLink(l, name: name, home: h, away: a, copyCalibrationFrom: spot, movingCamera: cameraMoves, client: client) }
        }
        dismiss()
    }
}
