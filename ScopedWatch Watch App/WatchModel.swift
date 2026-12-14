import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Sends taps to the iPhone and mirrors the iPhone's game state.
/// Commands are applied locally first so the watch responds instantly,
/// then the iPhone's authoritative state replaces it a moment later.
@Observable
final class WatchModel: NSObject {
    private(set) var state = GameState()
    private(set) var hasState = false
    private(set) var isReachable = false

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ command: ScoreCommand) {
        WKInterfaceDevice.current().play(.click)
        if command != .undo { state.apply(command) }
        guard let data = command.encoded() else { return }
        let session = WCSession.default
        // Score/foul changes are queued if the phone is briefly unreachable. Clock taps are not,
        // since a start/stop arriving late would be worse than one that never arrives.
        let canQueue = command.isUndoable
        if session.isReachable {
            session.sendMessage([WireKey.command: data], replyHandler: nil) { _ in
                if canQueue { session.transferUserInfo([WireKey.command: data]) }
            }
        } else if canQueue {
            session.transferUserInfo([WireKey.command: data])
        }
    }

    fileprivate func receive(_ incoming: GameState) {
        // Buzz the wrist when the horn sounds (end of period, timeout over, or manual horn).
        if hasState, incoming.hornCount > state.hornCount {
            WKInterfaceDevice.current().play(.notification)
        }
        state = incoming
        hasState = true
    }

    fileprivate func refreshReachability() {
        isReachable = WCSession.default.isReachable
        if let data = WCSession.default.receivedApplicationContext[WireKey.state] as? Data,
           let saved = GameState.decode(data), !hasState {
            receive(saved)
        }
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.refreshReachability() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshReachability() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message[WireKey.state] as? Data, let state = GameState.decode(data) else { return }
        Task { @MainActor in self.receive(state) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WireKey.state] as? Data, let state = GameState.decode(data) else { return }
        Task { @MainActor in self.receive(state) }
    }
}
