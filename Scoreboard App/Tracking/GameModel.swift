import Combine
import Foundation
import SwiftUI

/// Ties the camera, auto quality, on-device tracking, the upload queue and the server
/// together for one game.
///
/// "Just open it and record": Start works even with no server. The game is recorded and
/// tracked on the device (live makes and misses); when a server becomes reachable the game is
/// created there and everything recorded so far is sent.
@MainActor
final class GameModel: ObservableObject {
    @Published var sessionID: String?
    @Published var sessionName = ""
    @Published var status = "Not connected"
    @Published var serverOK = false
    @Published var serverDevice = ""
    @Published var recordingStarted: Date?
    @Published var live: LiveResponse?
    @Published var busy = false
    @Published var message: String?
    /// Automatic court setup: where it stands, for the banner on the camera screen.
    @Published var autoSetup: AutoSetupState = .idle
    /// The court finder's best guess when it wasn't sure ("Looks right?" in court setup).
    @Published var courtGuess: CourtCalibration?
    /// Camera placement check (the guide before a game): what SCOPED Cloud sees from here.
    @Published var placement = PlacementStatus()
    /// Court setup for this game (made on the device, or reused from last time).
    @Published var calibration: CourtCalibration? = CourtCalibration.saved

    let settings: AppSettings
    let client: ServerClient
    let uploads: UploadQueue
    let camera: CameraController
    let quality: QualityGovernor
    let onDevice = OnDeviceSession()
    private var poller: Task<Void, Never>?
    /// Called with every new live update from the server (used to feed the scoreboard).
    var onLive: ((LiveResponse) -> Void)?
    private var offlineID: String?
    private var calibrationSent = false

    init(settings: AppSettings, camera: CameraController) {
        self.settings = settings
        self.camera = camera
        self.client = ServerClient(settings: settings)
        self.uploads = UploadQueue(client: client, settings: settings)
        self.quality = QualityGovernor(settings: settings)
        uploads.onUploaded = { [weak self] item, bytes, secs, advice in
            guard let self else { return }
            if item.kind != "detections" { self.quality.noteUpload(bytes: bytes, seconds: secs) }
            self.quality.noteServer(advice)
        }
        onDevice.onBatch = { [weak self] idx, t0, data in self?.enqueueDetections(index: idx, t0: t0, data: data) }
        onDevice.onLocalGame = { [weak self] summary, problem in
            if let summary {
                self?.message = "Stats ready on this iPad: \(summary.name) (\(summary.homePts)-\(summary.awayPts)). Open it in Games."
            } else {
                self?.message = problem
            }
            TrackingHub.shared.library.refreshLocal()
        }
    }

    /// The full stats are built on this device (not signed in, or "On this device only").
    var savesLocalGame: Bool { settings.processingMode == "device" || !settings.hasServer }

    /// Video goes to the server (full stats from video).
    var sendsVideo: Bool { settings.processingMode != "device" }
    /// The device tracks too (live makes and misses; detections upload in "device" mode).
    var tracksOnDevice: Bool { settings.processingMode != "server" || !settings.hasServer }

    func checkServer() async {
        guard settings.hasServer else {
            serverOK = false
            status = "Sign in to use SCOPED Cloud · tracking on this device"
            return
        }
        do {
            let h = try await client.connect()
            serverOK = h.ok
            serverDevice = h.device
            status = "SCOPED Cloud"
            if let me = try? await client.me() { settings.maxTierName = me.max_tier }
            // a game started offline can go to the server now
            if recordingStarted != nil || !uploads.pending.isEmpty, sessionID == nil || sessionID?.hasPrefix("offline-") == true {
                await attachOfflineGame()
            }
        } catch {
            serverOK = false
            status = "Can't reach SCOPED Cloud · tracking on this device"
        }
    }

    // MARK: game

