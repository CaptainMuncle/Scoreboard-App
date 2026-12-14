import Combine
import SwiftUI

private let accent = Color(red: 0.88, green: 0.47, blue: 0.18)
private let panel = Color(red: 0.06, green: 0.09, blue: 0.07).opacity(0.82)

struct TrackingCameraView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var camera: CameraController
    @EnvironmentObject var game: GameModel
    @EnvironmentObject var uploads: UploadQueue
    @EnvironmentObject var quality: QualityGovernor
    @EnvironmentObject var onDevice: OnDeviceSession
    @EnvironmentObject var account: AccountManager
    @State private var courtImage: CourtImage?
    @State private var showQualityInfo = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TrackingHub.feedKey) private var feedScoreboard = false
    @State private var showSettings = false
    @State private var showGuides = true
    @State private var now = Date()
    @State private var confirmNoCourt = false
    /// The placement guide shows until the court is set up (or the coach hides it).
    @State private var showPlacement = true
    /// Body skeletons drawn live over the camera picture (Apple Vision, on this device).
    @State private var bodyPose = LiveBodyPose()
    @AppStorage("showBodies") private var showBodies = true
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: camera.session, device: camera.device)
                .ignoresSafeArea()
            if showBodies {
                LiveSkeletonOverlay(pose: bodyPose, frameSize: camera.frameSize).ignoresSafeArea()
            }
            if placementVisible {
                CourtOutlineGuide().ignoresSafeArea()
            } else if showGuides {
                FramingGuides().ignoresSafeArea()
            }

            VStack(spacing: 0) {
                topBar
                HStack(alignment: .top) {
                    if placementVisible {
                        PlacementGuide(onDone: { showPlacement = false },
                                       onCheckCourt: { Task { await openCourtSetup() } })
                    } else {
                        autoSetupBanner
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 10)
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        if onDevice.running { deviceShotsPanel }
                        if game.live != nil { livePanel }
                    }
                    Spacer()
                    controls
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            TrackingSettingsView().environmentObject(settings).environmentObject(game).environmentObject(camera)
                .environmentObject(quality).environmentObject(account)
        }
        .fullScreenCover(item: $courtImage) { item in
            CourtSetupView(image: item.image, start: game.calibration ?? game.courtGuess, court: settings.court,
                           guessed: game.calibration == nil && game.courtGuess != nil) { cal in
                game.shareCourtLabel(image: item.image, calibration: cal,
                                     guess: game.calibration == nil ? game.courtGuess : nil)
                Task {
                    await game.setCalibration(cal)
                    game.autoSetup = .idle
                }
            }
        }
        .onReceive(tick) { now = $0 }
        .onAppear { camera.setPoseTap(showBodies ? bodyPose.tap : nil) }
        .onDisappear { camera.setPoseTap(nil) }
        .onChange(of: showBodies) { _, on in
            camera.setPoseTap(on ? bodyPose.tap : nil)
            if !on { bodyPose.bodies = [] }
        }
        .task {
            camera.requestAccessAndConfigure(settings: settings)
            await game.checkServer()
            // turn the camera on and the court sets itself up
            await game.runAutoSetup()
        }
        .confirmationDialog("The court isn't set up yet", isPresented: $confirmNoCourt, titleVisibility: .visible) {
            Button("Set up court") { Task { await openCourtSetup() } }
            Button("Start anyway") { Task { await game.startGame() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Without it, shots, spots and the replay can't be placed on the court. You can still set it up later while recording.")
        }
        .alert(game.message ?? "", isPresented: Binding(get: { game.message != nil }, set: { if !$0 { game.message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: pieces

    private var placementVisible: Bool {
        showPlacement && !camera.isRecording && game.calibration?.ready != true
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
            }
            .disabled(camera.isRecording)
            .accessibilityLabel(camera.isRecording ? "Close (stop the game first)" : "Close")
            Text("SCOPED").font(.system(size: 17, weight: .heavy, design: .monospaced))
            + Text(" CAM").font(.system(size: 17, weight: .heavy, design: .monospaced)).foregroundColor(accent)
            Circle().fill(game.serverOK ? Color.green : Color.red).frame(width: 9, height: 9)
            Text(game.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if camera.isRecording, let start = game.recordingStarted {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                    Text(elapsed(from: start)).font(.system(.body, design: .monospaced)).bold()
                }
            }
            statusChip(icon: "arrow.up.circle", text: uploads.pending.isEmpty ? "sent \(uploads.uploadedCount)"
                       : "\(uploads.pending.count) waiting", warn: uploads.pending.count > 3)
            if camera.thermal == .serious || camera.thermal == .critical {
                statusChip(icon: "thermometer.high", text: "hot", warn: true)
            }
            if camera.droppedFrames > 30 {
                statusChip(icon: "exclamationmark.triangle", text: "\(camera.droppedFrames) dropped", warn: true)
            }
            Button { showQualityInfo = true } label: {
                Text("\(quality.isAuto ? "Auto" : "Manual") · \(quality.current.label)\(quality.currentIsProbe ? " · testing" : "")")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            .popover(isPresented: $showQualityInfo) { qualityInfo.padding().frame(width: 320) }
            Text(camera.lensName).font(.caption2).foregroundStyle(.secondary)
            Button { showSettings = true } label: { Image(systemName: "gearshape.fill").font(.title3) }
                .disabled(camera.isRecording)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(panel)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Toggle("Send score to scoreboard", isOn: $feedScoreboard)
                .font(.callout)
                .fixedSize()
                .onChange(of: feedScoreboard) { _, on in
                    if on { TrackingHub.shared.resetFeedBaseline() }
                }
            Button { camera.toggleLock() } label: {
                Label(camera.locked ? "Exposure locked" : "Lock exposure", systemImage: camera.locked ? "lock.fill" : "lock.open")
                    .font(.callout)
            }
            .buttonStyle(.bordered)
            Button { showGuides.toggle() } label: { Label("Grid", systemImage: "grid") }
                .buttonStyle(.bordered)
            Button { showBodies.toggle() } label: {
                Label(showBodies ? "Bodies on" : "Bodies off", systemImage: "figure.basketball")
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Shows each player's arms and legs on the picture")
            Button {
                Task { await openCourtSetup() }
            } label: {
                Label(game.calibration?.ready == true ? "Court set ✓" : "Set up court", systemImage: "viewfinder")
            }
            .buttonStyle(.bordered)
            Button {
                Task {
                    if camera.isRecording {
                        await game.stopGame()
                    } else if game.calibration?.ready != true {
                        confirmNoCourt = true
                    } else {
                        await game.startGame()
                    }
                }
            } label: {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                    if camera.isRecording {
                        RoundedRectangle(cornerRadius: 6).fill(Color.red).frame(width: 30, height: 30)
                    } else {
                        Circle().fill(Color.red).frame(width: 62, height: 62)
                    }
                }
            }
            .disabled(game.busy || !camera.authorized)
            Text(camera.isRecording ? "Stop game" : (game.serverOK ? "Start game" : "Start (on this device)"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private func openCourtSetup() async {
        if let img = await camera.snapshotImage() {
            courtImage = CourtImage(image: img)
        } else {
            game.message = camera.authorized
                ? "No camera picture yet. Wait a second for the camera to start, then tap Set up court again."
                : "Turn on camera access in Settings > Privacy > Camera, then tap Set up court again."
        }
    }

    /// Says whether the court and hoops were found automatically, and what to do if not.
    @ViewBuilder private var autoSetupBanner: some View {
        switch game.autoSetup {
        case .idle:
            EmptyView()
        case .working:
            HStack(spacing: 10) {
                ProgressView()
                Text("Finding the court lines and hoops…").font(.callout)
            }
            .padding(12)
            .background(panel, in: RoundedRectangle(cornerRadius: 12))
        case .found(let hoops):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Court found\(hoops > 0 ? " · \(hoops) hoop\(hoops == 1 ? "" : "s")" : ""). Ready to start.")
                    .font(.callout)
                Button("Check") { Task { await openCourtSetup() } }.buttonStyle(.bordered)
                Button { game.autoSetup = .idle } label: { Image(systemName: "xmark") }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Hide")
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(panel, in: RoundedRectangle(cornerRadius: 12))
        case .failed(let why):
            VStack(alignment: .leading, spacing: 8) {
                Label("Court not set up automatically", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.bold()).foregroundStyle(Theme.amber)
                Text(why).font(.caption).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Set up court") { Task { await openCourtSetup() } }.buttonStyle(.borderedProminent)
                    Button("Try again") { Task { await game.runAutoSetup(force: true) } }.buttonStyle(.bordered)
                }
            }
            .padding(12)
            .frame(maxWidth: 440, alignment: .leading)
            .background(panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.amber, lineWidth: 2))
        }
    }

    private var livePanel: some View {
        let l = game.live!
        let names = l.teams?.map(\.name) ?? [settings.homeName, settings.awayName]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) {
                scoreBox(names.first ?? "Home", l.score.first ?? 0)
                Text("–").font(.title2).foregroundStyle(.secondary)
                scoreBox(names.count > 1 ? names[1] : "Away", l.score.count > 1 ? l.score[1] : 0)
            }
            let lag = max(0, (l.session.seconds_received ?? 0) - (l.session.seconds_processed ?? 0))
            Text("stats are \(Int(lag + Double(uploads.pending.count) * settings.segmentSeconds))s behind live · \(l.session.state ?? "")")
                .font(.caption2).foregroundStyle(.secondary)
            if l.session.calibrated == false {
                Text("Set up the court (top left) to start the stats.").font(.caption).foregroundColor(accent)
            }
            ForEach(Array(l.events.suffix(5).reversed())) { e in
                HStack(spacing: 6) {
                    Text(e.shortName).font(.caption.bold()).foregroundColor(e.team == 1 ? accent : .white)
                    Text(e.shortText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 380, alignment: .leading)
        .background(panel, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Live makes and misses tracked on this device (works with no server).
    private var deviceShotsPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(onDevice.makes)/\(onDevice.attempts)")
                    .font(.system(size: 30, weight: .heavy, design: .monospaced))
                Text("shots made").font(.caption).foregroundStyle(.secondary)
            }
            if !onDevice.hasRims {
                Text("Set up the court (tap the rim) to count makes.").font(.caption).foregroundColor(accent)
            }
            if !onDevice.hasBallModel {
                Text("Ball model not in the app: players only.").font(.caption2).foregroundStyle(.secondary)
            }
            Text("on device · \(Int(onDevice.analysedFPS)) fps · ball seen \(Int(onDevice.ballSeenPercent))% · \(onDevice.playersSeen) players")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(onDevice.shots.suffix(12)) { s in
                    Circle().fill(s.made ? Theme.go : Theme.stop).frame(width: 9, height: 9)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 380, alignment: .leading)
        .background(panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private var qualityInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(quality.isAuto ? "Auto quality" : "Manual quality").font(.headline)
            Text(quality.current.label).font(.title3.monospacedDigit().bold())
            Text(quality.reason).font(.callout)
            if let up = quality.uploadMbps ?? uploads.uploadMbps {
                Text("Upload speed: \(Int(up)) Mbps").font(.caption).foregroundStyle(.secondary)
            }
            if quality.isAuto {
                Text("SCOPED Cloud tests short clips at higher quality and keeps the cheapest setting that still tracks every player and the ball. It also steps down if the iPad gets hot or the upload can't keep up.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func scoreBox(_ name: String, _ pts: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            Text("\(pts)").font(.system(size: 36, weight: .heavy, design: .monospaced))
        }
    }

    private func statusChip(icon: String, text: String, warn: Bool) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background((warn ? Color.orange : Color.white).opacity(0.15), in: Capsule())
            .foregroundColor(warn ? .orange : .white)
    }

    private func elapsed(from start: Date) -> String {
        let s = Int(now.timeIntervalSince(start))
        return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

/// A still frame to set up the court on.
struct CourtImage: Identifiable {
    let id = UUID()
    let image: UIImage
}
