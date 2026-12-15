import Foundation
import MultipeerConnectivity
import Observation

/// Connects the coach's iPhone to the scoreboard iPad using Apple's MultipeerConnectivity,
/// which finds nearby devices and connects them over peer-to-peer Wi-Fi or Bluetooth.
/// No internet, Wi-Fi network, or pairing step needed.
///
/// Kept deliberately simple: the iPad advertises and accepts anyone; the iPhone connects
/// to every scoreboard it finds and reconnects on its own if the link drops.
///
/// Note: Apple marks MultipeerConnectivity deprecated in iOS 27 (it still works). It's used
/// here because it's the most reliable zero-setup option for nearby devices.
@Observable
final class PeerLink: NSObject {
    enum Role { case controller, display }

    enum BoardStatus: Equatable {
        case available, connecting, connected
    }

    static let serviceType = "scoped-board"

    let role: Role

    /// Scoreboards the controller can see, by name.
    private(set) var nearbyBoards: [String] = []
    private(set) var boardStatuses: [String: BoardStatus] = [:]
    private(set) var connectedNames: [String] = []
    private(set) var isConnecting = false
    /// A plain-language problem to show (e.g. Local Network permission is off).
    private(set) var problem: String?
    private(set) var advertisedName: String?

    var isConnected: Bool { !connectedNames.isEmpty }

    /// Called with each game-state payload received from a peer.
    @ObservationIgnored var onReceive: ((Data) -> Void)?
    /// Called whenever a peer finishes connecting.
    @ObservationIgnored var onPeerConnected: (() -> Void)?

    @ObservationIgnored private var peerID: MCPeerID
    @ObservationIgnored private var session: MCSession
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var found: [MCPeerID] = []
    @ObservationIgnored private var connecting: Set<MCPeerID> = []

    private static let permissionHelp = "Can't find nearby devices. Check that Local Network is on for Scoreboard (Settings → Privacy & Security → Local Network), Wi-Fi and Bluetooth are on, and any VPN is off."

    init(role: Role, displayName: String) {
        self.role = role
        peerID = MCPeerID(displayName: displayName)
        session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    // MARK: Lifecycle

    /// Starts advertising (scoreboard) or searching (iPhone). Safe to call repeatedly.
    func start() {
        switch role {
        case .display:
            guard advertiser == nil else { return }
            let advertiser = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: Self.serviceType)
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
            self.advertiser = advertiser
            advertisedName = peerID.displayName
        case .controller:
            guard browser == nil else { return }
            let browser = MCNearbyServiceBrowser(peer: peerID, serviceType: Self.serviceType)
            browser.delegate = self
            browser.startBrowsingForPeers()
            self.browser = browser
        }
    }

    /// Call when the app returns to the screen. iOS stops nearby discovery in the
    /// background, so restart it and reconnect to anything that was lost.
    func resume() {
        stopDiscovery()
        if role == .controller {
            found = []
            refresh()
        }
        start()
    }

    /// Searches from scratch (controller), keeping any working connection.
    func searchAgain() {
        problem = nil
        resume()
    }

    /// Renames this scoreboard. Drops the current link; the iPhone reconnects automatically.
    func rename(to name: String) {
        guard name != peerID.displayName else { return }
        stopDiscovery()
        session.disconnect()
        peerID = MCPeerID(displayName: name)
        session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        refresh()
        start()
    }

    func send(_ data: Data) {
        let peers = session.connectedPeers
        guard !peers.isEmpty else { return }
        try? session.send(data, toPeers: peers, with: .reliable)
    }

    private func stopDiscovery() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser = nil
        browser = nil
    }

    // MARK: Controller

    private func invite(_ peer: MCPeerID) {
        guard let browser,
              !session.connectedPeers.contains(peer),
              !connecting.contains(peer) else { return }
        connecting.insert(peer)
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 10)
        refresh()
    }

    // MARK: Main-actor updates from delegate callbacks

    fileprivate func peerFound(_ peer: MCPeerID) {
        problem = nil
        // A board that restarted shows up as a new peer with the same name; drop the old one.
        found.removeAll { $0.displayName == peer.displayName && $0 != peer }
        if !found.contains(peer) { found.append(peer) }
        refresh()
        invite(peer)
    }

    fileprivate func peerLost(_ peer: MCPeerID) {
        found.removeAll { $0 == peer }
        refresh()
    }

    fileprivate func peerChanged(_ peer: MCPeerID, to state: MCSessionState) {
        switch state {
        case .connected:
            connecting.remove(peer)
            problem = nil
            refresh()
            onPeerConnected?()
        case .connecting:
            connecting.insert(peer)
            refresh()
        case .notConnected:
            connecting.remove(peer)
            refresh()
            // Keep trying while the board is still nearby.
            if role == .controller, found.contains(peer) {
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    self.invite(peer)
                }
            }
        @unknown default:
            break
        }
    }

    fileprivate func discoveryFailed() {
        problem = Self.permissionHelp
    }

    fileprivate func accept(_ handler: (Bool, MCSession?) -> Void) {
        handler(true, session)
    }

    private func refresh() {
        let connected = session.connectedPeers
        connectedNames = connected.map(\.displayName)
        isConnecting = !connecting.isEmpty
        nearbyBoards = found.map(\.displayName).sorted()
        var statuses: [String: BoardStatus] = [:]
        for peer in found {
            statuses[peer.displayName] = connected.contains(peer) ? .connected
                : (connecting.contains(peer) ? .connecting : .available)
        }
        boardStatuses = statuses
    }
}

// MARK: - Delegates (called on background queues; hop to the main actor)

extension PeerLink: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        nonisolated(unsafe) let peer = peerID
        Task { @MainActor in self.peerChanged(peer, to: state) }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in self.onReceive?(data) }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension PeerLink: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        nonisolated(unsafe) let handler = invitationHandler
        Task { @MainActor in self.accept(handler) }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in self.discoveryFailed() }
    }
}

extension PeerLink: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        nonisolated(unsafe) let peer = peerID
        Task { @MainActor in self.peerFound(peer) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        nonisolated(unsafe) let peer = peerID
        Task { @MainActor in self.peerLost(peer) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.discoveryFailed() }
    }
}
