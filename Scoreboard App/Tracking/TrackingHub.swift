import SwiftUI
import UIKit

/// Owns the camera-tracking objects. Created the first time "Track Game" opens and kept
/// for the life of the app, so uploads keep going after the tracking screen closes.
@MainActor
final class TrackingHub {
    static let shared = TrackingHub()

    /// UserDefaults key for the "Send score to scoreboard" toggle (off by default).
    static let feedKey = "trackingFeedsScoreboard"

    let settings = AppSettings()
    let camera = CameraController()
    let game: GameModel
    /// Sign-in for SCOPED Cloud.
    let account: AccountManager
    /// Games on SCOPED Cloud and film being imported.
    let library = GamesLibrary()

    /// The tracked score last added to the scoreboard, per server session.
    private var fedSessionID: String?
    private var lastFed: [Int] = [0, 0]

    private init() {
        game = GameModel(settings: settings, camera: camera)
        account = AccountManager(settings: settings, client: game.client)
        game.onLive = { [weak self] live in self?.feed(live) }
        watchAppState()
        takeSharedFilm()
    }

    /// Videos shared to SCOPED from another app: import them now.
    func takeSharedFilm() {
        SharedFilmInbox.take(library: library, client: game.client, signedIn: !settings.cloudToken.isEmpty)
    }

    /// Leaving the app: live pieces still waiting go to iOS background uploads so they keep
    /// sending. Coming back: carry on getting imported film ready, and restart stalled uploads.
    private func watchAppState() {
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification) {
                self?.game.uploads.handOffToBackground()
            }
        }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                guard let self else { return }
                BackgroundUploads.shared.resume()
                self.library.resumePrep(client: self.game.client)
                self.takeSharedFilm()
            }
        }
    }

    /// Call when the toggle is switched on mid-game, so only baskets from now on are added.
    func resetFeedBaseline() {
        fedSessionID = game.sessionID
        lastFed = game.live?.score ?? [0, 0]
    }

    /// Adds only the *change* in the tracked score to the scoreboard. Manual +1/+2/+3
    /// taps still work alongside it, and every change goes through the normal
    /// `GameStore.send`, so the iPad, watch and undo all behave as before.
    private func feed(_ live: LiveResponse) {
        guard UserDefaults.standard.bool(forKey: Self.feedKey), let sid = game.sessionID else { return }
        if fedSessionID != sid {
            // A new tracked game starts at 0–0.
            fedSessionID = sid
            lastFed = [0, 0]
        }
        for (i, side) in [TeamSide.home, .guest].enumerated() {
            let now = i < live.score.count ? live.score[i] : 0
            let before = i < lastFed.count ? lastFed[i] : 0
            if now != before { GameStore.shared.send(.points(side, now - before)) }
        }
        lastFed = live.score
    }
}

/// Lets the tracking screen hold the app in landscape while it's open.
final class TrackingAppDelegate: NSObject, UIApplicationDelegate {
    /// Matches the app's Info.plist orientations when tracking isn't open.
    private static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    static var orientationLock: UIInterfaceOrientationMask?

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock ?? Self.defaultMask
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundUploads.shared.resume()
        // A video was shared to SCOPED while the app was closed: start the tracking side so it sends.
        if SharedFilmInbox.hasWaiting { _ = TrackingHub.shared }
        return true
    }

    /// iOS woke the app because background uploads finished or need attention.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundUploads.identifier else { completionHandler(); return }
        BackgroundUploads.shared.handleEvents(completionHandler)
    }

    /// Pass `nil` to go back to normal rotation.
    static func lock(_ mask: UIInterfaceOrientationMask?) {
        orientationLock = mask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var vc = window.rootViewController
                while let current = vc {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask ?? defaultMask))
        }
    }
}

/// Full-screen, landscape wrapper that hands the tracking objects to the camera screens.
struct TrackingScreen: View {
    private let hub = TrackingHub.shared

    var body: some View {
        TrackingCameraView()
            .environmentObject(hub.settings)
            .environmentObject(hub.camera)
            .environmentObject(hub.game)
            .environmentObject(hub.game.uploads)
            .environmentObject(hub.game.quality)
            .environmentObject(hub.game.onDevice)
            .environmentObject(hub.account)
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .onAppear { TrackingAppDelegate.lock(.landscape) }
            .onDisappear {
                TrackingAppDelegate.lock(nil)
                hub.camera.stopPreview()
            }
    }
}
