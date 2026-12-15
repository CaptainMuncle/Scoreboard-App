import AuthenticationServices
import SwiftUI

/// The app's home: games and film on their way, and any game's stats.
/// Design v6: SCOPED header (cloud status in the kicker, settings icon), the list, and one main
/// button, Import film. Recording lives in the Record tab; a live recording still shows here.
struct GamesHomeView: View {
    private let hub = TrackingHub.shared
    @ObservedObject private var game = TrackingHub.shared.game
    @ObservedObject private var settings = TrackingHub.shared.settings
    @ObservedObject private var camera = TrackingHub.shared.camera
    @ObservedObject private var account = TrackingHub.shared.account

    @State private var showingRecorder = false
    @State private var showingImport = false
    @State private var showingSettings = false
    @State private var path: [GameSource] = []
    @State private var confirmDelete: SessionSummary?
    @State private var confirmLocalDelete: LocalGameSummary?

    private var library: GamesLibrary { hub.library }

    private var ownGames: [SessionSummary] { library.sessions.filter { $0.example != true } }
    private var exampleGames: [SessionSummary] { library.sessions.filter { $0.example == true } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if ScreenRecorder.shared.isRecording {
                    Section {
                        ScreenRecordTile()
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                if camera.isRecording || game.live != nil {
                    Section("Live now") { liveCard }
                }

                if !library.imports.isEmpty {
                    Section("Sending film") {
                        ForEach(library.imports) { job in
                            if let sid = job.sessionID {
                                NavigationLink(value: GameSource.server(id: sid, name: job.name)) {
                                    ImportRow(job: job, library: library)
                                }
                            } else {
                                ImportRow(job: job, library: library)
                            }
                        }
                    }
                }

                Section {
                    if !settings.hasServer {
                        connectCard
                    } else if let error = library.loadError {
                        Label(error, systemImage: "wifi.exclamationmark")
                            .font(SD.body(15))
                            .foregroundStyle(Theme.amber)
                    } else if ownGames.isEmpty && !library.loading {
                        Text("No games yet. Record one or import film.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(ownGames) { s in
                        NavigationLink(value: GameSource.server(id: s.id, name: s.name)) {
                            GameRow(summary: s, showStrip: !library.imports.contains { $0.sessionID == s.id })
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = s }
                        }
                    }
                } header: {
                    Text("Games")
                }

                if !exampleGames.isEmpty {
                    Section {
                        ForEach(exampleGames) { s in
                            NavigationLink(value: GameSource.server(id: s.id, name: s.name)) {
                                GameRow(summary: s)
                            }
                        }
                    } header: {
                        Text("Example games")
                    } footer: {
                        Text("Real games from openly licensed film, tracked by SCOPED with no court tapping. See how it does on different gyms and cameras.")
                    }
                }

                if !library.localGames.isEmpty {
                    Section {
                        ForEach(library.localGames) { g in
                            NavigationLink(value: GameSource.local(id: g.id, name: g.name)) {
                                LocalGameRow(game: g)
                            }
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { confirmLocalDelete = g }
                            }
                        }
                    } header: {
                        Text("On this iPad")
                    } footer: {
                        Text("Tracked and analysed on this device.")
                    }
                }

                Section {
                    NavigationLink(value: GameSource.demo) {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles.tv")
                                .font(SD.title(20))
                                .foregroundStyle(SD.accentOnInk)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Demo game").font(SD.body(17, weight: .semibold))
                                Text("Sample stats to explore.")
                                    .font(SD.body(13)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("Home", kicker: cloudKicker, onInk: true) {
                    SDIconButton("Tracking settings", systemImage: "gearshape", onInk: true) { showingSettings = true }
                }
                .background(Theme.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Games")
            .navigationDestination(for: GameSource.self) { GameDetailView(source: $0) }
            .refreshable { await reload() }
            .sdMainButton(onInk: true) {
                SDMainButton("Import film", systemImage: "square.and.arrow.down", onInk: true) { showingImport = true }
            }
        }
        .task {
            #if DEBUG
            // Debug builds can open the demo game with the launch argument `-openDemo shots`.
            if UserDefaults.standard.string(forKey: "openDemo") != nil, path.isEmpty { path = [.demo] }
            #endif
            await game.checkServer()
            await reload()
        }
        // Keep the list fresh while games are processing.
        .task(id: library.anyBusy) {
            while library.anyBusy, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await reload()
            }
        }
        .fullScreenCover(isPresented: $showingRecorder, onDismiss: { Task { await reload() } }) {
            TrackingScreen()
        }
        .sheet(isPresented: $showingImport) {
            ImportFilmView()
        }
        .sheet(isPresented: $showingSettings, onDismiss: { Task { await reload() } }) {
            TrackingSettingsView()
                .environmentObject(hub.settings)
                .environmentObject(hub.game)
                .environmentObject(hub.camera)
                .environmentObject(hub.game.quality)
                .environmentObject(hub.account)
        }
        .confirmationDialog("Delete this game?", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }
        ), titleVisibility: .visible, presenting: confirmDelete) { s in
            Button("Delete \(s.name)", role: .destructive) {
                Task { await library.delete(s.id, client: game.client) }
            }
        } message: { _ in
            Text("Removes the video and stats from SCOPED Cloud. This can't be undone.")
        }
        .confirmationDialog("Delete this game?", isPresented: Binding(
            get: { confirmLocalDelete != nil }, set: { if !$0 { confirmLocalDelete = nil } }
        ), titleVisibility: .visible, presenting: confirmLocalDelete) { g in
            Button("Delete \(g.name)", role: .destructive) { library.deleteLocal(g.id) }
        } message: { _ in
            Text("Removes this game's stats from this iPad. This can't be undone.")
        }
    }

    private func reload() async {
        await library.refresh(game.client, hasServer: settings.hasServer)
    }

    // MARK: Pieces

    /// Cloud status for the header's small label (the old toolbar status pill).
    private var cloudKicker: String {
        "vision.cloud = " + (game.serverOK ? "online" : (settings.hasServer ? "offline" : "signed out"))
    }

    /// Not signed in yet: one tap to start using SCOPED Cloud.
    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Track games on SCOPED Cloud", systemImage: "icloud.and.arrow.up")
                .font(SD.body(17, weight: .semibold))
            Text("Sign in and every game you record or import gets full stats, shot charts and replays. Free.")
                .font(SD.body(15))
                .foregroundStyle(.secondary)
            SignInWithAppleButton(.signIn) { account.configure($0) } onCompletion: { r in
                Task {
                    await account.handle(r)
                    await game.checkServer()
                    await reload()
                }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 44)
            .disabled(account.working)
            if account.working { ProgressView() }
            if let e = account.error { Text(e).font(SD.body(13)).foregroundStyle(Theme.amber) }
        }
        .padding(.vertical, 6)
    }

    private var liveCard: some View {
        Button { showingRecorder = true } label: {
            HStack {
                Circle().fill(camera.isRecording ? Theme.rec : SD.mutedOnInk).frame(width: 10, height: 10)
                VStack(alignment: .leading) {
                    Text(camera.isRecording ? "Recording" : "Last recording").font(SD.body(17, weight: .semibold))
                    Text(game.sessionName).font(SD.body(13)).foregroundStyle(.secondary)
                }
                Spacer()
                if let live = game.live {
                    Text("\(live.score.first ?? 0) – \(live.score.count > 1 ? live.score[1] : 0)")
                        .font(SD.title(24).monospacedDigit().weight(.heavy))
                }
            }
        }
        .foregroundStyle(.primary)
    }
}