    func startGame() async {
        busy = true
        defer { busy = false }
        let name = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
        sessionName = name
        calibrationSent = false
        if serverOK {
            do {
                let s = try await client.createSession(name: name, camera: [
                    "lens": settings.lens, "quality": settings.qualityMode, "processing": settings.processingMode,
                ])
                sessionID = s.id
                settings.lastSessionID = s.id
                offlineID = nil
                await sendCalibrationIfAny()
                if calibration == nil, let jpg = await camera.snapshotJPEG() {
                    try? await client.sendCalibrationPhoto(sessionID: s.id, jpeg: jpg)
                }
            } catch {
                message = "Couldn't reach SCOPED Cloud to start the game. Recording on this device; it sends when it can."
                startOffline()
            }
        } else {
            startOffline()
        }
        guard let sid = sessionID else { return }

        let first = quality.startOfGame()
        if sendsVideo {
            camera.startRecording(prefix: sid, folder: uploads.folder, tier: first.tier, probe: first.probe,
                                  segmentSeconds: settings.segmentSeconds) { [weak self] seg in
                Task { @MainActor in self?.segmentFinished(seg, sessionAtStart: sid) }
            }
        } else {
            // on-device only: keep the camera at a light setting, no video files
            camera.startRecording(prefix: sid, folder: uploads.folder, tier: .standard, probe: false,
                                  segmentSeconds: settings.segmentSeconds) { seg in
                if !UserDefaults.standard.bool(forKey: "keepLocalCopies") { try? FileManager.default.removeItem(at: seg.url) }
            }
        }
        if tracksOnDevice {
            onDevice.start(calibration: calibration, collectDetections: !sendsVideo && settings.hasServer,
                           batchSeconds: settings.segmentSeconds, localGame: savesLocalGame,
                           gameName: sessionName, homeName: settings.homeName, awayName: settings.awayName)
            camera.setFrameTap(onDevice.frameTap)
        }
        recordingStarted = Date()
        startPolling()
    }

    private func startOffline() {
        let id = "offline-" + UUID().uuidString.prefix(8)
        offlineID = id
        sessionID = id
    }

    /// The server is reachable again: create the game there and send what was recorded.
    private func attachOfflineGame() async {
        guard let off = offlineID ?? uploads.pending.first(where: { $0.isOffline })?.sessionID else { return }
        do {
            let s = try await client.createSession(name: sessionName.isEmpty ? "Game" : sessionName,
                                                   camera: ["recorded": "offline"])
            uploads.reassign(from: off, to: s.id)
            if sessionID == off { sessionID = s.id }
            offlineID = nil
            settings.lastSessionID = s.id
            calibrationSent = false
            await sendCalibrationIfAny()
        } catch {}
    }

    private func segmentFinished(_ seg: SegmentWriter.Finished, sessionAtStart: String) {
        // if the game was attached to the server meanwhile, use the new id
        let sid = (sessionAtStart.hasPrefix("offline-") && offlineID == nil) ? (sessionID ?? sessionAtStart) : sessionAtStart
        uploads.enqueue(PendingUpload(sessionID: sid, index: seg.index, startTime: seg.t0,
                                      fileName: seg.url.lastPathComponent, tier: seg.tier, probe: seg.probe))
        guard camera.isRecording else { return }
        // auto quality: decide what the next segment should be
        let before = quality.current
        let next = quality.next(thermal: camera.thermal, droppedFrames: camera.takeDroppedCount(),
                                backlog: uploads.pending.count)
        camera.setNextSegment(next.tier, probe: next.probe, segmentSeconds: settings.segmentSeconds,
                              reshape: !next.tier.sameShape(as: before))
    }

    private func enqueueDetections(index: Int, t0: Double, data: Data) {
        guard let sid = sessionID else { return }
        let name = "\(sid)_det_\(String(format: "%06d", index)).json"
        let url = uploads.folder.appendingPathComponent(name)
        guard (try? data.write(to: url)) != nil else { return }
        uploads.enqueue(PendingUpload(sessionID: sid, index: 100_000 + index, startTime: t0, fileName: name,
                                      kind: "detections"))
    }

    func stopGame() async {
        busy = true
        camera.setFrameTap(nil)
        onDevice.stop()
        await withCheckedContinuation { cont in camera.stopRecording { cont.resume() } }
        if let sid = sessionID, !sid.hasPrefix("offline-") { try? await client.setRecording(sessionID: sid, recording: false) }
        recordingStarted = nil
        busy = false
    }

    // MARK: court setup

