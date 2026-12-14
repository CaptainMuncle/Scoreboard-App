import Foundation
import Observation
import WatchConnectivity

/// iPhone side of the Apple Watch link: receives commands from the watch and
/// pushes the latest game state back so the watch always shows the real score.
@Observable
final class PhoneWatchBridge: NSObject {
    private(set) var isWatchReachable = false
    private(set) var isWatchAppInstalled = false

    @ObservationIgnored var onCommand: ((ScoreCommand) -> Void)?
    /// Asked for the current state when the watch connects.
    @ObservationIgnored var currentState: (() -> Data?)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func push(_ data: Data) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        // Application context always holds the newest state, even if the watch app is asleep.
        try? session.updateApplicationContext([WireKey.state: data])
        if session.isReachable {
            session.sendMessage([WireKey.state: data], replyHandler: nil, errorHandler: nil)
        }
    }

    fileprivate func refreshStatus() {
        let session = WCSession.default
        isWatchReachable = session.isReachable
        isWatchAppInstalled = session.isPaired && session.isWatchAppInstalled
        if session.isReachable, let data = currentState?() { push(data) }
    }

    fileprivate func handle(_ command: ScoreCommand) {
        onCommand?(command)
    }
}

extension PhoneWatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.refreshStatus() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Re-activate so a newly paired watch can connect.
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshStatus() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshStatus() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message[WireKey.command] as? Data, let command = ScoreCommand.decode(data) else { return }
        Task { @MainActor in self.handle(command) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WireKey.command] as? Data, let command = ScoreCommand.decode(data) else { return }
        Task { @MainActor in self.handle(command) }
    }
}