/// A large, thumb-sized action tile.
private struct BigAction: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: systemImage)
                    .font(SD.title(24))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(SD.body(17, weight: .semibold))
                    Text(subtitle).font(SD.body(13)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .padding(14)
            .background(Theme.surface, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

private struct LocalGameRow: View {
    let game: LocalGameSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(game.name).font(SD.body(17, weight: .semibold)).lineLimit(1)
            HStack(spacing: 6) {
                Text("\(game.homeName) \(game.homePts) – \(game.awayPts) \(game.awayName)")
                Text("·")
                Text(game.createdDate, format: .dateTime.month(.abbreviated).day())
                Text("·")
                Text("Ready").foregroundStyle(Theme.go)
            }
            .font(SD.body(13))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

private struct GameRow: View {
    let summary: SessionSummary
    var showStrip = true

    /// Show the film strip while the game is on its way to stats.
    private var inProgress: Bool {
        guard showStrip else { return false }
        if summary.state == "error" { return false }
        if ["downloading", "processing", "waiting_for_segment", "analyzing"].contains(summary.state ?? "") { return true }
        return summary.has_report != true && (summary.segments_received ?? 0) > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if summary.example == true {
                    Text("EXAMPLE").font(SD.body(11).bold())
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Theme.amber.opacity(0.25), in: Capsule())
                }
                Text(summary.name.isEmpty ? "Untitled game" : summary.name.replacingOccurrences(of: "Example: ", with: ""))
                    .font(SD.body(17, weight: .semibold))
                    .lineLimit(1)
            }
            if summary.example == true, let credit = summary.credit {
                Text(credit + (summary.court_guessed == true ? " · court guessed" : ""))
                    .font(SD.body(11)).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 6) {
                if let names = summary.team_names, names.count == 2 {
                    Text("\(names[0]) vs \(names[1])")
                    Text("·")
                }
                if let date = summary.createdDate {
                    Text(date, format: .dateTime.month(.abbreviated).day())
                    Text("·")
                }
                Text(UploadStatus.shared.text(for: summary.id) ?? summary.statusText)
                    .foregroundStyle(statusColor)
            }
            .font(SD.body(13))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            if inProgress {
                FilmPipelineView(pipeline: .make(job: nil, summary: summary))
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 2)
    }

    private var statusColor: Color {
        if summary.state == "error" { return Theme.stop }
        if summary.needsCourtSetup { return Theme.amber }
        return summary.has_report == true ? Theme.go : .secondary
    }
}

private struct ImportRow: View {
    let job: ImportJob
    let library: GamesLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(job.name).font(SD.body(17, weight: .semibold)).lineLimit(1)
                Spacer()
                if case .failed = job.phase {
                    Button("Dismiss") { library.dismissImport(job) }
                        .font(SD.body(13))
                }
            }
            if case .uploading(let p) = job.phase {
                ProgressView(value: p).tint(Theme.away)
                Text(job.statusText).font(SD.body(13)).foregroundStyle(.secondary)
            } else if job.pieceCount != nil || isFailed {
                FilmPipelineView(pipeline: .make(job: job, summary: library.sessions.first { $0.id == job.sessionID }))
                if case .paused = job.phase {
                    Text(job.statusText).font(SD.body(13)).foregroundStyle(Theme.amber)
                }
            } else {
                Text(job.statusText)
                    .font(SD.body(13))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var isFailed: Bool {
        if case .failed = job.phase { return true }
        return false
    }
}