    /// Saves a court setup made on the device; sends it to the server for this game.
    /// Finds the court lines and hoops in a camera still (on the server), so nobody has to tap.
    /// Never replaces a setup the coach made by hand unless `force` is set.
    func runAutoSetup(force: Bool = false) async {
        if case .working = autoSetup { return }
        guard force || calibration == nil || !settings.reuseCalibration else { return }
        guard serverOK else {
            autoSetup = .failed(settings.hasServer
                ? "Can't reach SCOPED Cloud, so the court can't be found automatically. Tap Set up court."
                : "Automatic court setup needs SCOPED Cloud (sign in in Settings). Tap Set up court to mark it here.")
            notify(.warning)
            return
        }
        autoSetup = .working
        // the camera needs a moment after opening before it has a picture
        var jpg: Data?
        for _ in 0..<5 {
            jpg = await camera.snapshotJPEG()
            if jpg != nil { break }
            try? await Task.sleep(for: .seconds(1))
        }
        guard let jpg else {
            autoSetup = .failed(camera.authorized ? "No camera picture yet. Tap Try again in a second."
                                                  : "Turn on camera access in Settings > Privacy > Camera.")
            notify(.warning)
            return
        }
        do {
            let reply = try await client.autoSetup(jpeg: jpg, court: settings.court, hfov: camera.horizontalFOV)
            if reply.ok, let cal = reply.calibration, cal.ready {
                CourtCalibration.saved = cal
                await setCalibration(cal)
                autoSetup = .found(hoops: reply.hoops_found)
                notify(.success)
            } else if let guess = reply.guess, guess.ready {
                courtGuess = guess
                autoSetup = .failed("Not sure about the court. Tap Set up court to check the best guess.")
                notify(.warning)
            } else {
                autoSetup = .failed(reply.reasons.first ?? "Couldn't find the court lines. Tap Set up court.")
                notify(.warning)
            }
        } catch {
            autoSetup = .failed(error.localizedDescription)
            notify(.warning)
        }
    }

    /// One quiet look at the court for the placement guide: no banners. Keeps the best guess seen so far
    /// (a player walking in front of a line shouldn't undo a good view), and sets the court up when sure.
    func checkPlacement() async {
        guard serverOK, !placement.checking, let jpg = await camera.snapshotJPEG() else { return }
        placement.checking = true
        defer { placement.checking = false }
        do {
            let reply = try await client.autoSetup(jpeg: jpg, court: settings.court, hfov: camera.horizontalFOV)
            placement.checked += 1
            placement.hoops = reply.hoops_found
            if reply.ok, let cal = reply.calibration, cal.ready {
                placement.court = .found
                if calibration?.ready != true {
                    CourtCalibration.saved = cal
                    await setCalibration(cal)
                    autoSetup = .found(hoops: reply.hoops_found)
                    notify(.success)
                }
            } else if let guess = reply.guess, guess.ready {
                let score = reply.guess_on_lines ?? 0
                if score >= placement.bestGuessScore {
                    placement.bestGuessScore = score
                    courtGuess = guess
                }
                placement.court = .close
            } else {
                placement.court = .notFound
            }
        } catch {
            placement.court = .unknown
        }
    }

    /// With "Help SCOPED learn courts" on: send the finished setup and its picture (in the background).
    func shareCourtLabel(image: UIImage, calibration cal: CourtCalibration, guess: CourtCalibration?) {
        guard settings.shareCourtPictures, cal.ready, let jpg = image.jpegData(compressionQuality: 0.85) else { return }
        let client = client, how = cal.labelKind(from: guess)
        Task.detached { try? await client.sendCourtLabel(jpeg: jpg, calibration: cal, how: how) }
    }

    private func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    func setCalibration(_ cal: CourtCalibration) async {
        calibration = cal
        onDevice.updateCalibration(cal)
        calibrationSent = false
        await sendCalibrationIfAny()
    }

    private func sendCalibrationIfAny() async {
        guard !calibrationSent, let cal = calibration, cal.ready, let sid = sessionID, !sid.hasPrefix("offline-") else { return }
        do {
            try await client.putCalibration(sessionID: sid, cal)
            calibrationSent = true
        } catch {
            message = "Court setup saved on this device, but it couldn't be sent to SCOPED Cloud. Check your connection."
        }
    }

    private func startPolling() {
        poller?.cancel()
        poller = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self = self else { return }
                if let sid = self.sessionID, !sid.hasPrefix("offline-"), self.serverOK {
                    if let l = try? await self.client.live(sessionID: sid) {
                        self.live = l
                        self.onLive?(l)
                    }
                    if tick % 3 == 0, let q = try? await self.client.quality(sessionID: sid) { self.quality.noteServer(q) }
                } else if tick % 4 == 0 {
                    await self.checkServer()
                }
                tick += 1
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
}

enum AutoSetupState: Equatable {
    case idle
    case working
    case found(hoops: Int)
    case failed(String)
}

/// What the placement guide shows from SCOPED Cloud's latest look.
struct PlacementStatus: Equatable {
    enum Court: Equatable { case unknown, notFound, close, found }
    var court: Court = .unknown
    var hoops = 0
    var checked = 0
    var checking = false
    var bestGuessScore = 0.0
}
